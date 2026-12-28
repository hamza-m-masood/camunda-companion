# camunda-companion-push

Small Cloudflare Worker that delivers APNs push notifications for Camunda Companion.

- **`POST /register` / `POST /unregister`** — the app registers / removes its APNs device token (auth: `Authorization: Bearer <RELAY_TOKEN>`).
- **`POST /webhook`** — broadcast an alert to every registered device, e.g. from a Camunda webhook connector or task listener (auth: `Authorization: Bearer <WEBHOOK_TOKEN>`).
- **Cron, every minute** — polls the Orchestration Cluster REST API (`POST /v2/incidents/search`, `state: ACTIVE`) with client-credentials auth and pushes an alert for every incident it has not seen before. The first run only records what is already open, so the phone is not spammed.
- **`GET /health`** — liveness check.
- **`POST /approvals` / `GET /approvals` / `GET /approvals/{id}` / `POST /approvals/{id}/decision`** — agent-approval API: an AI agent asks a human to approve an action (auth: agent-facing `APPROVAL_API_TOKEN`), the phone gets an `APPROVAL`-category push and approves or denies it (auth: `RELAY_TOKEN`), and the agent polls for the decision.

APNs auth uses an ES256 JWT signed with your `.p8` key via WebCrypto — no dependencies.

## API

| Route | Auth | Body | Responses |
| --- | --- | --- | --- |
| `GET /health` | none | – | `200 {"ok":true}` |
| `POST /register` | `Bearer RELAY_TOKEN` | `{"deviceToken":"<64 lowercase hex>"}` | `200 {"ok":true}`, `400` bad token, `401` |
| `POST /unregister` | `Bearer RELAY_TOKEN` | `{"deviceToken":"<64 lowercase hex>"}` | `200 {"ok":true}`, `400`, `401` |
| `POST /webhook` | `Bearer WEBHOOK_TOKEN` | `{"title":"…","body":"…"}` (`title` optional) | `200 {"ok":true}`, `400` missing `body`, `401` |
| `GET /approvals` | `Bearer APPROVAL_API_TOKEN` or `Bearer RELAY_TOKEN` | query `status=pending\|all` (default `pending`), `limit` (default 50, max 100) | `200 {"items":[…]}`, `400`, `401` |
| `POST /approvals` | `Bearer APPROVAL_API_TOKEN` | `{"title":"…","agentName":"…","resource":"…","scopes":["…"],"agentId?":"…","justification?":"…","bindingCode?":"…","durationMinutes?":15}` | `201 <record>`, `400`, `401` |
| `GET /approvals/{id}` | `Bearer APPROVAL_API_TOKEN` or `Bearer RELAY_TOKEN` | – | `200 <record>`, `400` malformed id, `404` |
| `POST /approvals/{id}/decision` | `Bearer RELAY_TOKEN` | `{"decision":"approve"\|"deny","reason?":"…","by?":"…"}` | `200 <record>`, `400`, `404`, `409` already decided / `409 {"error":"expired",…}` |

Any other route or method returns `404`. A missing or unset `RELAY_TOKEN` / `WEBHOOK_TOKEN` / `APPROVAL_API_TOKEN` fails closed (`401`). The list is sorted by `requestedAt` descending.

An approval record looks like this (stored in KV under `approval:<uuid>`):

```json
{
  "id": "0d5a2f0e-6b1c-4d0e-9c3a-2f7b8a1c4e55",
  "title": "Deploy release 1.4.0",
  "agentName": "release-bot",
  "agentId": "release-bot-prod",
  "resource": "prod/cluster-a",
  "scopes": ["deploy:write", "pods:read"],
  "justification": "Hotfix for incident 123",
  "bindingCode": "K7Q2-9XZ4",
  "durationMinutes": 15,
  "requestedAt": "2026-01-02T10:00:00.000Z",
  "expiresAt": "2026-01-02T10:15:00.000Z",
  "status": "pending",
  "decidedAt": null,
  "decidedBy": null,
  "denyReason": null
}
```

`status` is one of `pending`, `approved`, `denied`, `expired`. `decidedBy` defaults to `"device"` when the decision body omits `by`; `denyReason` stores `reason` for denials and is `null` for approvals. A request that is still `pending` after `expiresAt` is persisted as `expired` the next time the list is read, `GET /approvals/{id}` is called for it, or the minute cron runs.

## Deploy

```sh
cd push-relay
npm install
npx wrangler kv namespace create DEVICES        # paste the id into wrangler.toml
npx wrangler secret put APNS_KEY_P8             # paste the contents of AuthKey_XXXXXXXXXX.p8
npx wrangler secret put APNS_KEY_ID
npx wrangler secret put APNS_TEAM_ID
npx wrangler secret put RELAY_TOKEN             # generate: openssl rand -hex 32
npx wrangler secret put WEBHOOK_TOKEN           # optional; omit to disable /webhook
npx wrangler secret put APPROVAL_API_TOKEN      # optional; agent-facing token for POST /approvals
npx wrangler deploy
```

Required secrets: `APNS_KEY_P8`, `APNS_KEY_ID`, `APNS_TEAM_ID`, `RELAY_TOKEN`. Everything else is optional:
`WEBHOOK_TOKEN` (without it `/webhook` always returns 401), `APPROVAL_API_TOKEN` (without it
`POST /approvals` always returns 401 and agents cannot create requests; device reads still work with
`RELAY_TOKEN`) and the Camunda pair below.

To enable incident polling, also set the Camunda credentials and uncomment the URLs in `wrangler.toml`:

```sh
npx wrangler secret put CAMUNDA_CLIENT_ID
npx wrangler secret put CAMUNDA_CLIENT_SECRET
# then in wrangler.toml [vars]:
#   CAMUNDA_BASE_URL  = "https://<region-id>.api.camunda.io/<cluster-id>/v2"
#   CAMUNDA_TOKEN_URL = "https://login.cloud.camunda.io/oauth/token"
#   CAMUNDA_AUDIENCE  = "zeebe.camunda.io"   # Camunda 8 SaaS only
```

Without `CAMUNDA_BASE_URL` / `CAMUNDA_TOKEN_URL` / `CAMUNDA_CLIENT_ID` / `CAMUNDA_CLIENT_SECRET` the cron exits immediately and the relay only serves `/webhook` pushes. The `.p8` key may be pasted with real newlines or as a single line with `\n` escapes; both are accepted.

Then paste the deployed URL and `RELAY_TOKEN` into the app's **Settings → Push relay** section.

## Agent integration

The approval flow lets an AI agent stop and ask a human before it acts:

```text
agent ──POST /approvals (APPROVAL_API_TOKEN)──▶ relay ──APNs (category APPROVAL)──▶ phone
  ▲                                                                                     │
  └──── GET /approvals/{id} (poll until status != "pending") ◀── POST /approvals/{id}/decision
                                                               (RELAY_TOKEN, from the phone)
```

1. **Request.** The agent sends `POST /approvals` with a title, its name, the resource it wants to
   touch, the scopes it needs, an optional justification, an optional `bindingCode`, and an optional
   `durationMinutes` (default 15, clamped to 1…1440). The relay stores the record as `pending` and
   pushes an `APPROVAL`-category alert to every registered device:
   `aps.alert.title = "Approval needed: <agentName>"`, `body = "<title> — <resource>"`,
   `userInfo` = `{ "approvalId": "<id>", "bindingCode": "<code>" }` (`bindingCode` omitted when absent).
2. **Phone action.** The notification's Approve / Deny actions (or the app's Approvals tab) call
   `POST /approvals/{id}/decision` with the device's `RELAY_TOKEN`. The record becomes `approved` or
   `denied` with `decidedAt`, `decidedBy` and (for denials) `denyReason`.
3. **Poll.** The agent polls `GET /approvals/{id}` with `APPROVAL_API_TOKEN` until `status` is no
   longer `pending`, then acts on `approved` or stops on `denied` / `expired`. Unanswered requests
   expire automatically after `durationMinutes` (swept on list, single get and the minute cron).

`bindingCode` is optional, but when you supply one it is carried in the notification's `userInfo`.
**Also show it in the agent's own UI or terminal as a short binding message** — e.g.
`Approve deploy of prod/cluster-a by release-bot? Code K7Q2-9XZ4` — so the human can match the phone
alert to the request the agent just started. It is a confirmation aid for the human, not an
authentication factor.

### curl example

```sh
RELAY_URL="https://camunda-companion-push.<your-subdomain>.workers.dev"

# 1. The agent requests approval.
curl -sS -X POST "$RELAY_URL/approvals" \
  -H "Authorization: Bearer $APPROVAL_API_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "title": "Deploy release 1.4.0",
    "agentName": "release-bot",
    "agentId": "release-bot-prod",
    "resource": "prod/cluster-a",
    "scopes": ["deploy:write", "pods:read"],
    "justification": "Hotfix for incident 123",
    "bindingCode": "K7Q2-9XZ4",
    "durationMinutes": 15
  }'
# 201 {"id":"<uuid>","status":"pending",...}

# 2. Show the binding code to the human, then poll until the phone decides.
ID="<id from step 1>"
while :; do
  RECORD=$(curl -sS "$RELAY_URL/approvals/$ID" -H "Authorization: Bearer $APPROVAL_API_TOKEN")
  STATUS=$(printf '%s' "$RECORD" | python3 -c 'import json,sys; print(json.load(sys.stdin)["status"])')
  echo "approval $ID: $STATUS"
  [ "$STATUS" != "pending" ] && { echo "$RECORD"; break; }
  sleep 3
done
# status becomes approved, denied or expired; on denial read denyReason from $RECORD
```

To list requests on the phone side (device token):

```sh
curl -sS "$RELAY_URL/approvals?status=pending&limit=50" \
  -H "Authorization: Bearer $RELAY_TOKEN"
```

And to decide one:

```sh
curl -sS -X POST "$RELAY_URL/approvals/$ID/decision" \
  -H "Authorization: Bearer $RELAY_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"decision":"deny","reason":"Production change freeze","by":"hamza-phone"}'
```

```sh
npx wrangler tail      # watch logs
npm run typecheck
npm test               # node --test, no npm dependencies needed (Node >= 22.18 / 26)
```

## Optional tuning

| Variable | Default | Purpose |
| --- | --- | --- |
| `CAMUNDA_TIMEOUT_MS` | `8000` | Per-request timeout for the Camunda token and `incidents/search` fetches. A timeout is logged and the poll returns without touching seen state, so the next tick retries. |
| `APNS_TIMEOUT_MS` | `8000` | Per-request timeout for every APNs push fetch. If a push times out, the push loop stops and incidents that were not fully delivered stay unseen for the next tick. |
| `PUSH_CAP` | `40` | Maximum number of individual APNs sends in one invocation (poll run, `/webhook` broadcast or approval fan-out). |

Workers has no default fetch timeout, so every outbound fetch passes `AbortSignal.timeout(...)` using the values above. The 8-second default keeps a hung upstream from burning the whole cron invocation.

`PUSH_CAP` protects the Workers free plan's 50-subrequest-per-invocation limit (a poll spends 2 on Camunda, leaving 40 for APNs with headroom). When a poll hits the cap it stops sending and does **not** mark the unsent incidents as seen, so the backlog clears across subsequent per-minute ticks (up to 40 pushes per tick). `/webhook` broadcasts share the same cap; they have no retry state, so devices past the cap are skipped — raise `PUSH_CAP` on a paid plan if you need larger broadcasts.

## Tests

`test/worker.test.ts` runs on plain `node --test` thanks to native TypeScript type-stripping, with no
test framework or npm package. It mocks the Workers runtime:

- `DEVICES` is an in-memory KV (get/put/delete/list with prefix and cursor paging),
- `globalThis.fetch` is stubbed and records every request to the Camunda token endpoint, `incidents/search` and APNs, returning canned responses,
- `crypto` is Node's WebCrypto, so the ES256 JWT is signed with a freshly generated P-256 keypair, exported as PKCS8 PEM, and the pushed signature is verified against the public key.

Covered: routing, auth matrix for every endpoint, device-token validation, `/webhook` fan-out, APNs JWT
header/claims/signature, `apns-topic`, payload shape, first-run vs. new-incident polling, the 200-entry
seen cap, APNs `410`/`400 BadDeviceToken` cleanup, KV cursor paging, cron error handling, fetch timeout
aborts (Camunda token, `incidents/search`, APNs push), the per-run `PUSH_CAP` backlog drain, approval
creation validation, duration clamping, the `APPROVAL` push payload (`approvalId`, `bindingCode`,
`category`), the agent/device token auth matrix, pending vs. `all` listing with sorting and limit
clamping, decision approve/deny fields, `409` conflicts (already decided and just-expired), expiry sweeps
on list, single get and cron (200-per-run cap), and KV paging across >1,000 approvals.

## CI

`.github/workflows/push-relay.yml` runs on pushes and pull requests that touch `push-relay/**` or the
workflow file. On `ubuntu-latest` with Node 26 (`actions/setup-node@v4`) it installs dependencies and runs
`npx tsc --noEmit` and `npm test` from `push-relay/`.

## Notes

- Device tokens live in Workers KV under `device:<hex token>`; APNs `410 Gone` (and `400 BadDeviceToken` /
  `DeviceTokenNotForTopic`) responses remove dead tokens automatically.
- Seen incident keys are stored in KV under `state:seen-incidents` (capped at 200, oldest dropped).
- The seen-state key is only written when the incident set actually changes, so an idle relay does no KV
  writes. This matters on the Workers free plan, which allows 1,000 KV writes/day: a poll that rewrote state
  every minute would burn 1,440/day on its own. Each minute with a genuinely new incident costs one write.
- If the push loop throws or a push times out (e.g. APNs is unreachable), incidents that were not fully
  attempted stay unseen and are retried on the next tick instead of being silently lost.
- A poll sends at most `PUSH_CAP` (default 40) individual APNs pushes per tick. Remaining fresh incidents
  stay out of `state:seen-incidents` and are delivered on later ticks; this keeps one invocation under the
  Workers free plan's 50-subrequest limit.
- A `403` from APNs (rejected provider token, e.g. after rotating the `.p8` key) invalidates the cached JWT
  so the next push re-signs instead of failing until the ~50 minute cache expires.
- Polling every minute is within the free-tier cron limits, but KV reads (1 per minute, 1,440/day vs. a
  100,000/day free allowance) are the main cost driver — swap to D1 or Durable Objects if you fan this out
  to a team.
- `list()` pages at 1,000 keys; the worker follows `cursor`/`list_complete`, so >1,000 devices work.
- Approval requests live in KV under `approval:<uuid>`, separate from `device:*`, so `/webhook` and device
  fan-out never see them. The cron sweep expires at most 200 overdue requests per tick and stops scanning as
  soon as that cap is hit; each list read scans all `approval:*` keys to sweep and sort, so keep the number
  of open requests modest or move approvals to D1 if that volume grows.
