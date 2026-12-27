# camunda-companion-push

Small Cloudflare Worker that delivers APNs push notifications for Camunda Companion.

- **`POST /register` / `POST /unregister`** — the app registers / removes its APNs device token (auth: `Authorization: Bearer <RELAY_TOKEN>`).
- **`POST /webhook`** — broadcast an alert to every registered device, e.g. from a Camunda webhook connector or task listener (auth: `Authorization: Bearer <WEBHOOK_TOKEN>`).
- **Cron, every minute** — polls the Orchestration Cluster REST API (`POST /v2/incidents/search`, `state: ACTIVE`) with client-credentials auth and pushes an alert for every incident it has not seen before. The first run only records what is already open, so the phone is not spammed.
- **`GET /health`** — liveness check.

APNs auth uses an ES256 JWT signed with your `.p8` key via WebCrypto — no dependencies.

## API

| Route | Auth | Body | Responses |
| --- | --- | --- | --- |
| `GET /health` | none | – | `200 {"ok":true}` |
| `POST /register` | `Bearer RELAY_TOKEN` | `{"deviceToken":"<64 lowercase hex>"}` | `200 {"ok":true}`, `400` bad token, `401` |
| `POST /unregister` | `Bearer RELAY_TOKEN` | `{"deviceToken":"<64 lowercase hex>"}` | `200 {"ok":true}`, `400`, `401` |
| `POST /webhook` | `Bearer WEBHOOK_TOKEN` | `{"title":"…","body":"…"}` (`title` optional) | `200 {"ok":true}`, `400` missing `body`, `401` |

Any other route or method returns `404`. A missing or unset `RELAY_TOKEN` / `WEBHOOK_TOKEN` fails closed (`401`).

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
npx wrangler deploy
```

Required secrets: `APNS_KEY_P8`, `APNS_KEY_ID`, `APNS_TEAM_ID`, `RELAY_TOKEN`. Everything else is optional:
`WEBHOOK_TOKEN` (without it `/webhook` always returns 401) and the Camunda pair below.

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

```sh
npx wrangler tail      # watch logs
npm run typecheck
npm test               # node --test, no npm dependencies needed (Node >= 22.18 / 26)
```

## Tests

`test/worker.test.ts` runs on plain `node --test` thanks to native TypeScript type-stripping, with no
test framework or npm package. It mocks the Workers runtime:

- `DEVICES` is an in-memory KV (get/put/delete/list with prefix and cursor paging),
- `globalThis.fetch` is stubbed and records every request to the Camunda token endpoint, `incidents/search` and APNs, returning canned responses,
- `crypto` is Node's WebCrypto, so the ES256 JWT is signed with a freshly generated P-256 keypair, exported as PKCS8 PEM, and the pushed signature is verified against the public key.

Covered: routing, auth matrix for every endpoint, device-token validation, `/webhook` fan-out, APNs JWT
header/claims/signature, `apns-topic`, payload shape, first-run vs. new-incident polling, the 200-entry
seen cap, APNs `410`/`400 BadDeviceToken` cleanup, KV cursor paging, and cron error handling.

## Notes

- Device tokens live in Workers KV under `device:<hex token>`; APNs `410 Gone` (and `400 BadDeviceToken` /
  `DeviceTokenNotForTopic`) responses remove dead tokens automatically.
- Seen incident keys are stored in KV under `state:seen-incidents` (capped at 200, oldest dropped).
- The seen-state key is only written when the incident set actually changes, so an idle relay does no KV
  writes. This matters on the Workers free plan, which allows 1,000 KV writes/day: a poll that rewrote state
  every minute would burn 1,440/day on its own. Each minute with a genuinely new incident costs one write.
- If the push loop throws (e.g. APNs is unreachable), incidents that were not fully attempted stay unseen
  and are retried on the next tick instead of being silently lost.
- A `403` from APNs (rejected provider token, e.g. after rotating the `.p8` key) invalidates the cached JWT
  so the next push re-signs instead of failing until the ~50 minute cache expires.
- Polling every minute is within the free-tier cron limits, but KV reads (1 per minute, 1,440/day vs. a
  100,000/day free allowance) are the main cost driver — swap to D1 or Durable Objects if you fan this out
  to a team.
- `list()` pages at 1,000 keys; the worker follows `cursor`/`list_complete`, so >1,000 devices work.
