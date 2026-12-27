# Camunda Companion

[![iOS build](https://github.com/hamza-m-masood/camunda-companion/actions/workflows/ios.yml/badge.svg)](https://github.com/hamza-m-masood/camunda-companion/actions/workflows/ios.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

An unofficial native iOS companion for **Camunda 8** — triage incidents and handle user tasks from your phone.

Camunda 8 ships Operate and Tasklist as web apps only. There is no official mobile app, and task notifications are still on the product backlog — so the moment an approval is waiting, you're tied to a laptop. This is a small, dependency-free SwiftUI client for the **Orchestration Cluster REST API (v2)** that closes that gap.

## Status

Early scaffold (`0.1.0`): the app talks to a cluster, but there is no push, no OIDC login and no App Store release yet. See [ROADMAP.md](ROADMAP.md).

What works today:

- Connect to a Camunda 8 Orchestration Cluster — local, self-managed, or SaaS
- Auth: none (local dev), Basic auth, or a manual Bearer token
- Connection check via `GET /v2/topology`
- **Tasks** — list open user tasks, claim (when a username is set for Basic auth) and complete them
- **Incidents** — list active incidents and resolve them
- Settings stored in `UserDefaults`, credentials in the iOS Keychain (`AfterFirstUnlockThisDeviceOnly`)

## Requirements

- macOS with Xcode 16+
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) — the `.xcodeproj` is generated from `ios/project.yml`
- iPhone on iOS 17+ (simulator works too)
- A Camunda 8 cluster exposing the Orchestration Cluster REST API v2, reachable from the device

## Quick start

```sh
brew install xcodegen
cd ios
xcodegen generate
open CamundaCompanion.xcodeproj
```

Select your team under **Signing & Capabilities**, choose your iPhone as the run destination, and press ⌘R.

## Configuration

| Setting | Example | Notes |
| --- | --- | --- |
| Base URL | `http://localhost:8080/v2` | Camunda 8 Run / Docker Compose |
| | `https://<region-id>.api.camunda.io/<cluster-id>/v2` | Camunda 8 SaaS |
| | `https://<your-cluster-host>/v2` | Self-managed Helm install |
| Auth | None / Basic / Bearer | OIDC authorization code + PKCE is milestone M1 |

`http://localhost:8080/v2` only works in the simulator — on a physical iPhone `localhost` is the phone itself. Use your Mac's LAN address (and an ATS exception) or point at a deployed cluster.

## Architecture

```
ios/CamundaCompanion/
├── App/            SwiftUI entry point
├── Models/         Decodable models for the v2 API (topology, user tasks, incidents)
├── Services/
│   ├── APIClient     Thin async/await client for Orchestration Cluster REST v2
│   ├── AppState      Config, auth state and connection check
│   └── KeychainStore
└── Views/          Tasks, Incidents, Connection settings
```

Endpoints used:

- `GET  /v2/topology`
- `POST /v2/user-tasks/search`
- `POST /v2/user-tasks/{userTaskKey}/assignment` (`action: CLAIM`)
- `POST /v2/user-tasks/{userTaskKey}/completion`
- `POST /v2/incidents/search`
- `POST /v2/incidents/{incidentKey}/resolution`

No third-party dependencies. No analytics. This is an unofficial community project and is not affiliated with or endorsed by Camunda.

## License

MIT — see [LICENSE](LICENSE).
