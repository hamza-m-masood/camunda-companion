// APNs relay for Camunda Companion — runs on Cloudflare Workers.
//
// Endpoints:
//   GET  /health       → { ok: true }
//   POST /register     → register an APNs device token       (Bearer RELAY_TOKEN)
//   POST /unregister   → remove an APNs device token         (Bearer RELAY_TOKEN)
//   POST /webhook      → send an arbitrary alert to all devices (Bearer WEBHOOK_TOKEN)
//
// Cron (every minute): polls the Camunda Orchestration Cluster API for ACTIVE
// incidents and pushes an alert for each incident it has not seen before.

interface KVNamespace {
  get(key: string): Promise<string | null>;
  put(key: string, value: string, options?: { expirationTtl?: number }): Promise<void>;
  delete(key: string): Promise<void>;
  list(options?: { prefix?: string }): Promise<{ keys: { name: string }[] }>;
}

export interface Env {
  DEVICES: KVNamespace;
  APNS_TOPIC: string;
  APNS_KEY_P8: string;
  APNS_KEY_ID: string;
  APNS_TEAM_ID: string;
  RELAY_TOKEN?: string;
  WEBHOOK_TOKEN?: string;
  CAMUNDA_BASE_URL?: string;
  CAMUNDA_TOKEN_URL?: string;
  CAMUNDA_CLIENT_ID?: string;
  CAMUNDA_CLIENT_SECRET?: string;
  CAMUNDA_AUDIENCE?: string;
}

interface CamundaIncident {
  incidentKey: number | string;
  errorType?: string;
  errorMessage?: string;
  processInstanceKey?: number | string;
  elementId?: string;
  state?: string;
}

const APNS_HOST = "https://api.push.apple.com";
const APNS_JWT_TTL_SECONDS = 3000; // Apple allows up to 1 hour; refresh at 50 minutes.

type APNsJWT = { token: string; expiresAt: number };
let cachedAPNsJWT: APNsJWT | null = null;

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);

    if (request.method === "GET" && url.pathname === "/health") {
      return json({ ok: true });
    }

    if (request.method === "POST" && url.pathname === "/register") {
      if (!isAuthorized(request, env.RELAY_TOKEN)) return json({ error: "unauthorized" }, 401);
      const body = (await safeJson(request)) as { deviceToken?: unknown } | null;
      const deviceToken = typeof body?.deviceToken === "string" ? body.deviceToken : "";
      if (!/^[0-9a-f]{64}$/.test(deviceToken)) {
        return json({ error: "deviceToken must be 64 lowercase hex characters" }, 400);
      }
      await env.DEVICES.put(
        `device:${deviceToken}`,
        JSON.stringify({ registeredAt: new Date().toISOString() })
      );
      return json({ ok: true });
    }

    if (request.method === "POST" && url.pathname === "/unregister") {
      if (!isAuthorized(request, env.RELAY_TOKEN)) return json({ error: "unauthorized" }, 401);
      const body = (await safeJson(request)) as { deviceToken?: unknown } | null;
      const deviceToken = typeof body?.deviceToken === "string" ? body.deviceToken : "";
      if (!/^[0-9a-f]{64}$/.test(deviceToken)) {
        return json({ error: "deviceToken must be 64 lowercase hex characters" }, 400);
      }
      await env.DEVICES.delete(`device:${deviceToken}`);
      return json({ ok: true });
    }

    if (request.method === "POST" && url.pathname === "/webhook") {
      if (!isAuthorized(request, env.WEBHOOK_TOKEN)) return json({ error: "unauthorized" }, 401);
      const body = (await safeJson(request)) as { title?: unknown; body?: unknown } | null;
      const title = typeof body?.title === "string" && body.title.length > 0 ? body.title : "Camunda Companion";
      const message = typeof body?.body === "string" ? body.body : "";
      if (!message) return json({ error: "body is required" }, 400);
      await broadcast(env, title, message);
      return json({ ok: true });
    }

    return json({ error: "not found" }, 404);
  },

  async scheduled(_event: unknown, env: Env, ctx: { waitUntil(promise: Promise<unknown>): void }): Promise<void> {
    ctx.waitUntil(pollIncidents(env));
  }
};

// MARK: - Camunda polling

async function pollIncidents(env: Env): Promise<void> {
  if (!env.CAMUNDA_BASE_URL || !env.CAMUNDA_TOKEN_URL || !env.CAMUNDA_CLIENT_ID || !env.CAMUNDA_CLIENT_SECRET) {
    return;
  }
  const token = await fetchCamundaToken(env);
  if (!token) return;

  const base = env.CAMUNDA_BASE_URL.replace(/\/+$/, "");
  const response = await fetch(`${base}/incidents/search`, {
    method: "POST",
    headers: { authorization: `Bearer ${token}`, "content-type": "application/json" },
    body: JSON.stringify({ filter: { state: "ACTIVE" }, page: { limit: 20 } })
  });
  if (!response.ok) {
    console.error("incident search failed", response.status, await response.text());
    return;
  }

  const data = (await response.json()) as { items?: CamundaIncident[] };
  const incidents = data.items ?? [];
  const keys = incidents.map((i) => String(i.incidentKey));

  const seenRaw = await env.DEVICES.get("state:seen-incidents");
  const seen = new Set<string>(seenRaw ? (JSON.parse(seenRaw) as string[]) : []);

  // First run: record what is already open so the phone is not spammed.
  if (seenRaw === null) {
    await env.DEVICES.put("state:seen-incidents", JSON.stringify(keys.slice(-200)));
    return;
  }

  const fresh = incidents.filter((i) => !seen.has(String(i.incidentKey)));
  if (fresh.length > 0) {
    const devices = await listDeviceTokens(env);
    for (const incident of fresh) {
      const title = `Incident: ${incident.errorType ?? "new"}`;
      const message = incident.errorMessage ?? `Process instance ${incident.processInstanceKey ?? "?"}`;
      for (const device of devices) {
        await sendPush(env, device, {
          aps: { alert: { title, body: message }, sound: "default" },
          incidentKey: incident.incidentKey
        });
      }
    }
  }

  const merged = Array.from(new Set([...seen, ...keys])).slice(-200);
  await env.DEVICES.put("state:seen-incidents", JSON.stringify(merged));
}

async function fetchCamundaToken(env: Env): Promise<string | null> {
  const params: Record<string, string> = {
    grant_type: "client_credentials",
    client_id: env.CAMUNDA_CLIENT_ID ?? "",
    client_secret: env.CAMUNDA_CLIENT_SECRET ?? ""
  };
  if (env.CAMUNDA_AUDIENCE) params.audience = env.CAMUNDA_AUDIENCE;

  const response = await fetch(env.CAMUNDA_TOKEN_URL ?? "", {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams(params)
  });
  if (!response.ok) {
    console.error("camunda token request failed", response.status, await response.text());
    return null;
  }
  const data = (await response.json()) as { access_token?: string };
  return data.access_token ?? null;
}

// MARK: - APNs

async function broadcast(env: Env, title: string, message: string): Promise<void> {
  const devices = await listDeviceTokens(env);
  for (const device of devices) {
    await sendPush(env, device, {
      aps: { alert: { title, body: message }, sound: "default" }
    });
  }
}

async function listDeviceTokens(env: Env): Promise<string[]> {
  const listed = await env.DEVICES.list({ prefix: "device:" });
  return listed.keys.map((k) => k.name.replace(/^device:/, ""));
}

async function sendPush(env: Env, deviceToken: string, payload: unknown): Promise<void> {
  let jwt: string;
  try {
    jwt = await apnsJWT(env);
  } catch (error) {
    console.error("APNs JWT signing failed", error);
    return;
  }

  const response = await fetch(`${APNS_HOST}/3/device/${deviceToken}`, {
    method: "POST",
    headers: {
      authorization: `bearer ${jwt}`,
      "apns-topic": env.APNS_TOPIC,
      "apns-push-type": "alert",
      "apns-priority": "10"
    },
    body: JSON.stringify(payload)
  });

  if (response.status === 410) {
    // Apple says this token is no longer active — drop it.
    await env.DEVICES.delete(`device:${deviceToken}`);
  } else if (!response.ok) {
    console.error("APNs error", response.status, await response.text());
  }
}

async function apnsJWT(env: Env): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  if (cachedAPNsJWT && cachedAPNsJWT.expiresAt > now + 60) {
    return cachedAPNsJWT.token;
  }

  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToArrayBuffer(env.APNS_KEY_P8),
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"]
  );

  const header = b64url(JSON.stringify({ alg: "ES256", kid: env.APNS_KEY_ID }));
  const claims = b64url(JSON.stringify({ iss: env.APNS_TEAM_ID, iat: now }));
  const signingInput = `${header}.${claims}`;
  const signature = await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" },
    key,
    new TextEncoder().encode(signingInput)
  );

  const token = `${signingInput}.${b64urlBytes(new Uint8Array(signature))}`;
  cachedAPNsJWT = { token, expiresAt: now + APNS_JWT_TTL_SECONDS };
  return token;
}

// MARK: - Helpers

function isAuthorized(request: Request, expectedToken?: string): boolean {
  if (!expectedToken) return false;
  const header = request.headers.get("authorization") ?? "";
  return header === `Bearer ${expectedToken}`;
}

async function safeJson(request: Request): Promise<unknown> {
  try {
    return await request.json();
  } catch {
    return null;
  }
}

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json" }
  });
}

function pemToArrayBuffer(pem: string): ArrayBuffer {
  const normalized = pem.replace(/\\n/g, "\n").replace(/\r/g, "");
  const b64 = normalized
    .replace(/-----BEGIN PRIVATE KEY-----/, "")
    .replace(/-----END PRIVATE KEY-----/, "")
    .replace(/\s+/g, "");
  const binary = atob(b64);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
  return bytes.buffer;
}

function b64urlBytes(bytes: Uint8Array): string {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function b64url(input: string): string {
  return b64urlBytes(new TextEncoder().encode(input));
}
