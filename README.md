# Camunda Companion

<p align="center">
  <img src="docs/logo.png" width="160" alt="Camunda Companion">
</p>

[![iOS build](https://github.com/hamza-m-masood/camunda-companion/actions/workflows/ios.yml/badge.svg)](https://github.com/hamza-m-masood/camunda-companion/actions/workflows/ios.yml)
[![iOS assets](https://github.com/hamza-m-masood/camunda-companion/actions/workflows/assets.yml/badge.svg)](https://github.com/hamza-m-masood/camunda-companion/actions/workflows/assets.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

An unofficial native iOS companion for **Camunda 8** — triage incidents and handle user tasks from your phone.

Camunda 8 ships Operate and Tasklist as web apps only. There is no official mobile app, and task notifications are still on the product backlog — so the moment an approval is waiting, you're tied to a laptop. This is a small, dependency-free SwiftUI client for the **Orchestration Cluster REST API (v2)** that closes that gap.

| Tasks | Incidents | Connect |
| --- | --- | --- |
| ![Tasks](docs/screenshots/02-tasks.png) | ![Incidents](docs/screenshots/03-incidents.png) | ![Connect](docs/screenshots/01-connect.png) |

## Features

- **OIDC sign-in** — authorization code + PKCE (S256) against any OIDC provider (Camunda Identity / Keycloak, or SaaS). Discovery-driven endpoints with an issuer match check, `state` + `nonce` validation, Keychain-backed tokens, refresh, and revocation on sign-out. Public client: no secret ever lives on the device.
- **Tasks** — list open user tasks (`POST /v2/user-tasks/search`), claim (`/assignment`) and complete (`/completion`).
- **Incidents** — list ACTIVE incidents (`POST /v2/incidents/search`) and resolve them (`/resolution`).
- **Push notifications** — optional Cloudflare Worker relay ([`push-relay/`](push-relay/README.md)) polls the cluster for new incidents and sends APNs alerts; the app registers its APNs token from Settings.
- **App lock** — Face ID / Touch ID / passcode gate on launch and after backgrounding.
- **Widget & Live Activity** — pending-task count widget and a Live Activity for waiting approvals, sharing state through an App Group.
- **Demo mode** — "Explore with demo data" on the connect screen, or launch with `-demoMode`.

## Requirements

- macOS with Xcode 16+
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) — the `.xcodeproj` is generated from `ios/project.yml`
- iPhone on iOS 17+ (simulator works too)
- A Camunda 8 cluster exposing the Orchestration Cluster REST API v2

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
│   ├── App/                  entry point + AppDelegate (notifications)
│   ├── Models/               v2 API models, OIDC models, JWT helpers, sample data
│   ├── Services/             APIClient, OIDCClient + PKCE, TokenStore, AppState, PushService, AppLock, LiveActivityController
│   └── Views/                Connect/Settings, Tasks, Incidents, Lock
├── CamundaCompanionWidget/   widget extension (WidgetKit + ActivityKit)
├── Shared/                   App Group snapshot + Live Activity attributes
└── project.yml
push-relay/                   Cloudflare Worker: APNs relay + incident poller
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

Endpoints used: `GET /v2/topology`, `POST /v2/user-tasks/search`, `POST /v2/user-tasks/{userTaskKey}/assignment`, `POST /v2/user-tasks/{userTaskKey}/completion`, `POST /v2/incidents/search`, `POST /v2/incidents/{incidentKey}/resolution`.

## Push relay (optional)

```sh
cd push-relay
npm install
npx wrangler kv namespace create DEVICES   # paste the id into wrangler.toml
npx wrangler secret put APNS_KEY_P8        # AuthKey_XXXXXXXXXX.p8 from the Apple Developer portal
npx wrangler secret put APNS_KEY_ID
npx wrangler secret put APNS_TEAM_ID
npx wrangler secret put RELAY_TOKEN
npx wrangler deploy
```

Then paste the Worker URL and `RELAY_TOKEN` into **Settings → Push notifications** in the app. Details in [`push-relay/README.md`](push-relay/README.md).

## Continuous integration

- `ios.yml` — regenerates the project and runs an unsigned simulator build for both targets; failure logs are published to `build-errors.txt`.
- `assets.yml` — regenerates the app icon and logo from `docs/brand/logo-master.png` with Pillow, boots a 6.9" simulator and commits App Store screenshots to `docs/screenshots/`.
- `release.yml` — manual: archives and uploads to App Store Connect / TestFlight (needs the secrets listed in [APP_STORE.md](APP_STORE.md)).

## App Store

Submission checklist, metadata and privacy answers live in [APP_STORE.md](APP_STORE.md); the privacy policy is in [PRIVACY.md](PRIVACY.md).

No third-party dependencies. No analytics. This is an unofficial community project and is not affiliated with or endorsed by Camunda.

## License

MIT — see [LICENSE](LICENSE).
