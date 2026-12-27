# camunda-companion-push

Small Cloudflare Worker that delivers APNs push notifications for Camunda Companion.

- **`POST /register` / `POST /unregister`** — the app registers its APNs device token (auth: `Authorization: Bearer <RELAY_TOKEN>`).
- **`POST /webhook`** — broadcast an alert to every registered device, e.g. from a Camunda webhook connector or task listener (auth: `Authorization: Bearer <WEBHOOK_TOKEN>`).
- **Cron, every minute** — polls the Orchestration Cluster REST API (`POST /v2/incidents/search`, `state: ACTIVE`) with client-credentials auth and pushes an alert for every incident it has not seen before. The first run only records what is already open, so the phone is not spammed.
- **`GET /health`** — liveness check.

APNs auth uses an ES256 JWT signed with your `.p8` key via WebCrypto — no dependencies.

## Deploy

```sh
cd push-relay
npm install
npx wrangler kv namespace create DEVICES        # paste the id into wrangler.toml
npx wrangler secret put APNS_KEY_P8             # paste the contents of AuthKey_XXXXXXXXXX.p8
npx wrangler secret put APNS_KEY_ID
npx wrangler secret put APNS_TEAM_ID
npx wrangler secret put RELAY_TOKEN             # generate: openssl rand -hex 32
npx wrangler secret put WEBHOOK_TOKEN
npx wrangler secret put CAMUNDA_CLIENT_ID
npx wrangler secret put CAMUNDA_CLIENT_SECRET
npx wrangler deploy
```

Set `CAMUNDA_BASE_URL`, `CAMUNDA_TOKEN_URL` (and `CAMUNDA_AUDIENCE` for Camunda 8 SaaS) in `wrangler.toml` to enable incident polling. Without them the relay only serves `/webhook` pushes.

Then paste the deployed URL and `RELAY_TOKEN` into the app's **Settings → Push relay** section.

```sh
npx wrangler tail      # watch logs
npm run typecheck
```

## Notes

- Device tokens live in Workers KV under `device:<hex token>`; APNs `410 Gone` responses remove dead tokens automatically.
- Seen incident keys are stored in KV under `state:seen-incidents` (capped at 200).
- Polling every minute is well within Workers free-tier cron limits for a personal relay, but the KV read/write pattern (one read + one write per minute) is the main cost driver — swap to D1 or Durable Objects if you fan this out to a team.
