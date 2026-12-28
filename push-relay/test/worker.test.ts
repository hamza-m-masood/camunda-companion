// Dependency-free test suite for the APNs relay worker.
// Run with: node --test test/worker.test.ts   (Node >= 22.18 / 26 type-strips this file)
//
// The suite mocks the Workers runtime pieces the worker touches:
//   - env.DEVICES  : in-memory KV (get/put/delete/list with prefix + cursor paging)
//   - globalThis.fetch : records every outgoing request, returns canned responses
//   - crypto        : Node exposes the same WebCrypto implementation Workers do,
//                     so the ES256 key import/sign path is exercised for real.

import test from "node:test";
import assert from "node:assert/strict";

import worker from "../src/index.ts";

// ---------------------------------------------------------------------------
// WebCrypto fixtures (real P-256 keypair, real PKCS8 PEM)
// ---------------------------------------------------------------------------

assert.ok(globalThis.crypto?.subtle, "Node must expose WebCrypto on globalThis.crypto");

const keyPair = await crypto.subtle.generateKey(
  { name: "ECDSA", namedCurve: "P-256" },
  true,
  ["sign", "verify"]
);

function derToPem(der: ArrayBuffer): string {
  const b64 = Buffer.from(new Uint8Array(der)).toString("base64");
  const lines = b64.match(/.{1,64}/g) ?? [];
  return ["-----BEGIN PRIVATE KEY-----", ...lines, "-----END PRIVATE KEY-----"].join("\n");
}

const APNS_KEY_P8 = derToPem(await crypto.subtle.exportKey("pkcs8", keyPair.privateKey));
const APNS_TEAM_ID = "TEAM123456";
const APNS_KEY_ID = "KEY1234567";
const APNS_TOPIC = "dev.hamzamasood.camundacompanion";
const RELAY_TOKEN = "relay-token-abcdef0123456789";
const WEBHOOK_TOKEN = "webhook-token-9876543210fedcba";
const CAMUNDA_BASE_URL = "https://cluster.example.camunda.io/abc/v2";
const CAMUNDA_TOKEN_URL = "https://login.cloud.camunda.io/oauth/token";

// ---------------------------------------------------------------------------
// In-memory KV matching the hand-written KVNamespace interface in src/index.ts
// ---------------------------------------------------------------------------

class MemoryKV {
  store = new Map<string, string>();
  pageSize = 1000;
  puts = 0;

  async get(key: string): Promise<string | null> {
    return this.store.has(key) ? (this.store.get(key) as string) : null;
  }

  async put(key: string, value: string): Promise<void> {
    this.puts++;
    this.store.set(key, value);
  }

  async delete(key: string): Promise<void> {
    this.store.delete(key);
  }

  async list(options: { prefix?: string; cursor?: string; limit?: number } = {}): Promise<{
    keys: { name: string }[];
    list_complete: boolean;
    cursor?: string;
  }> {
    const prefix = options.prefix ?? "";
    const names = [...this.store.keys()].filter((k) => k.startsWith(prefix)).sort();
    const start = options.cursor ? Number(options.cursor) : 0;
    const limit = Math.min(options.limit ?? this.pageSize, this.pageSize);
    const slice = names.slice(start, start + limit);
    const next = start + slice.length;
    const complete = next >= names.length;
    return {
      keys: slice.map((name) => ({ name })),
      list_complete: complete,
      ...(complete ? {} : { cursor: String(next) })
    };
  }
}

// ---------------------------------------------------------------------------
// fetch stub
// ---------------------------------------------------------------------------

interface Recorded {
  url: string;
  method: string;
  headers: Record<string, string>;
  body: string;
  signal: AbortSignal | null;
}

type Responder = (request: Recorded) => Response | Promise<Response>;

let calls: Recorded[] = [];
let incidents: { incidentKey: number; errorType?: string; errorMessage?: string; processInstanceKey?: number }[] = [];
let responder: Responder | null = null;

const defaultResponder: Responder = (request) => {
  const { pathname } = new URL(request.url);
  if (request.url === CAMUNDA_TOKEN_URL) {
    return jsonResponse({ access_token: "camunda-access-token", expires_in: 3600 });
  }
  if (pathname.endsWith("/incidents/search")) {
    return jsonResponse({ items: incidents });
  }
  if (request.url.startsWith("https://api.push.apple.com/")) {
    return new Response("", { status: 200 });
  }
  throw new Error(`unexpected fetch: ${request.method} ${request.url}`);
};

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json" }
  });
}

globalThis.fetch = (async (input: unknown, init: RequestInit = {}) => {
  const url =
    typeof input === "string" ? input : input instanceof URL ? input.toString() : (input as Request).url;

  const headers: Record<string, string> = {};
  const raw = init.headers as HeadersInit | undefined;
  if (raw instanceof Headers) raw.forEach((value, key) => (headers[key.toLowerCase()] = value));
  else if (Array.isArray(raw)) for (const [key, value] of raw) headers[key.toLowerCase()] = String(value);
  else if (raw) for (const [key, value] of Object.entries(raw)) headers[key.toLowerCase()] = String(value);

  let body = "";
  if (typeof init.body === "string") body = init.body;
  else if (init.body instanceof URLSearchParams) body = init.body.toString();

  const signal = init.signal ?? null;
  const recorded: Recorded = {
    url,
    method: (init.method ?? "GET").toUpperCase(),
    headers,
    body,
    signal
  };
  calls.push(recorded);

  const abortError = (): Error => {
    const error = new Error("The operation was aborted");
    error.name = "AbortError";
    return error;
  };
  if (signal?.aborted) throw abortError();

  // Wrap the responder so a hanging promise (a simulated upstream that never
  // responds) rejects as soon as the request's AbortSignal fires. The worker
  // passes AbortSignal.timeout(...), so a real timer drives the abort.
  const pending = Promise.resolve().then(() => (responder ?? defaultResponder)(recorded));
  if (!signal) return pending;

  return await new Promise<Response>((resolve, reject) => {
    const onAbort = () => reject(abortError());
    signal.addEventListener("abort", onAbort, { once: true });
    pending.then(
      (response) => {
        signal.removeEventListener("abort", onAbort);
        resolve(response);
      },
      (error) => {
        signal.removeEventListener("abort", onAbort);
        reject(error);
      }
    );
  });
}) as typeof fetch;

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

function makeEnv(overrides: Record<string, unknown> = {}) {
  return {
    DEVICES: new MemoryKV(),
    APNS_TOPIC,
    APNS_KEY_P8,
    APNS_KEY_ID,
    APNS_TEAM_ID,
    RELAY_TOKEN,
    WEBHOOK_TOKEN,
    CAMUNDA_BASE_URL,
    CAMUNDA_TOKEN_URL,
    CAMUNDA_CLIENT_ID: "camunda-client",
    CAMUNDA_CLIENT_SECRET: "camunda-secret",
    CAMUNDA_AUDIENCE: "zeebe.camunda.io",
    ...overrides
  };
}

function reset(): void {
  calls = [];
  incidents = [];
  responder = null;
}

function post(path: string, body: unknown, token?: string | null): Request {
  const headers: Record<string, string> = { "content-type": "application/json" };
  if (token !== null) headers.authorization = `Bearer ${token ?? RELAY_TOKEN}`;
  return new Request(`https://relay.example${path}`, {
    method: "POST",
    headers,
    body: JSON.stringify(body)
  });
}

// /webhook authenticates with WEBHOOK_TOKEN, not RELAY_TOKEN.
function hook(body: unknown, token: string | null = WEBHOOK_TOKEN): Request {
  return post("/webhook", body, token);
}

async function runCron(env: ReturnType<typeof makeEnv>): Promise<void> {
  const pending: Promise<unknown>[] = [];
  const ctx = { waitUntil(promise: Promise<unknown>) { pending.push(promise); } };
  await worker.scheduled({ cron: "* * * * *" }, env as never, ctx as never);
  await Promise.all(pending);
}

const deviceToken = (n: number): string => n.toString(16).padStart(64, "0");

const apnsCalls = (): Recorded[] => calls.filter((c) => c.url.startsWith("https://api.push.apple.com/"));

function b64urlDecode(segment: string): any {
  return JSON.parse(Buffer.from(segment.replace(/-/g, "+").replace(/_/g, "/"), "base64").toString("utf8"));
}

function registerDevices(env: ReturnType<typeof makeEnv>, count: number): string[] {
  const tokens: string[] = [];
  for (let i = 1; i <= count; i++) {
    const token = deviceToken(i);
    env.DEVICES.store.set(`device:${token}`, JSON.stringify({ registeredAt: new Date().toISOString() }));
    tokens.push(token);
  }
  return tokens;
}

// ---------------------------------------------------------------------------
// /health, routing, auth
// ---------------------------------------------------------------------------

test("GET /health returns { ok: true }", async () => {
  reset();
  const env = makeEnv();
  const res = await worker.fetch(new Request("https://relay.example/health"), env as never);
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), { ok: true });
  assert.equal(res.headers.get("content-type"), "application/json");
});

test("unknown route and unknown method return 404", async () => {
  reset();
  const env = makeEnv();
  const unknown = await worker.fetch(new Request("https://relay.example/nope"), env as never);
  assert.equal(unknown.status, 404);
  const wrongMethod = await worker.fetch(new Request("https://relay.example/register"), env as never);
  assert.equal(wrongMethod.status, 404);
});

// ---------------------------------------------------------------------------
// /register
// ---------------------------------------------------------------------------

test("POST /register stores a valid 64-hex device token in KV", async () => {
  reset();
  const env = makeEnv();
  const token = deviceToken(0xab);
  const res = await worker.fetch(post("/register", { deviceToken: token }), env as never);
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), { ok: true });
  const stored = await env.DEVICES.get(`device:${token}`);
  assert.ok(stored, "device:<token> must exist after register");
  assert.ok(typeof JSON.parse(stored as string).registeredAt === "string");
  assert.equal(calls.length, 0, "register must not call out");
});

test("POST /register rejects malformed device tokens with 400", async () => {
  reset();
  const env = makeEnv();
  const bad: unknown[] = [
    deviceToken(1).slice(1), // 63 chars
    `${deviceToken(1)}0`, // 65 chars
    `${deviceToken(0xab)}`.toUpperCase(), // uppercase hex is not accepted
    `zz${deviceToken(1).slice(2)}`, // non-hex
    "", // empty
    12345, // wrong type
    undefined // missing
  ];
  for (const deviceTokenValue of bad) {
    const res = await worker.fetch(post("/register", { deviceToken: deviceTokenValue }), env as never);
    assert.equal(res.status, 400, `expected 400 for ${JSON.stringify(deviceTokenValue)}`);
  }
  assert.equal(env.DEVICES.store.size, 0, "no KV writes for rejected registrations");

  const malformedJson = await worker.fetch(
    new Request("https://relay.example/register", {
      method: "POST",
      headers: { authorization: `Bearer ${RELAY_TOKEN}`, "content-type": "application/json" },
      body: "{not json"
    }),
    env as never
  );
  assert.equal(malformedJson.status, 400);
});

test("POST /register enforces RELAY_TOKEN (missing, wrong, unset)", async () => {
  reset();
  const env = makeEnv();
  const token = deviceToken(9);

  const noHeader = await worker.fetch(post("/register", { deviceToken: token }, null), env as never);
  assert.equal(noHeader.status, 401);

  const wrongToken = await worker.fetch(post("/register", { deviceToken: token }, "not-the-token"), env as never);
  assert.equal(wrongToken.status, 401);

  const wrongScheme = await worker.fetch(
    new Request("https://relay.example/register", {
      method: "POST",
      headers: { authorization: `Basic ${RELAY_TOKEN}` },
      body: JSON.stringify({ deviceToken: token })
    }),
    env as never
  );
  assert.equal(wrongScheme.status, 401);

  const unsetEnv = makeEnv({ RELAY_TOKEN: undefined });
  const unset = await worker.fetch(post("/register", { deviceToken: token }, "anything"), unsetEnv as never);
  assert.equal(unset.status, 401);

  const emptyEnv = makeEnv({ RELAY_TOKEN: "" });
  const empty = await worker.fetch(post("/register", { deviceToken: token }, ""), emptyEnv as never);
  assert.equal(empty.status, 401);

  assert.equal(env.DEVICES.store.size, 0, "unauthorized requests must not write KV");
});

// ---------------------------------------------------------------------------
// /unregister
// ---------------------------------------------------------------------------

test("POST /unregister removes the token and enforces auth", async () => {
  reset();
  const env = makeEnv();
  const token = deviceToken(3);
  await worker.fetch(post("/register", { deviceToken: token }), env as never);
  assert.ok(await env.DEVICES.get(`device:${token}`));

  const unauthorized = await worker.fetch(post("/unregister", { deviceToken: token }, "bad"), env as never);
  assert.equal(unauthorized.status, 401);
  assert.ok(await env.DEVICES.get(`device:${token}`), "401 must not delete the device");

  const badToken = await worker.fetch(post("/unregister", { deviceToken: "short" }), env as never);
  assert.equal(badToken.status, 400);

  const ok = await worker.fetch(post("/unregister", { deviceToken: token }), env as never);
  assert.equal(ok.status, 200);
  assert.equal(await env.DEVICES.get(`device:${token}`), null);

  const unsetEnv = makeEnv({ RELAY_TOKEN: undefined });
  const unset = await worker.fetch(post("/unregister", { deviceToken: token }, "x"), unsetEnv as never);
  assert.equal(unset.status, 401);
});

// ---------------------------------------------------------------------------
// APNs auth: ES256 JWT, headers, payload
// ---------------------------------------------------------------------------

test("push uses a valid ES256 APNs JWT and the expected headers/payload", async () => {
  reset();
  const env = makeEnv();
  const [first] = registerDevices(env, 1);

  const res = await worker.fetch(hook({ title: "Heads up", body: "Incident opened" }), env as never);
  assert.equal(res.status, 200);

  const pushes = apnsCalls();
  assert.equal(pushes.length, 1);
  const push = pushes[0];
  assert.equal(push.url, `https://api.push.apple.com/3/device/${first}`);
  assert.equal(push.method, "POST");
  assert.equal(push.headers["apns-topic"], APNS_TOPIC);
  assert.equal(push.headers["apns-push-type"], "alert");
  assert.equal(push.headers["apns-priority"], "10");

  // (a) Authorization header shape
  const authorization = push.headers.authorization;
  assert.match(authorization, /^bearer [A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/);

  // (b) JWT structure + signature
  const jwt = authorization.slice("bearer ".length);
  const [headerPart, claimsPart, signaturePart] = jwt.split(".");
  const header = b64urlDecode(headerPart);
  const claims = b64urlDecode(claimsPart);

  assert.deepEqual(Object.keys(header).sort(), ["alg", "kid"]);
  assert.equal(header.alg, "ES256");
  assert.equal(header.kid, APNS_KEY_ID);

  assert.equal(claims.iss, APNS_TEAM_ID);
  assert.equal(typeof claims.iat, "number");
  const nowSeconds = Math.floor(Date.now() / 1000);
  assert.ok(Math.abs(nowSeconds - claims.iat) < 120, "iat must be ~now");
  assert.ok(claims.iat <= nowSeconds, "iat must not be in the future");
  assert.equal(claims.exp, undefined, "APNs rejects tokens that carry an exp claim");

  assert.equal(signaturePart.includes("="), false, "JWS signature must be unpadded base64url");
  const signature = Buffer.from(signaturePart.replace(/-/g, "+").replace(/_/g, "/"), "base64");
  assert.equal(signature.length, 64, "ES256 signature must be raw r||s (64 bytes)");

  const signingInput = new TextEncoder().encode(`${headerPart}.${claimsPart}`);
  const verified = await crypto.subtle.verify(
    { name: "ECDSA", hash: "SHA-256" },
    keyPair.publicKey,
    signature,
    signingInput
  );
  assert.equal(verified, true, "JWT signature must verify with the P-256 public key");

  // A tampered signing input must not verify.
  const tampered = new TextEncoder().encode(`${headerPart}.${claimsPart.slice(0, -1)}A`);
  const tamperedOk = await crypto.subtle.verify(
    { name: "ECDSA", hash: "SHA-256" },
    keyPair.publicKey,
    signature,
    tampered
  );
  assert.equal(tamperedOk, false);

  // (d) payload
  const payload = JSON.parse(push.body);
  assert.equal(payload.aps.alert.title, "Heads up");
  assert.equal(payload.aps.alert.body, "Incident opened");
  assert.equal(payload.aps.sound, "default");
});

test("the same JWT is reused across pushes inside its TTL", async () => {
  reset();
  const env = makeEnv();
  registerDevices(env, 3);
  const res = await worker.fetch(hook({ body: "fan out" }), env as never);
  assert.equal(res.status, 200);
  const pushes = apnsCalls();
  assert.equal(pushes.length, 3);
  const unique = new Set(pushes.map((p) => p.headers.authorization));
  assert.equal(unique.size, 1, "token should be cached, not re-signed per device");
});

// ---------------------------------------------------------------------------
// /webhook
// ---------------------------------------------------------------------------

test("POST /webhook broadcasts to every registered device", async () => {
  reset();
  const env = makeEnv();
  const tokens = registerDevices(env, 4);
  env.DEVICES.store.set("state:seen-incidents", JSON.stringify(["1"])); // non-device keys must be ignored

  const res = await worker.fetch(hook({ title: "Batch", body: "All devices" }), env as never);
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), { ok: true });

  const pushes = apnsCalls();
  assert.equal(pushes.length, tokens.length);
  const targets = pushes.map((p) => p.url.split("/3/device/")[1]).sort();
  assert.deepEqual(targets, [...tokens].sort());
  for (const push of pushes) {
    const payload = JSON.parse(push.body);
    assert.equal(payload.aps.alert.title, "Batch");
    assert.equal(payload.aps.alert.body, "All devices");
  }
});

test("POST /webhook requires WEBHOOK_TOKEN and a body", async () => {
  reset();
  const env = makeEnv();
  registerDevices(env, 1);

  assert.equal((await worker.fetch(hook({ body: "x" }, null), env as never)).status, 401);
  assert.equal((await worker.fetch(hook({ body: "x" }, "wrong"), env as never)).status, 401);

  const unset = makeEnv({ WEBHOOK_TOKEN: undefined });
  assert.equal((await worker.fetch(hook({ body: "x" }, "x"), unset as never)).status, 401);

  const noBody = await worker.fetch(hook({ title: "only a title" }), env as never);
  assert.equal(noBody.status, 400);

  const emptyBody = await worker.fetch(hook({ body: "" }), env as never);
  assert.equal(emptyBody.status, 400);

  assert.equal(apnsCalls().length, 0, "rejected webhooks must not push");
});

test("POST /webhook falls back to a default title and works with zero devices", async () => {
  reset();
  const env = makeEnv();
  const res = await worker.fetch(hook({ body: "just a body" }), env as never);
  assert.equal(res.status, 200);
  assert.equal(apnsCalls().length, 0);

  registerDevices(env, 1);
  await worker.fetch(hook({ title: "", body: "body wins" }), env as never);
  const push = apnsCalls()[0];
  assert.equal(JSON.parse(push.body).aps.alert.title, "Camunda Companion");
});

// ---------------------------------------------------------------------------
// Cron: Camunda polling
// ---------------------------------------------------------------------------

test("cron records the first batch of incidents without pushing", async () => {
  reset();
  const env = makeEnv();
  registerDevices(env, 2);
  incidents = [
    { incidentKey: 101, errorType: "IO_MAPPING_ERROR", errorMessage: "no variable a", processInstanceKey: 1 },
    { incidentKey: 102, errorType: "JOB_NO_RETRIES", errorMessage: "retries exhausted", processInstanceKey: 2 }
  ];

  await runCron(env);

  assert.equal(apnsCalls().length, 0, "first run must not push");
  const seen = JSON.parse((await env.DEVICES.get("state:seen-incidents")) as string);
  assert.deepEqual(seen, ["101", "102"]);
});

test("cron pushes once per device for each new incident only", async () => {
  reset();
  const env = makeEnv();
  const tokens = registerDevices(env, 2);
  incidents = [
    { incidentKey: 101, errorType: "IO_MAPPING_ERROR", errorMessage: "no variable a", processInstanceKey: 1 },
    { incidentKey: 102, errorType: "JOB_NO_RETRIES", errorMessage: "retries exhausted", processInstanceKey: 2 }
  ];
  await runCron(env);
  assert.equal(apnsCalls().length, 0);

  // Second run: the original two are still open, one new incident shows up.
  calls = [];
  incidents = [
    { incidentKey: 101, errorType: "IO_MAPPING_ERROR", errorMessage: "no variable a", processInstanceKey: 1 },
    { incidentKey: 102, errorType: "JOB_NO_RETRIES", errorMessage: "retries exhausted", processInstanceKey: 2 },
    { incidentKey: 103, errorType: "EXTRACT_VALUE_ERROR", errorMessage: "bad expression", processInstanceKey: 3 }
  ];
  await runCron(env);

  const pushes = apnsCalls();
  assert.equal(pushes.length, 2, "one push per registered device for the single new incident");
  assert.deepEqual(
    pushes.map((p) => p.url.split("/3/device/")[1]).sort(),
    [...tokens].sort()
  );
  for (const push of pushes) {
    const payload = JSON.parse(push.body);
    assert.equal(payload.incidentKey, 103);
    assert.equal(payload.aps.alert.title, "Incident: EXTRACT_VALUE_ERROR");
    assert.equal(payload.aps.alert.body, "bad expression");
  }

  const seen = JSON.parse((await env.DEVICES.get("state:seen-incidents")) as string);
  assert.deepEqual(seen, ["101", "102", "103"]);

  // Third run with the same incident list: nothing new, no pushes.
  calls = [];
  await runCron(env);
  assert.equal(apnsCalls().length, 0);
  assert.deepEqual(JSON.parse((await env.DEVICES.get("state:seen-incidents")) as string), ["101", "102", "103"]);
});

test("cron calls the Camunda token endpoint and incidents/search as documented", async () => {
  reset();
  const env = makeEnv();
  incidents = [];
  await runCron(env);

  const tokenCall = calls.find((c) => c.url === CAMUNDA_TOKEN_URL);
  assert.ok(tokenCall, "must request a client-credentials token");
  assert.equal(tokenCall.method, "POST");
  assert.equal(tokenCall.headers["content-type"], "application/x-www-form-urlencoded");
  const form = new URLSearchParams(tokenCall.body);
  assert.equal(form.get("grant_type"), "client_credentials");
  assert.equal(form.get("client_id"), "camunda-client");
  assert.equal(form.get("client_secret"), "camunda-secret");
  assert.equal(form.get("audience"), "zeebe.camunda.io");

  const searchCall = calls.find((c) => c.url === `${CAMUNDA_BASE_URL}/incidents/search`);
  assert.ok(searchCall, "must search incidents");
  assert.equal(searchCall.method, "POST");
  assert.equal(searchCall.headers.authorization, "Bearer camunda-access-token");
  assert.equal(searchCall.headers["content-type"], "application/json");
  const body = JSON.parse(searchCall.body);
  assert.deepEqual(body, { filter: { state: "ACTIVE" }, page: { limit: 20 } });
});

test("cron stays idle when Camunda is not configured", async () => {
  reset();
  const env = makeEnv({
    CAMUNDA_BASE_URL: undefined,
    CAMUNDA_TOKEN_URL: undefined,
    CAMUNDA_CLIENT_ID: undefined,
    CAMUNDA_CLIENT_SECRET: undefined
  });
  registerDevices(env, 1);
  await runCron(env);
  assert.equal(calls.length, 0, "no Camunda config => no outbound calls");
  assert.equal(await env.DEVICES.get("state:seen-incidents"), null);
});

test("cron tolerates a Camunda token failure and a failed search", async () => {
  reset();
  const env = makeEnv();
  registerDevices(env, 1);

  responder = (request) =>
    request.url === CAMUNDA_TOKEN_URL ? new Response("nope", { status: 500 }) : jsonResponse({ items: [] });
  await runCron(env);
  assert.equal(calls.length, 1, "must stop after the token request fails");

  calls = [];
  responder = (request) =>
    request.url === CAMUNDA_TOKEN_URL ? jsonResponse({ access_token: "t" }) : new Response("boom", { status: 503 });
  await runCron(env);
  assert.equal(apnsCalls().length, 0);
  assert.equal(await env.DEVICES.get("state:seen-incidents"), null);
});

test("cron survives network errors thrown by fetch", async () => {
  reset();
  const env = makeEnv();
  registerDevices(env, 1);
  responder = () => {
    throw new Error("connect ECONNREFUSED");
  };

  await runCron(env); // must not reject
  assert.equal(apnsCalls().length, 0);
  assert.equal(await env.DEVICES.get("state:seen-incidents"), null);

  // A transient APNs network error must not lose the seen-state update either.
  reset();
  const env2 = makeEnv();
  registerDevices(env2, 1);
  env2.DEVICES.store.set("state:seen-incidents", JSON.stringify(["1"]));
  incidents = [{ incidentKey: 2, errorType: "X", errorMessage: "y" }];
  responder = (request) => {
    if (request.url.startsWith("https://api.push.apple.com/")) throw new Error("socket hang up");
    return defaultResponder(request);
  };
  await runCron(env2);
  // The incident was never delivered, so it must stay "unseen" and be retried.
  assert.deepEqual(JSON.parse((await env2.DEVICES.get("state:seen-incidents")) as string), ["1"]);

  responder = null;
  calls = [];
  await runCron(env2);
  assert.equal(apnsCalls().length, 1, "undelivered incident is retried on the next tick");
  assert.deepEqual(JSON.parse((await env2.DEVICES.get("state:seen-incidents")) as string), ["1", "2"]);
});

test("cron caps the seen-incident list at 200 entries, keeping the newest", async () => {
  reset();
  const env = makeEnv();
  registerDevices(env, 1);
  const existing = Array.from({ length: 200 }, (_, i) => `old-${i}`);
  env.DEVICES.store.set("state:seen-incidents", JSON.stringify(existing));
  incidents = [{ incidentKey: 900, errorType: "NEW", errorMessage: "fresh one", processInstanceKey: 7 }];

  await runCron(env);

  assert.equal(apnsCalls().length, 1);
  const seen = JSON.parse((await env.DEVICES.get("state:seen-incidents")) as string);
  assert.equal(seen.length, 200);
  assert.equal(seen[seen.length - 1], "900");
  assert.equal(seen.includes("old-0"), false, "oldest entries are dropped");
  assert.equal(seen.includes("old-199"), true);

  // First-run branch also caps at 200.
  reset();
  const fresh = makeEnv();
  registerDevices(fresh, 1);
  incidents = Array.from({ length: 250 }, (_, i) => ({ incidentKey: 1000 + i }));
  await runCron(fresh);
  const firstSeen = JSON.parse((await fresh.DEVICES.get("state:seen-incidents")) as string);
  assert.equal(firstSeen.length, 200);
  assert.equal(firstSeen[0], "1050");
});

test("cron does not rewrite seen state when nothing changed", async () => {
  reset();
  const env = makeEnv();
  const kv = env.DEVICES as MemoryKV;
  registerDevices(env, 1);
  kv.store.set("state:seen-incidents", JSON.stringify(["1", "2"]));
  incidents = [{ incidentKey: 1 }, { incidentKey: 2 }];

  await runCron(env);
  assert.equal(kv.puts, 0, "idle poll must not spend a KV write");
  assert.equal(apnsCalls().length, 0);

  incidents = [{ incidentKey: 1 }, { incidentKey: 2 }, { incidentKey: 3 }];
  await runCron(env);
  assert.equal(kv.puts, 1, "a new incident writes state exactly once");
});

test("cron recovers when the seen state is corrupt JSON", async () => {
  reset();
  const env = makeEnv();
  registerDevices(env, 1);
  env.DEVICES.store.set("state:seen-incidents", "{definitely not json");
  incidents = [{ incidentKey: 1, errorType: "X", errorMessage: "y" }];

  await runCron(env);
  // Corrupt state is treated as empty, so the open incident is treated as new
  // (better a duplicate alert than a dead cron), and the state is rewritten.
  assert.equal(apnsCalls().length, 1);
  assert.deepEqual(JSON.parse((await env.DEVICES.get("state:seen-incidents")) as string), ["1"]);
});

// ---------------------------------------------------------------------------
// Fetch timeouts and per-run push cap
// ---------------------------------------------------------------------------

test("cron aborts a hanging Camunda token request and leaves state untouched", async () => {
  reset();
  const env = makeEnv({ CAMUNDA_TIMEOUT_MS: 20 });
  registerDevices(env, 1);
  env.DEVICES.store.set("state:seen-incidents", JSON.stringify(["1"]));
  incidents = [{ incidentKey: 2, errorType: "X", errorMessage: "y" }];
  responder = (request) => {
    if (request.url === CAMUNDA_TOKEN_URL) return new Promise<Response>(() => {});
    return defaultResponder(request);
  };

  await runCron(env); // must resolve once the token request times out

  assert.equal(calls.length, 1, "must not proceed to incidents/search");
  assert.equal(calls[0].url, CAMUNDA_TOKEN_URL);
  assert.ok(calls[0].signal instanceof AbortSignal, "token fetch must carry an AbortSignal");
  assert.equal(calls[0].signal?.aborted, true, "timeout must abort the hung token request");
  assert.equal(apnsCalls().length, 0);
  assert.deepEqual(JSON.parse((await env.DEVICES.get("state:seen-incidents")) as string), ["1"]);
});

test("cron aborts a hanging incidents/search request and leaves state untouched", async () => {
  reset();
  const env = makeEnv({ CAMUNDA_TIMEOUT_MS: 20 });
  registerDevices(env, 1);
  env.DEVICES.store.set("state:seen-incidents", JSON.stringify(["1"]));
  incidents = [{ incidentKey: 2, errorType: "X", errorMessage: "y" }];
  responder = (request) => {
    if (request.url.endsWith("/incidents/search")) return new Promise<Response>(() => {});
    return defaultResponder(request);
  };

  await runCron(env);

  assert.equal(calls.length, 2, "token then search, nothing after the timeout");
  const search = calls[1];
  assert.ok(search.signal instanceof AbortSignal, "search fetch must carry an AbortSignal");
  assert.equal(search.signal?.aborted, true, "timeout must abort the hung search request");
  assert.equal(apnsCalls().length, 0);
  assert.deepEqual(JSON.parse((await env.DEVICES.get("state:seen-incidents")) as string), ["1"]);
});

test("cron aborts a hanging APNs push and retries the incident on the next tick", async () => {
  reset();
  const env = makeEnv({ APNS_TIMEOUT_MS: 20 });
  registerDevices(env, 1);
  env.DEVICES.store.set("state:seen-incidents", JSON.stringify(["1"]));
  incidents = [{ incidentKey: 2, errorType: "TIMEOUT", errorMessage: "hung push" }];
  responder = (request) => {
    if (request.url.startsWith("https://api.push.apple.com/")) return new Promise<Response>(() => {});
    return defaultResponder(request);
  };

  await runCron(env);

  const timedOut = apnsCalls();
  assert.equal(timedOut.length, 1);
  assert.ok(timedOut[0].signal instanceof AbortSignal, "APNs push must carry an AbortSignal");
  assert.equal(timedOut[0].signal?.aborted, true, "timeout must abort the hung push");
  // Not delivered => must stay unseen and be retried on the next tick.
  assert.deepEqual(JSON.parse((await env.DEVICES.get("state:seen-incidents")) as string), ["1"]);

  responder = null;
  calls = [];
  await runCron(env);
  assert.equal(apnsCalls().length, 1, "undelivered incident is retried after the timeout");
  assert.deepEqual(JSON.parse((await env.DEVICES.get("state:seen-incidents")) as string), ["1", "2"]);
});

test("outbound fetches carry timeout signals by default", async () => {
  reset();
  const env = makeEnv();
  registerDevices(env, 1);
  incidents = [{ incidentKey: 1, errorType: "X", errorMessage: "baseline" }];
  await runCron(env); // first run only records the baseline

  calls = [];
  incidents.push({ incidentKey: 2, errorType: "X", errorMessage: "fresh" });
  await runCron(env);

  const tokenCall = calls.find((c) => c.url === CAMUNDA_TOKEN_URL);
  const searchCall = calls.find((c) => c.url.endsWith("/incidents/search"));
  const pushCall = apnsCalls()[0];
  for (const call of [tokenCall, searchCall, pushCall]) {
    assert.ok(call, "expected token, search and push fetches");
    assert.ok(call!.signal instanceof AbortSignal, `${call!.url} must carry an AbortSignal`);
    assert.equal(call!.signal?.aborted, false, "signal must not be aborted on a normal call");
  }
});

test("cron caps a poll at 40 APNs pushes and drains the backlog across ticks", async () => {
  reset();
  const env = makeEnv();
  registerDevices(env, 1);
  env.DEVICES.store.set("state:seen-incidents", JSON.stringify(["0"]));
  incidents = Array.from({ length: 45 }, (_, i) => ({
    incidentKey: 1000 + i,
    errorType: "FLOOD",
    errorMessage: `incident ${i}`
  }));

  await runCron(env);

  const firstPushes = apnsCalls();
  assert.equal(firstPushes.length, 40, "exactly MAX_PUSHES_PER_RUN individual APNs sends");
  assert.deepEqual(
    firstPushes.map((p) => JSON.parse(p.body).incidentKey),
    Array.from({ length: 40 }, (_, i) => 1000 + i)
  );

  const seenAfterFirst = JSON.parse((await env.DEVICES.get("state:seen-incidents")) as string) as string[];
  assert.equal(seenAfterFirst.length, 41, "baseline + 40 completed incidents");
  assert.equal(seenAfterFirst[0], "0");
  for (let key = 1000; key < 1040; key++) {
    assert.ok(seenAfterFirst.includes(String(key)), `${key} was pushed and must be seen`);
  }
  for (let key = 1040; key < 1045; key++) {
    assert.equal(seenAfterFirst.includes(String(key)), false, `${key} was not sent and must stay unseen`);
  }

  // Next tick pushes only the remaining 5, then everything is seen.
  calls = [];
  await runCron(env);
  assert.equal(apnsCalls().length, 5, "the 5 deferred incidents are sent on the following tick");
  assert.deepEqual(
    apnsCalls().map((p) => JSON.parse(p.body).incidentKey),
    [1040, 1041, 1042, 1043, 1044]
  );
  const seenAfterSecond = JSON.parse((await env.DEVICES.get("state:seen-incidents")) as string) as string[];
  assert.equal(seenAfterSecond.length, 46);
  for (let key = 1000; key < 1045; key++) {
    assert.ok(seenAfterSecond.includes(String(key)));
  }

  // Backlog is empty: a third tick sends nothing.
  calls = [];
  await runCron(env);
  assert.equal(apnsCalls().length, 0);
});

test("PUSH_CAP overrides the per-run push cap", async () => {
  reset();
  const env = makeEnv({ PUSH_CAP: "2" });
  registerDevices(env, 1);
  env.DEVICES.store.set("state:seen-incidents", JSON.stringify(["0"]));
  incidents = Array.from({ length: 5 }, (_, i) => ({
    incidentKey: 50 + i,
    errorType: "X",
    errorMessage: `incident ${i}`
  }));

  await runCron(env);
  assert.equal(apnsCalls().length, 2);
  assert.deepEqual(JSON.parse((await env.DEVICES.get("state:seen-incidents")) as string), ["0", "50", "51"]);

  calls = [];
  await runCron(env);
  assert.equal(apnsCalls().length, 2);
  assert.deepEqual(
    JSON.parse((await env.DEVICES.get("state:seen-incidents")) as string),
    ["0", "50", "51", "52", "53"]
  );

  calls = [];
  await runCron(env);
  assert.equal(apnsCalls().length, 1);
  assert.deepEqual(
    JSON.parse((await env.DEVICES.get("state:seen-incidents")) as string),
    ["0", "50", "51", "52", "53", "54"]
  );
});

test("/webhook broadcast also respects PUSH_CAP", async () => {
  reset();
  const env = makeEnv({ PUSH_CAP: "2" });
  registerDevices(env, 5);

  const res = await worker.fetch(hook({ body: "capped broadcast" }), env as never);
  assert.equal(res.status, 200);
  assert.equal(apnsCalls().length, 2, "webhook fan-out is capped too");
});

// ---------------------------------------------------------------------------
// APNs failure handling
// ---------------------------------------------------------------------------

test("a 410 Gone response deletes the dead device token from KV", async () => {
  reset();
  const env = makeEnv();
  const [dead, alive] = registerDevices(env, 2);
  responder = (request) =>
    request.url.endsWith(`/3/device/${dead}`) ? new Response("Unregistered", { status: 410 }) : new Response("", { status: 200 });

  const res = await worker.fetch(hook({ body: "cleanup" }), env as never);
  assert.equal(res.status, 200);

  assert.equal(await env.DEVICES.get(`device:${dead}`), null, "410 must remove the device");
  assert.ok(await env.DEVICES.get(`device:${alive}`), "healthy devices stay registered");
  assert.equal(env.DEVICES.store.has("state:seen-incidents"), false, "webhook must not touch poll state");
});

test("a 400 BadDeviceToken also deletes the token, other errors keep it", async () => {
  reset();
  const env = makeEnv();
  const [bad, flaky] = registerDevices(env, 2);
  responder = (request) => {
    if (request.url.endsWith(`/3/device/${bad}`)) {
      return jsonResponse({ reason: "BadDeviceToken" }, 400);
    }
    return jsonResponse({ reason: "InternalServerError" }, 500);
  };

  await worker.fetch(hook({ body: "errors" }), env as never);

  assert.equal(await env.DEVICES.get(`device:${bad}`), null);
  assert.ok(await env.DEVICES.get(`device:${flaky}`), "a 5xx must not unregister a device");
});

test("a 403 provider-token rejection forces a freshly signed JWT", async () => {
  reset();
  const env = makeEnv();
  registerDevices(env, 1);

  // Warm the cache with a good push.
  await worker.fetch(hook({ body: "warm" }), env as never);
  const first = apnsCalls()[0].headers.authorization;

  // Apple starts rejecting the provider token (e.g. key rotated).
  responder = () => new Response(JSON.stringify({ reason: "InvalidProviderToken" }), { status: 403 });
  await worker.fetch(hook({ body: "rejected" }), env as never);
  const rejected = apnsCalls()[1].headers.authorization;
  assert.equal(rejected, first);

  // Next push must not reuse the rejected token.
  responder = null;
  calls = [];
  await worker.fetch(hook({ body: "after rotation" }), env as never);
  const refreshed = apnsCalls()[0].headers.authorization;
  assert.notEqual(refreshed, first, "cached JWT must be dropped after a 403");
  assert.match(refreshed, /^bearer [A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/);
  const jwt = refreshed.slice("bearer ".length);
  const claims = b64urlDecode(jwt.split(".")[1]);
  assert.equal(claims.iss, APNS_TEAM_ID, "refreshed token keeps the same issuer");
});

test("a failed JWT signing does not throw or push", async () => {
  reset();
  const env = makeEnv({ APNS_KEY_P8: "not-a-pem", APNS_KEY_ID: "OTHERKEY99" });
  registerDevices(env, 1);

  const res = await worker.fetch(hook({ body: "should not crash" }), env as never);
  assert.equal(res.status, 200);
  assert.equal(apnsCalls().length, 0);
});

// ---------------------------------------------------------------------------
// KV paging
// ---------------------------------------------------------------------------

test("device listing follows KV cursors across pages", async () => {
  reset();
  const env = makeEnv();
  const kv = env.DEVICES as MemoryKV;
  kv.pageSize = 2;
  const tokens = registerDevices(env, 5);

  const res = await worker.fetch(hook({ body: "paged" }), env as never);
  assert.equal(res.status, 200);
  const targets = apnsCalls().map((p) => p.url.split("/3/device/")[1]).sort();
  assert.deepEqual(targets, [...tokens].sort(), "all 5 devices across 3 KV pages must be reached");
});