// APNs relay for Camunda Companion — runs on Cloudflare Workers.
//
// Endpoints:
//   GET  /health       → { ok: true }
//   POST /register     → register an APNs device token       (Bearer RELAY_TOKEN)
//   POST /unregister   → remove an APNs device token         (Bearer RELAY_TOKEN)
//   POST /webhook      → send an arbitrary alert to all devices (Bearer WEBHOOK_TOKEN)
//   POST /approvals    → agent asks a human to approve an action  (Bearer APPROVAL_API_TOKEN)
//   GET  /approvals    → list approval requests                  (Bearer APPROVAL_API_TOKEN or RELAY_TOKEN)
//   GET  /approvals/{id} → fetch one approval request            (Bearer APPROVAL_API_TOKEN or RELAY_TOKEN)
//   POST /approvals/{id}/decision → approve or deny a request    (Bearer RELAY_TOKEN)
//
// Cron (every minute): polls the Camunda Orchestration Cluster API for ACTIVE
// incidents and pushes an alert for each incident it has not seen before.
// It also expires overdue pending approval requests (capped per run).

interface KVNamespace {
  get(key: string): Promise<string | null>;
  put(key: string, value: string, options?: { expirationTtl?: number }): Promise<void>;
  delete(key: string): Promise<void>;
  list(options?: { prefix?: string; cursor?: string; limit?: number }): Promise<{
    keys: { name: string }[];
    list_complete?: boolean;
    cursor?: string;
  }>;
}

export interface Env {
  DEVICES: KVNamespace;
  APNS_TOPIC: string;
  APNS_KEY_P8: string;
  APNS_KEY_ID: string;
  APNS_TEAM_ID: string;
  RELAY_TOKEN?: string;
  WEBHOOK_TOKEN?: string;
  APPROVAL_API_TOKEN?: string;
  CAMUNDA_BASE_URL?: string;
  CAMUNDA_TOKEN_URL?: string;
  CAMUNDA_CLIENT_ID?: string;
  CAMUNDA_CLIENT_SECRET?: string;
  CAMUNDA_AUDIENCE?: string;
  CAMUNDA_TIMEOUT_MS?: string | number;
  APNS_TIMEOUT_MS?: string | number;
  PUSH_CAP?: string | number;
}

interface CamundaIncident {
  incidentKey: number | string;
  errorType?: string;
  errorMessage?: string;
  processInstanceKey?: number | string;
  elementId?: string;
  state?: string;
}

type ApprovalStatus = "pending" | "approved" | "denied" | "expired";

interface ApprovalRecord {
  id: string;
  title: string;
  agentName: string;
  agentId?: string;
  resource: string;
  scopes: string[];
  justification?: string;
  bindingCode?: string;
  durationMinutes: number;
  requestedAt: string;
  expiresAt: string;
  status: ApprovalStatus;
  decidedAt: string | null;
  decidedBy: string | null;
  denyReason: string | null;
}

const APPROVAL_PREFIX = "approval:";
const APPROVAL_DEFAULT_DURATION_MINUTES = 15;
const APPROVAL_MAX_DURATION_MINUTES = 1440;
const APPROVAL_LIST_DEFAULT_LIMIT = 50;
const APPROVAL_LIST_MAX_LIMIT = 100;
const APPROVAL_CRON_SWEEP_CAP = 200;

const APNS_HOST = "https://api.push.apple.com";
const APNS_JWT_TTL_SECONDS = 3000; // Apple allows up to 1 hour; refresh at 50 minutes.

// Workers has no default fetch timeout — a hung upstream would otherwise keep
// the cron invocation alive until the platform kills it and lose the tick.
const DEFAULT_FETCH_TIMEOUT_MS = 8000;

// Workers' free plan allows 50 subrequests per invocation. A poll spends 2 on
// Camunda (token + search), so cap APNs sends to leave headroom and defer the
// rest to the next tick instead of failing the whole run.
const MAX_PUSHES_PER_RUN = 40;

type APNsJWT = { token: string; expiresAt: number; cacheKey: string };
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
      const title = typeof body?.title === "string" && body.title.length > 0 ? body.title : "Consent Companion";
      const message = typeof body?.body === "string" ? body.body : "";
      if (!message) return json({ error: "body is required" }, 400);
      await broadcast(env, title, message);
      return json({ ok: true });
    }

    if (request.method === "GET" && url.pathname === "/approvals") {
      if (!isAuthorizedForApprovalRead(request, env)) return json({ error: "unauthorized" }, 401);
      return listApprovals(url, env);
    }

    if (request.method === "POST" && url.pathname === "/approvals") {
      if (!isAuthorized(request, env.APPROVAL_API_TOKEN)) return json({ error: "unauthorized" }, 401);
      return createApproval(request, env);
    }

    const decisionMatch = url.pathname.match(/^\/approvals\/([^/]+)\/decision$/);
    if (request.method === "POST" && decisionMatch) {
      if (!isAuthorized(request, env.RELAY_TOKEN)) return json({ error: "unauthorized" }, 401);
      const id = safeDecode(decisionMatch[1]);
      if (!id || !isValidApprovalId(id)) return json({ error: "invalid approval id" }, 400);
      return decideApproval(request, env, id);
    }

    const approvalMatch = url.pathname.match(/^\/approvals\/([^/]+)$/);
    if (request.method === "GET" && approvalMatch) {
      if (!isAuthorizedForApprovalRead(request, env)) return json({ error: "unauthorized" }, 401);
      const id = safeDecode(approvalMatch[1]);
      if (!id || !isValidApprovalId(id)) return json({ error: "invalid approval id" }, 400);
      return getApproval(env, id);
    }

    return json({ error: "not found" }, 404);
  },

  async scheduled(_event: unknown, env: Env, ctx: { waitUntil(promise: Promise<unknown>): void }): Promise<void> {
    // Never let a failed poll turn into an unhandled rejection: the cron would
    // simply retry on the next minute anyway.
    ctx.waitUntil(pollIncidents(env).catch((error) => console.error("scheduled poll failed", error)));
    // Expire overdue approval requests so a stale request cannot be approved
    // after its window has passed. Capped per run to bound KV operations.
    ctx.waitUntil(
      sweepExpiredApprovals(env, APPROVAL_CRON_SWEEP_CAP).catch((error) =>
        console.error("approval sweep failed", error)
      )
    );
  }
};

// MARK: - Camunda polling

async function pollIncidents(env: Env): Promise<void> {
  if (!env.CAMUNDA_BASE_URL || !env.CAMUNDA_TOKEN_URL || !env.CAMUNDA_CLIENT_ID || !env.CAMUNDA_CLIENT_SECRET) {
    return;
  }

  let incidents: CamundaIncident[];
  try {
    const token = await fetchCamundaToken(env);
    if (!token) return;

    const base = env.CAMUNDA_BASE_URL.replace(/\/+$/, "");
    const response = await fetch(`${base}/incidents/search`, {
      method: "POST",
      headers: { authorization: `Bearer ${token}`, "content-type": "application/json" },
      body: JSON.stringify({ filter: { state: "ACTIVE" }, page: { limit: 20 } }),
      signal: AbortSignal.timeout(camundaTimeoutMs(env))
    });
    if (!response.ok) {
      console.error("incident search failed", response.status, await response.text());
      return;
    }

    const data = (await response.json()) as { items?: CamundaIncident[] };
    incidents = data.items ?? [];
  } catch (error) {
    // Timeouts and network failures land here: log and leave the seen state
    // untouched so the next tick retries the poll from scratch.
    console.error("camunda poll failed", error);
    return;
  }

  const keys = incidents.map((i) => String(i.incidentKey));

  const seenRaw = await env.DEVICES.get("state:seen-incidents");
  const seen = parseSeenList(seenRaw);

  // First run: record what is already open so the phone is not spammed.
  if (seenRaw === null) {
    await env.DEVICES.put("state:seen-incidents", JSON.stringify(keys.slice(-200)));
    return;
  }

  const fresh = incidents.filter((i) => !seen.has(String(i.incidentKey)));
  const completed = new Set<string>();
  if (fresh.length > 0) {
    const cap = maxPushesPerRun(env);
    let pushes = 0;
    try {
      const devices = await listDeviceTokens(env);
      incidentLoop: for (const incident of fresh) {
        const title = `Incident: ${incident.errorType ?? "new"}`;
        const message = incident.errorMessage ?? `Process instance ${incident.processInstanceKey ?? "?"}`;
        for (const device of devices) {
          if (pushes >= cap) {
            // Out of push budget: stop sending and leave this incident (and
            // all later ones) out of `completed`, so they stay unseen and are
            // retried on the next tick. Reuses the completed-set merge below.
            console.warn("push cap reached; deferring remaining incidents to the next tick", cap);
            break incidentLoop;
          }
          await sendPush(env, device, {
            aps: { alert: { title, body: message }, sound: "default" },
            incidentKey: incident.incidentKey
          });
          pushes++;
        }
        completed.add(String(incident.incidentKey));
      }
    } catch (error) {
      // A thrown error means the push loop stopped early: only the incidents we
      // finished are marked as seen, so the rest are retried on the next tick.
      console.error("incident push loop failed", error);
    }
  }

  const freshKeys = new Set(fresh.map((i) => String(i.incidentKey)));
  const merged = Array.from(
    new Set([...seen, ...keys.filter((k) => !freshKeys.has(k) || completed.has(k))])
  ).slice(-200);
  // Skip the write when nothing changed: KV allows 1,000 writes/day on the free
  // plan, and an idle per-minute cron would otherwise burn 1,440 of them.
  const unchanged = merged.length === seen.size && merged.every((key) => seen.has(key));
  if (!unchanged) {
    await env.DEVICES.put("state:seen-incidents", JSON.stringify(merged));
  }
}

function parseSeenList(raw: string | null): Set<string> {
  if (!raw) return new Set();
  try {
    const parsed = JSON.parse(raw) as unknown;
    if (!Array.isArray(parsed)) return new Set();
    return new Set(parsed.filter((v): v is string => typeof v === "string").map(String));
  } catch {
    // Corrupt state should degrade to "nothing seen" rather than crash the cron.
    console.error("seen-incidents state was not valid JSON; resetting");
    return new Set();
  }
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
    body: new URLSearchParams(params),
    signal: AbortSignal.timeout(camundaTimeoutMs(env))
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
  // Webhooks share the same generous per-invocation cap as polling: the free
  // plan only allows 50 subrequests per invocation, so an uncapped fan-out to
  // many devices would fail partway through. There is no retry state for
  // webhooks (unlike incidents), so devices past the cap are skipped; raise
  // PUSH_CAP on a paid plan if you need a larger broadcast.
  const cap = maxPushesPerRun(env);
  let pushes = 0;
  for (const device of devices) {
    if (pushes >= cap) {
      console.warn("webhook push cap reached; dropping remaining devices", cap);
      break;
    }
    await sendPush(env, device, {
      aps: { alert: { title, body: message }, sound: "default" }
    });
    pushes++;
  }
}

async function listDeviceTokens(env: Env): Promise<string[]> {
  const tokens: string[] = [];
  let cursor: string | undefined;
  for (;;) {
    const page = await env.DEVICES.list(cursor ? { prefix: "device:", cursor } : { prefix: "device:" });
    for (const key of page.keys) tokens.push(key.name.replace(/^device:/, ""));
    // KV pages at 1000 keys; `list_complete === false` means there is a cursor
    // to follow. Mocks/older bindings that omit the flag are treated as done.
    if (page.list_complete === false && page.cursor) {
      cursor = page.cursor;
      continue;
    }
    return tokens;
  }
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
    body: JSON.stringify(payload),
    signal: AbortSignal.timeout(apnsTimeoutMs(env))
  });

  if (response.status === 410) {
    // Apple says this token is no longer active — drop it.
    await env.DEVICES.delete(`device:${deviceToken}`);
  } else if (!response.ok) {
    const detail = await response.text();
    // Malformed / wrong-environment tokens also never work again; drop those too
    // so we do not keep retrying them on every poll.
    if (response.status === 400 && /BadDeviceToken|DeviceTokenNotForTopic|Unregistered/.test(detail)) {
      await env.DEVICES.delete(`device:${deviceToken}`);
    } else {
      // 403 means the provider JWT was rejected (rotated key, wrong key id, clock
      // skew). Drop the cache so the next attempt signs a fresh token instead of
      // failing for the rest of the ~50 minute TTL.
      if (response.status === 403) cachedAPNsJWT = null;
      console.error("APNs error", response.status, detail);
    }
  }
}

async function apnsJWT(env: Env): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  const cacheKey = `${env.APNS_TEAM_ID}:${env.APNS_KEY_ID}`;
  if (cachedAPNsJWT && cachedAPNsJWT.cacheKey === cacheKey && cachedAPNsJWT.expiresAt > now + 60) {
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
  cachedAPNsJWT = { token, expiresAt: now + APNS_JWT_TTL_SECONDS, cacheKey };
  return token;
}

// MARK: - Agent approvals

async function createApproval(request: Request, env: Env): Promise<Response> {
  const body = await safeJson(request);
  if (!isPlainObject(body)) return json({ error: "body must be a JSON object" }, 400);

  const title = nonEmptyString(body.title);
  if (!title) return json({ error: "title must be a non-empty string" }, 400);
  const agentName = nonEmptyString(body.agentName);
  if (!agentName) return json({ error: "agentName must be a non-empty string" }, 400);
  const resource = nonEmptyString(body.resource);
  if (!resource) return json({ error: "resource must be a non-empty string" }, 400);

  if (
    !Array.isArray(body.scopes) ||
    body.scopes.length === 0 ||
    !body.scopes.every((scope) => typeof scope === "string" && scope.trim().length > 0)
  ) {
    return json({ error: "scopes must be a non-empty array of non-empty strings" }, 400);
  }
  const scopes = body.scopes as string[];

  const agentId = optionalNonEmptyString(body.agentId);
  if (agentId === INVALID_STRING) return json({ error: "agentId must be a string" }, 400);
  const justification = optionalNonEmptyString(body.justification);
  if (justification === INVALID_STRING) return json({ error: "justification must be a string" }, 400);
  const bindingCode = optionalNonEmptyString(body.bindingCode);
  if (bindingCode === INVALID_STRING) return json({ error: "bindingCode must be a string" }, 400);

  let durationMinutes = APPROVAL_DEFAULT_DURATION_MINUTES;
  if (body.durationMinutes !== undefined && body.durationMinutes !== null) {
    if (typeof body.durationMinutes !== "number" || !Number.isFinite(body.durationMinutes)) {
      return json({ error: "durationMinutes must be a number" }, 400);
    }
    durationMinutes = Math.min(
      APPROVAL_MAX_DURATION_MINUTES,
      Math.max(1, Math.floor(body.durationMinutes))
    );
  }

  const id = crypto.randomUUID();
  const now = new Date();
  const record: ApprovalRecord = {
    id,
    title,
    agentName,
    ...(agentId ? { agentId } : {}),
    resource,
    scopes,
    ...(justification ? { justification } : {}),
    ...(bindingCode ? { bindingCode } : {}),
    durationMinutes,
    requestedAt: now.toISOString(),
    expiresAt: new Date(now.getTime() + durationMinutes * 60_000).toISOString(),
    status: "pending",
    decidedAt: null,
    decidedBy: null,
    denyReason: null
  };

  await env.DEVICES.put(`${APPROVAL_PREFIX}${id}`, JSON.stringify(record));

  // Best effort: the request is already stored, so a push failure must not
  // fail the create call. The phone can still pick it up from GET /approvals.
  await pushApprovalRequest(env, record);

  return json(record, 201);
}

async function pushApprovalRequest(env: Env, record: ApprovalRecord): Promise<void> {
  const devices = await listDeviceTokens(env);
  if (devices.length === 0) return;

  const payload: Record<string, unknown> = {
    aps: {
      alert: {
        title: `Approval needed: ${record.agentName}`,
        body: `${record.title} — ${record.resource}`
      },
      sound: "default",
      category: "APPROVAL"
    },
    approvalId: record.id
  };
  if (record.bindingCode) payload.bindingCode = record.bindingCode;

  const cap = maxPushesPerRun(env);
  let pushes = 0;
  for (const device of devices) {
    if (pushes >= cap) {
      console.warn("approval push cap reached; dropping remaining devices", cap);
      break;
    }
    try {
      await sendPush(env, device, payload);
    } catch (error) {
      console.error("approval push failed", error);
    }
    pushes++;
  }
}

async function listApprovals(url: URL, env: Env): Promise<Response> {
  const rawStatus = url.searchParams.get("status");
  const status = rawStatus === null || rawStatus === "" ? "pending" : rawStatus;
  if (status !== "pending" && status !== "all") {
    return json({ error: "status must be pending or all" }, 400);
  }

  let limit = APPROVAL_LIST_DEFAULT_LIMIT;
  const rawLimit = url.searchParams.get("limit");
  if (rawLimit !== null && rawLimit !== "") {
    const parsed = Number(rawLimit);
    if (Number.isFinite(parsed) && parsed >= 1) {
      limit = Math.min(APPROVAL_LIST_MAX_LIMIT, Math.floor(parsed));
    }
  }

  // Sweep first so a listing never shows an overdue request as still pending.
  const records = await sweepApprovals(env);
  const items = (status === "all" ? records : records.filter((r) => r.status === "pending")).sort(
    (a, b) => timestamp(b.requestedAt) - timestamp(a.requestedAt)
  );

  return json({ items: items.slice(0, limit) });
}

async function getApproval(env: Env, id: string): Promise<Response> {
  const record = await loadAndSweepApproval(env, id);
  if (!record) return json({ error: "not found" }, 404);
  return json(record);
}

async function decideApproval(request: Request, env: Env, id: string): Promise<Response> {
  const body = await safeJson(request);
  if (!isPlainObject(body)) return json({ error: "decision must be approve or deny" }, 400);
  const decision = body.decision;
  if (decision !== "approve" && decision !== "deny") {
    return json({ error: "decision must be approve or deny" }, 400);
  }

  const record = await loadApproval(env, id);
  if (!record) return json({ error: "not found" }, 404);

  if (record.status !== "pending") {
    // Already approved/denied/expired: never overwrite a final decision.
    return json(record, 409);
  }

  if (isPastExpiry(record)) {
    record.status = "expired";
    await env.DEVICES.put(`${APPROVAL_PREFIX}${record.id}`, JSON.stringify(record));
    return json({ error: "expired", ...record }, 409);
  }

  record.status = decision === "approve" ? "approved" : "denied";
  record.decidedAt = new Date().toISOString();
  record.decidedBy = typeof body.by === "string" && body.by.trim().length > 0 ? body.by : "device";
  record.denyReason =
    decision === "deny" && typeof body.reason === "string" && body.reason.trim().length > 0
      ? body.reason
      : null;

  await env.DEVICES.put(`${APPROVAL_PREFIX}${record.id}`, JSON.stringify(record));
  return json(record);
}

async function loadApproval(env: Env, id: string): Promise<ApprovalRecord | null> {
  const raw = await env.DEVICES.get(`${APPROVAL_PREFIX}${id}`);
  if (raw === null) return null;
  return parseApproval(raw);
}

// Read one record and expire it if its window has passed.
async function loadAndSweepApproval(env: Env, id: string): Promise<ApprovalRecord | null> {
  const record = await loadApproval(env, id);
  if (!record) return null;
  if (record.status === "pending" && isPastExpiry(record)) {
    record.status = "expired";
    await env.DEVICES.put(`${APPROVAL_PREFIX}${record.id}`, JSON.stringify(record));
  }
  return record;
}

// Read every approval record, flipping overdue pending ones to `expired` and
// persisting the change. Follows KV cursors so >1,000 approvals work.
// `maxExpirations` bounds the number of writes (used by cron); when the cap is
// reached scanning stops early and the returned list may be partial.
async function sweepApprovals(env: Env, maxExpirations?: number): Promise<ApprovalRecord[]> {
  const records: ApprovalRecord[] = [];
  let expirations = 0;
  let cursor: string | undefined;
  for (;;) {
    const page = await env.DEVICES.list(
      cursor ? { prefix: APPROVAL_PREFIX, cursor } : { prefix: APPROVAL_PREFIX }
    );
    for (const key of page.keys) {
      const raw = await env.DEVICES.get(key.name);
      if (raw === null) continue;
      const record = parseApproval(raw);
      if (!record) continue;
      if (record.status === "pending" && isPastExpiry(record)) {
        record.status = "expired";
        await env.DEVICES.put(key.name, JSON.stringify(record));
        expirations++;
        records.push(record);
        if (maxExpirations !== undefined && expirations >= maxExpirations) return records;
        continue;
      }
      records.push(record);
    }
    if (page.list_complete === false && page.cursor) {
      cursor = page.cursor;
      continue;
    }
    return records;
  }
}

async function sweepExpiredApprovals(env: Env, maxExpirations: number): Promise<void> {
  await sweepApprovals(env, maxExpirations);
}

function parseApproval(raw: string): ApprovalRecord | null {
  try {
    const parsed = JSON.parse(raw) as unknown;
    if (!isPlainObject(parsed)) return null;
    if (typeof parsed.id !== "string" || typeof parsed.status !== "string") return null;
    if (typeof parsed.requestedAt !== "string" || typeof parsed.expiresAt !== "string") return null;
    return parsed as unknown as ApprovalRecord;
  } catch {
    console.error("approval record was not valid JSON; skipping");
    return null;
  }
}

function isPastExpiry(record: ApprovalRecord): boolean {
  const expires = Date.parse(record.expiresAt);
  return Number.isFinite(expires) && expires <= Date.now();
}

function isAuthorizedForApprovalRead(request: Request, env: Env): boolean {
  // Fail closed: isAuthorized() returns false for an unset/empty expected token.
  return isAuthorized(request, env.APPROVAL_API_TOKEN) || isAuthorized(request, env.RELAY_TOKEN);
}

function isValidApprovalId(id: string): boolean {
  return /^[A-Za-z0-9-]{1,64}$/.test(id);
}

function safeDecode(segment: string): string | null {
  try {
    return decodeURIComponent(segment);
  } catch {
    return null;
  }
}

function isPlainObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function nonEmptyString(value: unknown): string | null {
  return typeof value === "string" && value.trim().length > 0 ? value : null;
}

// Sentinel for optional string fields: distinguishes "absent" (undefined) from
// "present but not a string" (invalid).
const INVALID_STRING = Symbol("invalid-string");

function optionalNonEmptyString(value: unknown): string | undefined | typeof INVALID_STRING {
  if (value === undefined || value === null) return undefined;
  if (typeof value !== "string") return INVALID_STRING;
  return value.trim().length > 0 ? value : undefined;
}

function timestamp(iso: string): number {
  const parsed = Date.parse(iso);
  return Number.isFinite(parsed) ? parsed : 0;
}

// MARK: - Helpers

// Env vars arrive as strings from wrangler.toml / secrets, but tests may pass
// numbers. Anything missing, empty, non-numeric, or non-positive falls back to
// the compile-time default.
function positiveNumber(raw: string | number | undefined, fallback: number): number {
  if (raw === undefined || raw === null || raw === "") return fallback;
  const parsed = Number(raw);
  return Number.isFinite(parsed) && parsed > 0 ? Math.max(1, Math.floor(parsed)) : fallback;
}

function camundaTimeoutMs(env: Env): number {
  return positiveNumber(env.CAMUNDA_TIMEOUT_MS, DEFAULT_FETCH_TIMEOUT_MS);
}

function apnsTimeoutMs(env: Env): number {
  return positiveNumber(env.APNS_TIMEOUT_MS, DEFAULT_FETCH_TIMEOUT_MS);
}

function maxPushesPerRun(env: Env): number {
  return positiveNumber(env.PUSH_CAP, MAX_PUSHES_PER_RUN);
}

function isAuthorized(request: Request, expectedToken?: string): boolean {
  if (!expectedToken) return false;
  const header = request.headers.get("authorization") ?? "";
  const prefix = "Bearer ";
  if (header.length <= prefix.length || header.slice(0, prefix.length) !== prefix) return false;
  return constantTimeEqual(header.slice(prefix.length), expectedToken);
}

// Length-independent, char-by-char comparison so a wrong token cannot be
// discovered byte-by-byte from response timing.
function constantTimeEqual(a: string, b: string): boolean {
  let diff = a.length ^ b.length;
  const max = Math.max(a.length, b.length);
  for (let i = 0; i < max; i++) {
    diff |= (a.charCodeAt(i) || 0) ^ (b.charCodeAt(i) || 0);
  }
  return diff === 0;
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
  // Strip the PEM armour lines (BEGIN/END markers) and any whitespace.
  const b64 = normalized
    .split("\n")
    .filter((line) => !line.startsWith("-----"))
    .join("")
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
