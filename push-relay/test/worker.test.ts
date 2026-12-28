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
const APPROVAL_API_TOKEN = "approval-token-1122334455667788";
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
    APPROVAL_API_TOKEN,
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

function get(path: string, token?: string | null): Request {
  const headers: Record<string, string> = {};
  if (token !== null) headers.authorization = `Bearer ${token ?? RELAY_TOKEN}`;
  return new Request(`https://relay.example${path}`, { method: "GET", headers });
}

// POST /approvals authenticates with APPROVAL_API_TOKEN, not RELAY_TOKEN.
function agentPost(body: unknown, token: string | null = APPROVAL_API_TOKEN): Request {
  return post("/approvals", body, token);
}

function approvalBody(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    title: "Deploy release 1.4.0",
    agentName: "release-bot",
    resource: "prod/cluster-a",
    scopes: ["deploy:write", "pods:read"],
    ...overrides
  };
}

function seedApproval(
  env: ReturnType<typeof makeEnv>,
  overrides: Record<string, unknown> = {}
): Record<string, any> {
  const now = Date.now();
  const id = (overrides.id as string) ?? crypto.randomUUID();
  const record = {
    id,
    title: "Deploy release 1.4.0",
    agentName: "release-bot",
    resource: "prod/cluster-a",
    scopes: ["deploy:write"],
    durationMinutes: 15,
    requestedAt: new Date(now).toISOString(),
    expiresAt: new Date(now + 15 * 60_000).toISOString(),
    status: "pending",
    decidedAt: null,
    decidedBy: null,
    denyReason: null,
    ...overrides
  };
  env.DEVICES.store.set(`approval:${id}`, JSON.stringify(record));
  return record;
}

function storedApproval(env: ReturnType<typeof makeEnv>, id: string): Record<string, any> | null {
  const raw = env.DEVICES.store.get(`approval:${id}`);
  return raw ? JSON.parse(raw) : null;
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
  assert.equal(JSON.parse(push.body).aps.alert.title, "Consent Companion");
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

// ---------------------------------------------------------------------------
// Agent approvals
// ---------------------------------------------------------------------------

test("POST /approvals creates a pending record, stores it, and returns 201", async () => {
  reset();
  const env = makeEnv();
  const res = await worker.fetch(
    agentPost(approvalBody({ agentId: "agent-42", justification: "hotfix", bindingCode: "K7Q2-9XZ4" })),
    env as never
  );
  assert.equal(res.status, 201);
  const record = await res.json();
  assert.match(record.id, /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/);
  assert.equal(record.status, "pending");
  assert.equal(record.title, "Deploy release 1.4.0");
  assert.equal(record.agentName, "release-bot");
  assert.equal(record.agentId, "agent-42");
  assert.equal(record.resource, "prod/cluster-a");
  assert.deepEqual(record.scopes, ["deploy:write", "pods:read"]);
  assert.equal(record.justification, "hotfix");
  assert.equal(record.bindingCode, "K7Q2-9XZ4");
  assert.equal(record.durationMinutes, 15);
  assert.equal(record.decidedAt, null);
  assert.equal(record.decidedBy, null);
  assert.equal(record.denyReason, null);
  const requested = Date.parse(record.requestedAt);
  const expires = Date.parse(record.expiresAt);
  assert.ok(Number.isFinite(requested) && Number.isFinite(expires));
  assert.equal(expires - requested, 15 * 60_000);
  assert.deepEqual(storedApproval(env, record.id), record);
  assert.equal(calls.length, 0, "no devices => no APNs calls");
});

test("POST /approvals rejects an invalid body with 400 and writes nothing", async () => {
  reset();
  const env = makeEnv();
  registerDevices(env, 1);
  const bad: unknown[] = [
    null,
    [],
    {},
    approvalBody({ title: undefined }),
    approvalBody({ title: "" }),
    approvalBody({ title: "   " }),
    approvalBody({ title: 42 }),
    approvalBody({ agentName: "" }),
    approvalBody({ agentName: null }),
    approvalBody({ resource: "" }),
    approvalBody({ resource: 7 }),
    approvalBody({ scopes: undefined }),
    approvalBody({ scopes: [] }),
    approvalBody({ scopes: "deploy:write" }),
    approvalBody({ scopes: [""] }),
    approvalBody({ scopes: ["ok", 3] }),
    approvalBody({ scopes: ["ok", "  "] }),
    approvalBody({ durationMinutes: "15" }),
    approvalBody({ durationMinutes: true }),
    approvalBody({ agentId: 9 }),
    approvalBody({ justification: 1 }),
    approvalBody({ bindingCode: ["x"] })
  ];
  for (const body of bad) {
    const res = await worker.fetch(agentPost(body), env as never);
    assert.equal(res.status, 400, `expected 400 for ${JSON.stringify(body)}`);
  }
  const malformed = await worker.fetch(
    new Request("https://relay.example/approvals", {
      method: "POST",
      headers: { authorization: `Bearer ${APPROVAL_API_TOKEN}`, "content-type": "application/json" },
      body: "{not json"
    }),
    env as never
  );
  assert.equal(malformed.status, 400);
  assert.equal([...env.DEVICES.store.keys()].filter((k) => k.startsWith("approval:")).length, 0);
  assert.equal(apnsCalls().length, 0);
});

test("POST /approvals defaults and clamps durationMinutes to 1...1440", async () => {
  reset();
  const env = makeEnv();
  const cases: [unknown, number][] = [
    [undefined, 15],
    [0, 1],
    [-10, 1],
    [30, 30],
    [2.9, 2],
    [1440, 1440],
    [99999, 1440]
  ];
  for (const [input, expected] of cases) {
    const body = input === undefined ? approvalBody() : approvalBody({ durationMinutes: input });
    const res = await worker.fetch(agentPost(body), env as never);
    assert.equal(res.status, 201, `durationMinutes=${String(input)}`);
    const record = await res.json();
    assert.equal(record.durationMinutes, expected);
    assert.equal(Date.parse(record.expiresAt) - Date.parse(record.requestedAt), expected * 60_000);
  }
});

test("POST /approvals pushes an APPROVAL alert to every device with approvalId and bindingCode", async () => {
  reset();
  const env = makeEnv();
  const tokens = registerDevices(env, 3);
  const res = await worker.fetch(
    agentPost(
      approvalBody({
        title: "Deploy release",
        agentName: "release-bot",
        resource: "prod/cluster-a",
        bindingCode: "K7Q2-9XZ4"
      })
    ),
    env as never
  );
  assert.equal(res.status, 201);
  const record = await res.json();
  const pushes = apnsCalls();
  assert.equal(pushes.length, 3);
  assert.deepEqual(
    pushes.map((p) => p.url.split("/3/device/")[1]).sort(),
    [...tokens].sort()
  );
  for (const push of pushes) {
    const payload = JSON.parse(push.body);
    assert.equal(payload.aps.alert.title, "Approval needed: release-bot");
    assert.equal(payload.aps.alert.body, "Deploy release — prod/cluster-a");
    assert.equal(payload.aps.sound, "default");
    assert.equal(payload.aps.category, "APPROVAL");
    assert.equal(payload.approvalId, record.id);
    assert.equal(payload.bindingCode, "K7Q2-9XZ4");
    assert.equal(push.headers["apns-push-type"], "alert");
  }
});

test("POST /approvals omits bindingCode from the push payload when not supplied", async () => {
  reset();
  const env = makeEnv();
  registerDevices(env, 1);
  const res = await worker.fetch(agentPost(approvalBody()), env as never);
  assert.equal(res.status, 201);
  const record = await res.json();
  assert.equal("bindingCode" in record, false);
  assert.equal("agentId" in record, false);
  const payload = JSON.parse(apnsCalls()[0].body);
  assert.equal(payload.approvalId, record.id);
  assert.equal("bindingCode" in payload, false);
});

test("approval auth: agent token creates, device token decides, cross-use and missing tokens are 401", async () => {
  reset();
  const env = makeEnv();
  registerDevices(env, 1);

  // Create: only APPROVAL_API_TOKEN works.
  assert.equal((await worker.fetch(agentPost(approvalBody(), RELAY_TOKEN), env as never)).status, 401);
  assert.equal((await worker.fetch(agentPost(approvalBody(), null), env as never)).status, 401);
  assert.equal((await worker.fetch(agentPost(approvalBody(), "wrong"), env as never)).status, 401);
  const unsetApproval = makeEnv({ APPROVAL_API_TOKEN: undefined });
  assert.equal((await worker.fetch(agentPost(approvalBody(), RELAY_TOKEN), unsetApproval as never)).status, 401);
  assert.equal((await worker.fetch(agentPost(approvalBody(), "anything"), unsetApproval as never)).status, 401);
  assert.equal([...env.DEVICES.store.keys()].filter((k) => k.startsWith("approval:")).length, 0);
  assert.equal([...unsetApproval.DEVICES.store.keys()].length, 0);
  assert.equal(apnsCalls().length, 0, "rejected creates must not push");

  const created = await worker.fetch(agentPost(approvalBody()), env as never);
  assert.equal(created.status, 201);
  const record = await created.json();
  const decide = (token?: string | null) =>
    post(`/approvals/${record.id}/decision`, { decision: "approve" }, token);

  // Decision: only RELAY_TOKEN works; the agent token must not decide.
  assert.equal((await worker.fetch(decide(APPROVAL_API_TOKEN), env as never)).status, 401);
  assert.equal((await worker.fetch(decide(null), env as never)).status, 401);
  assert.equal((await worker.fetch(decide("wrong"), env as never)).status, 401);
  assert.equal(storedApproval(env, record.id)?.status, "pending");

  const unsetRelay = makeEnv({ RELAY_TOKEN: undefined });
  unsetRelay.DEVICES.store.set(`approval:${record.id}`, JSON.stringify(record));
  assert.equal((await worker.fetch(decide("anything"), unsetRelay as never)).status, 401);

  // Reads: either token works.
  for (const token of [APPROVAL_API_TOKEN, RELAY_TOKEN]) {
    assert.equal((await worker.fetch(get("/approvals", token), env as never)).status, 200);
    assert.equal((await worker.fetch(get(`/approvals/${record.id}`, token), env as never)).status, 200);
  }
  assert.equal((await worker.fetch(get("/approvals", null), env as never)).status, 401);
  assert.equal((await worker.fetch(get("/approvals", "wrong"), env as never)).status, 401);
  assert.equal((await worker.fetch(get(`/approvals/${record.id}`, null), env as never)).status, 401);
  assert.equal((await worker.fetch(get(`/approvals/${record.id}`, "wrong"), env as never)).status, 401);

  const noTokens = makeEnv({ RELAY_TOKEN: undefined, APPROVAL_API_TOKEN: undefined });
  assert.equal((await worker.fetch(get("/approvals", "anything"), noTokens as never)).status, 401);
  assert.equal((await worker.fetch(get(`/approvals/${record.id}`, "anything"), noTokens as never)).status, 401);
});

test("GET /approvals filters pending vs all, sorts requestedAt desc, and clamps limit", async () => {
  reset();
  const env = makeEnv();
  const base = Date.parse("2026-01-01T00:00:00.000Z");
  const future = new Date(Date.now() + 60 * 60_000).toISOString();
  const make = (id: string, minutes: number, status = "pending") =>
    seedApproval(env, {
      id,
      status,
      requestedAt: new Date(base + minutes * 60_000).toISOString(),
      expiresAt: future
    });

  make("a", 1);
  make("b", 5, "approved");
  make("c", 3);
  make("d", 4, "denied");
  make("e", 2);

  const pendingRes = await worker.fetch(get("/approvals?status=pending"), env as never);
  assert.equal(pendingRes.status, 200);
  const pending = (await pendingRes.json()).items;
  assert.deepEqual(
    pending.map((r: any) => r.id),
    ["c", "e", "a"]
  );

  const allRes = await worker.fetch(get("/approvals?status=all"), env as never);
  const all = (await allRes.json()).items;
  assert.deepEqual(
    all.map((r: any) => r.id),
    ["b", "d", "c", "e", "a"]
  );

  const limited = await worker.fetch(get("/approvals?status=all&limit=2"), env as never);
  assert.deepEqual(
    (await limited.json()).items.map((r: any) => r.id),
    ["b", "d"]
  );

  const capped = await worker.fetch(get("/approvals?status=all&limit=999"), env as never);
  assert.equal((await capped.json()).items.length, 5);

  const bogus = await worker.fetch(get("/approvals?status=bogus"), env as never);
  assert.equal(bogus.status, 400);
});

test("GET /approvals sweeps overdue pending records to expired and persists them", async () => {
  reset();
  const env = makeEnv();
  const past = new Date(Date.now() - 60_000).toISOString();
  const future = new Date(Date.now() + 60_000).toISOString();
  seedApproval(env, { id: "overdue", expiresAt: past });
  seedApproval(env, { id: "fresh", expiresAt: future });
  seedApproval(env, { id: "done", status: "approved", expiresAt: past });

  const res = await worker.fetch(get("/approvals"), env as never);
  const items = (await res.json()).items;
  assert.deepEqual(
    items.map((r: any) => r.id),
    ["fresh"],
    "default status is pending and overdue is excluded"
  );
  assert.equal(storedApproval(env, "overdue")?.status, "expired");
  assert.equal(storedApproval(env, "overdue")?.decidedAt, null, "expiry is not a human decision");
  assert.equal(storedApproval(env, "done")?.status, "approved");

  const all = await (await worker.fetch(get("/approvals?status=all"), env as never)).json();
  const byId = Object.fromEntries(all.items.map((r: any) => [r.id, r.status]));
  assert.equal(byId.overdue, "expired");
  assert.equal(byId.fresh, "pending");
  assert.equal(byId.done, "approved");
});

test("GET /approvals/{id} returns the record and handles 404 / 400", async () => {
  reset();
  const env = makeEnv();
  const record = seedApproval(env, { id: "11111111-2222-3333-4444-555555555555" });

  const res = await worker.fetch(get(`/approvals/${record.id}`, APPROVAL_API_TOKEN), env as never);
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), record);

  const missing = await worker.fetch(get("/approvals/99999999-2222-3333-4444-555555555555"), env as never);
  assert.equal(missing.status, 404);

  const malformed = await worker.fetch(get("/approvals/bad%20id!"), env as never);
  assert.equal(malformed.status, 400);
});

test("GET /approvals/{id} expires an overdue pending record before returning it", async () => {
  reset();
  const env = makeEnv();
  const past = new Date(Date.now() - 5_000).toISOString();
  seedApproval(env, { id: "overdue-one", expiresAt: past, requestedAt: past });

  const res = await worker.fetch(get("/approvals/overdue-one", APPROVAL_API_TOKEN), env as never);
  assert.equal(res.status, 200);
  const body = await res.json();
  assert.equal(body.status, "expired");
  assert.equal(storedApproval(env, "overdue-one")?.status, "expired");
  assert.equal(storedApproval(env, "overdue-one")?.decidedAt, null);

  seedApproval(env, { id: "fresh-one" });
  const freshRes = await worker.fetch(get("/approvals/fresh-one", APPROVAL_API_TOKEN), env as never);
  assert.equal((await freshRes.json()).status, "pending");
  assert.equal(storedApproval(env, "fresh-one")?.status, "pending");
});

test("POST /approvals/{id}/decision approves with decidedBy defaulting to device", async () => {
  reset();
  const env = makeEnv();
  seedApproval(env, { id: "approve-me" });

  const res = await worker.fetch(post("/approvals/approve-me/decision", { decision: "approve" }), env as never);
  assert.equal(res.status, 200);
  const body = await res.json();
  assert.equal(body.status, "approved");
  assert.equal(body.decidedBy, "device");
  assert.equal(body.denyReason, null);
  assert.ok(Number.isFinite(Date.parse(body.decidedAt)));
  assert.deepEqual(storedApproval(env, "approve-me"), body);

  seedApproval(env, { id: "approve-by" });
  const res2 = await worker.fetch(
    post("/approvals/approve-by/decision", { decision: "approve", by: "hamza-phone", reason: "ignored" }),
    env as never
  );
  const body2 = await res2.json();
  assert.equal(body2.status, "approved");
  assert.equal(body2.decidedBy, "hamza-phone");
  assert.equal(body2.denyReason, null, "approve never stores a denyReason");
});

test("POST /approvals/{id}/decision deny records denyReason and decidedBy", async () => {
  reset();
  const env = makeEnv();
  seedApproval(env, { id: "deny-me" });

  const res = await worker.fetch(
    post("/approvals/deny-me/decision", { decision: "deny", reason: "Production change freeze", by: "phone" }),
    env as never
  );
  assert.equal(res.status, 200);
  const body = await res.json();
  assert.equal(body.status, "denied");
  assert.equal(body.denyReason, "Production change freeze");
  assert.equal(body.decidedBy, "phone");
  assert.ok(Number.isFinite(Date.parse(body.decidedAt)));
  assert.deepEqual(storedApproval(env, "deny-me"), body);

  seedApproval(env, { id: "deny-no-reason" });
  const noReason = await (
    await worker.fetch(post("/approvals/deny-no-reason/decision", { decision: "deny" }), env as never)
  ).json();
  assert.equal(noReason.status, "denied");
  assert.equal(noReason.denyReason, null);
  assert.equal(noReason.decidedBy, "device");
});

test("POST /approvals/{id}/decision rejects an invalid decision or unknown id", async () => {
  reset();
  const env = makeEnv();
  seedApproval(env, { id: "still-pending" });

  for (const body of [{}, { decision: "maybe" }, { decision: true }, { decision: "APPROVE" }]) {
    const res = await worker.fetch(post("/approvals/still-pending/decision", body), env as never);
    assert.equal(res.status, 400, `expected 400 for ${JSON.stringify(body)}`);
  }
  const malformed = await worker.fetch(
    new Request("https://relay.example/approvals/still-pending/decision", {
      method: "POST",
      headers: { authorization: `Bearer ${RELAY_TOKEN}`, "content-type": "application/json" },
      body: "{not json"
    }),
    env as never
  );
  assert.equal(malformed.status, 400);
  assert.equal(storedApproval(env, "still-pending")?.status, "pending");

  const missing = await worker.fetch(
    post("/approvals/00000000-0000-4000-8000-000000000000/decision", { decision: "approve" }),
    env as never
  );
  assert.equal(missing.status, 404);
});

test("POST decision on an already-decided record returns 409 with the current record", async () => {
  reset();
  const env = makeEnv();
  const decided = seedApproval(env, {
    id: "already-approved",
    status: "approved",
    decidedAt: "2026-01-02T10:00:00.000Z",
    decidedBy: "phone",
    denyReason: null
  });

  const res = await worker.fetch(
    post("/approvals/already-approved/decision", { decision: "deny", reason: "changed my mind" }),
    env as never
  );
  assert.equal(res.status, 409);
  const body = await res.json();
  assert.equal(body.status, "approved");
  assert.equal(body.decidedBy, "phone");
  assert.equal(body.denyReason, null);
  assert.deepEqual(storedApproval(env, decided.id), decided, "the stored decision must not change");

  const expired = seedApproval(env, { id: "was-expired", status: "expired" });
  const expiredRes = await worker.fetch(
    post("/approvals/was-expired/decision", { decision: "approve" }),
    env as never
  );
  assert.equal(expiredRes.status, 409);
  assert.equal((await expiredRes.json()).status, "expired");
  assert.deepEqual(storedApproval(env, expired.id), expired);
});

test("POST decision on a pending-but-past-expiry record returns 409 expired and persists it", async () => {
  reset();
  const env = makeEnv();
  const past = new Date(Date.now() - 60_000).toISOString();
  seedApproval(env, { id: "too-late", expiresAt: past });

  const res = await worker.fetch(post("/approvals/too-late/decision", { decision: "approve" }), env as never);
  assert.equal(res.status, 409);
  const body = await res.json();
  assert.equal(body.error, "expired");
  assert.equal(body.id, "too-late");
  assert.equal(body.status, "expired");
  assert.equal(body.decidedAt, null);
  assert.equal(body.decidedBy, null);
  assert.equal(storedApproval(env, "too-late")?.status, "expired");
});

test("an agent can create a request and poll GET /approvals/{id} for the decision", async () => {
  reset();
  const env = makeEnv();
  registerDevices(env, 1);

  const created = await worker.fetch(
    agentPost(approvalBody({ title: "Restart pods", agentName: "ops-agent" })),
    env as never
  );
  assert.equal(created.status, 201);
  const record = await created.json();
  assert.equal(apnsCalls().length, 1);

  const pendingRes = await worker.fetch(get(`/approvals/${record.id}`, APPROVAL_API_TOKEN), env as never);
  assert.equal((await pendingRes.json()).status, "pending");

  const decision = await worker.fetch(
    post(`/approvals/${record.id}/decision`, { decision: "deny", reason: "no" }),
    env as never
  );
  assert.equal(decision.status, 200);

  const decidedRes = await worker.fetch(get(`/approvals/${record.id}`, APPROVAL_API_TOKEN), env as never);
  const decided = await decidedRes.json();
  assert.equal(decided.status, "denied");
  assert.equal(decided.denyReason, "no");
  assert.equal(decided.decidedBy, "device");
});

test("cron expires overdue pending approvals, capped at 200 per run", async () => {
  reset();
  const env = makeEnv();
  const past = new Date(Date.now() - 60_000).toISOString();
  const future = new Date(Date.now() + 60 * 60_000).toISOString();
  for (let i = 0; i < 205; i++) {
    seedApproval(env, { id: `overdue-${String(i).padStart(3, "0")}`, expiresAt: past, requestedAt: past });
  }
  seedApproval(env, { id: "future-stays", expiresAt: future });
  seedApproval(env, { id: "approved-stays", status: "approved", expiresAt: past });

  const countStatus = (status: string): number =>
    [...env.DEVICES.store.entries()].filter(
      ([key, value]) => key.startsWith("approval:") && JSON.parse(value).status === status
    ).length;

  await runCron(env);
  assert.equal(countStatus("expired"), 200, "first tick expires exactly the 200-record cap");
  assert.equal(countStatus("pending"), 6, "5 overdue plus the future one remain pending");
  assert.equal(countStatus("approved"), 1);
  assert.equal(apnsCalls().length, 0, "expiring approvals must not push");

  await runCron(env);
  assert.equal(countStatus("expired"), 205, "remaining overdue records expire on the next tick");
  assert.equal(countStatus("pending"), 1);
  assert.equal(storedApproval(env, "future-stays")?.status, "pending");
  assert.equal(storedApproval(env, "approved-stays")?.status, "approved");

  await runCron(env);
  assert.equal(countStatus("expired"), 205, "nothing left to expire");
  assert.equal(apnsCalls().length, 0);
});

test("GET /approvals follows KV cursors across >1000 approval records", async () => {
  reset();
  const env = makeEnv();
  const base = Date.parse("2026-01-01T00:00:00.000Z");
  const total = 1005;
  const future = new Date(Date.now() + 24 * 60 * 60_000).toISOString();
  for (let i = 0; i < total; i++) {
    const id = String(i).padStart(4, "0");
    env.DEVICES.store.set(
      `approval:${id}`,
      JSON.stringify({
        id,
        title: `Request ${i}`,
        agentName: "bulk-agent",
        resource: "prod",
        scopes: ["x"],
        durationMinutes: 15,
        requestedAt: new Date(base + i * 1000).toISOString(),
        expiresAt: future,
        status: "pending",
        decidedAt: null,
        decidedBy: null,
        denyReason: null
      })
    );
  }

  const res = await worker.fetch(get("/approvals?status=all&limit=100"), env as never);
  assert.equal(res.status, 200);
  const items = (await res.json()).items;
  assert.equal(items.length, 100);
  assert.equal(items[0].id, "1004", "newest record lives on the second KV page");
  assert.equal(items[99].id, "0905");
  for (let i = 1; i < items.length; i++) {
    assert.ok(Date.parse(items[i - 1].requestedAt) >= Date.parse(items[i].requestedAt));
  }

  const oversized = await worker.fetch(get("/approvals?status=all&limit=500"), env as never);
  assert.equal(oversized.status, 200);
  assert.equal((await oversized.json()).items.length, 100, "limit is capped at 100");
});

test("/webhook ignores approval records and never carries approval fields", async () => {
  reset();
  const env = makeEnv();
  registerDevices(env, 1);
  seedApproval(env, { id: "pending-approval" });
  seedApproval(env, { id: "approved-approval", status: "approved" });
  const before = env.DEVICES.store.get("approval:pending-approval");

  const res = await worker.fetch(hook({ title: "Heads up", body: "Incident opened" }), env as never);
  assert.equal(res.status, 200);
  const pushes = apnsCalls();
  assert.equal(pushes.length, 1, "approval:* keys must not count as devices");
  const payload = JSON.parse(pushes[0].body);
  assert.equal(payload.approvalId, undefined);
  assert.equal(payload.aps.category, undefined);
  assert.equal(
    env.DEVICES.store.get("approval:pending-approval"),
    before,
    "webhook must not touch approvals"
  );
});