# Consent Companion

<p align="center">
  <img src="docs/logo.png" width="160" alt="Consent Companion">
</p>

[![iOS build](https://github.com/hamza-m-masood/camunda-companion/actions/workflows/ios.yml/badge.svg)](https://github.com/hamza-m-masood/camunda-companion/actions/workflows/ios.yml)
[![iOS assets](https://github.com/hamza-m-masood/camunda-companion/actions/workflows/assets.yml/badge.svg)](https://github.com/hamza-m-masood/camunda-companion/actions/workflows/assets.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

**The approval device for AI agent delegation — and a Camunda 8 companion.**

An AI agent asks for permission; the request lands on your iPhone with a binding code; you tap **Approve** or **Deny**; the decision goes back to the agent. Camunda user tasks and incidents are still here as a second source, now with native Camunda Form rendering.

## How it works

1. **The agent asks.** It calls `POST /approvals` on your push relay with the scopes it wants, the resource it wants them on, and a justification.
2. **Your phone buzzes.** An APNs alert carries the request, the agent name and a short binding code (e.g. `K7-QX2`) — the same code the agent is showing in its own UI, so you know which request you are answering.
3. **You decide.** Long-press the notification for **Approve** / **Deny**, or open the Approvals tab for the full detail and history. The decision is `POST`ed back to the relay.
4. **The agent gets an answer — or doesn't.** The relay records the decision and the agent picks it up; a request that is already decided or expired returns `409` and can never be flipped. The relay (and, if you wire it up, your IdP) keeps the audit trail: who asked, for what, why, when, and who said yes.

This is the shape of the OIDC **CIBA** flow (backchannel request → authentication device), with **RFC 8693** token exchange as the natural release step and **RFC 9396** RAR for the scopes being granted. See [docs/DELEGATION.md](docs/DELEGATION.md) for the protocol, the relay API and how the pieces map to those standards.

| Approvals | Tasks | Incidents | Connect |
| --- | --- | --- | --- |
| ![Approvals](docs/screenshots/02-approvals.png) | ![Tasks](docs/screenshots/03-tasks.png) | ![Incidents](docs/screenshots/04-incidents.png) | ![Connect](docs/screenshots/01-connect.png) |

## Features

- **Agent approvals** — a dedicated Approvals tab (tab 0) listing pending requests from your agents, plus history of approved, denied and expired ones. Each request shows the agent, resource, scopes, justification, duration and binding code.
- **Notification actions** — alerts use the `APPROVAL` category; **Approve** and **Deny** are handled straight from the notification by `AppDelegate`, which posts the decision through `ApprovalClient` without opening the app.
- **Camunda tasks with forms** — list open user tasks (`POST /v2/user-tasks/search`), claim (`/assignment`) and complete (`/completion`). When a task has a Camunda Form (`GET /v2/user-tasks/{key}/form`), the form is rendered natively — text, number, checkbox, select, radio and date fields — and validated before completion.
- **Incidents** — list ACTIVE incidents (`POST /v2/incidents/search`) and resolve them (`/resolution`).
- **OIDC sign-in** — authorization code + PKCE (S256) against any OIDC provider (Camunda Identity / Keycloak, or SaaS). Discovery-driven endpoints with an issuer match check, `state` + `nonce` validation, Keychain-backed tokens, refresh, and revocation on sign-out. Public client: no secret ever lives on the device.
- **Push relay** — optional Cloudflare Worker relay ([`push-relay/`](push-relay/README.md)): APNs delivery, the approval inbox + decision API, and incident polling. The app registers its APNs token from Settings.
- **App lock** — Face ID / Touch ID / passcode gate on launch and after backgrounding.
- **Widget & Live Activity** — pending-task count widget and a Live Activity for waiting approvals, sharing state through an App Group.
- **Demo mode** — "Explore with demo data" on the connect screen, or launch with `-demoMode`. Two pending agent approval requests plus history are bundled; Approve/Deny work against the sample data only.

> **Naming.** The app started as **Camunda Companion** and the repo (`camunda-companion`), Xcode project/target names and bundle ids (`dev.hamzamasood.camundacompanion`, `.widget`) keep that legacy name. The display name is **Consent Companion**; Camunda 8 is named nominatively and this is an unofficial project, not affiliated with or endorsed by Camunda.

## Requirements

- macOS with Xcode 16+
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) — the `.xcodeproj` is generated from `ios/project.yml`
- iPhone on iOS 17+ (simulator works too)
- A Camunda 8 cluster exposing the Orchestration Cluster REST API v2 (optional — approvals only need the relay)
- The optional push relay deployed (required for agent approvals and push notifications)

## Quick start

```sh
brew install xcodegen
cd ios
xcodegen generate
open CamundaCompanion.xcodeproj
```

Select your team under **Signing & Capabilities** (the app uses Push Notifications and App Groups), choose your iPhone as the run destination, and press ⌘R.

## Configuration

| Setting | Example | Notes |
| --- | --- | --- |
| Base URL | `http://localhost:8080/v2` | Camunda 8 Run / Docker Compose |
| | `https://<region-id>.api.camunda.io/<cluster-id>/v2` | Camunda 8 SaaS |
| | `https://<your-cluster-host>/v2` | Self-managed Helm install |
| Auth | OIDC / Basic / Bearer / None | OIDC is a public client using the redirect URI `camundacompanion://callback` |

For OIDC, set the issuer URL (e.g. `https://<host>/realms/camunda-platform`) and the client ID of a **public** client with the redirect URI above and standard flow enabled.

`http://localhost:8080/v2` only works in the simulator — on a physical iPhone `localhost` is the phone itself. Use your Mac's LAN address or a deployed cluster.

## Architecture

```
ios/
├── CamundaCompanion/         app target (SwiftUI)
│   ├── App/                  entry point + AppDelegate (approval notification actions)
│   ├── Models/               v2 API models, ApprovalModels, CamundaForm schema, OIDC models, JWT helpers, sample data
│   ├── Services/             APIClient, ApprovalClient, OIDCClient + PKCE, TokenStore, AppState, PushService, AppLock, LiveActivityController
│   └── Views/                Approvals, ApprovalDetail, FormRenderer, Connect/Settings, Tasks, Incidents, Lock
├── CamundaCompanionWidget/   widget extension (WidgetKit + ActivityKit)
├── Shared/                   App Group snapshot + Live Activity attributes
└── project.yml
push-relay/                   Cloudflare Worker: APNs relay, approval inbox + decision API, incident poller
docs/DELEGATION.md            approval protocol, relay API, and the standards it maps to
docs/brand/logo-master.png    brand master (1024×1024, no text)
Scripts/make-brand-assets.py  Pillow generator for the icon and logo assets
.github/workflows/            ios.yml · assets.yml · release.yml
```

Brand assets are generated from `docs/brand/logo-master.png` by `Scripts/make-brand-assets.py`, which writes the opaque 1024×1024 `AppIcon` (PNG colour type 2), the 512×512 in-app `BrandLogo` imageset and `docs/logo.png` for this README. Run it from the repo root with Pillow available:

```sh
python3 -m venv /tmp/brand-venv
/tmp/brand-venv/bin/pip install pillow
/tmp/brand-venv/bin/python Scripts/make-brand-assets.py
```

Endpoints used: `GET /v2/topology`, `POST /v2/user-tasks/search`, `GET /v2/user-tasks/{userTaskKey}/form`, `POST /v2/user-tasks/{userTaskKey}/assignment`, `POST /v2/user-tasks/{userTaskKey}/completion`, `POST /v2/incidents/search`, `POST /v2/incidents/{incidentKey}/resolution`; on the relay, `POST /approvals`, `GET /approvals?status=pending|all&limit=n`, `GET /approvals/{id}`, `POST /approvals/{id}/decision`.

## Push relay (optional)

```sh
cd push-relay
npm install
npx wrangler kv namespace create DEVICES   # paste the id into wrangler.toml
npx wrangler secret put APNS_KEY_P8        # AuthKey_XXXXXXXXXX.p8 from the Apple Developer portal
npx wrangler secret put APNS_KEY_ID
npx wrangler secret put APNS_TEAM_ID
npx wrangler secret put RELAY_TOKEN
npx wrangler secret put APPROVAL_API_TOKEN # agent credential for POST /approvals
npx wrangler deploy
```

Then paste the Worker URL and `RELAY_TOKEN` into **Settings → Push notifications** in the app. The same URL and token drive the Approvals tab. Details in [`push-relay/README.md`](push-relay/README.md).

## Continuous integration

- `ios.yml` — regenerates the project and runs an unsigned simulator build for both targets; failure logs are published to `build-errors.txt`.
- `assets.yml` — regenerates the app icon and logo from `docs/brand/logo-master.png` with Pillow, boots a 6.9" simulator and commits App Store screenshots to `docs/screenshots/`.
- `release.yml` — manual: archives and uploads to App Store Connect / TestFlight (needs the secrets listed in [APP_STORE.md](APP_STORE.md)).

## App Store

Submission checklist, metadata and privacy answers live in [APP_STORE.md](APP_STORE.md); the privacy policy is in [PRIVACY.md](PRIVACY.md); the delegation protocol is in [docs/DELEGATION.md](docs/DELEGATION.md).

No third-party dependencies. No analytics. This is an unofficial community project and is not affiliated with or endorsed by Camunda.

## License

MIT — see [LICENSE](LICENSE).
