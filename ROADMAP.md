# Roadmap

## V1 — Consent Companion: agent delegation — shipped

The pivot from "Camunda tasklist companion" to "the approval device for AI agent delegation" is in `main`.

- [x] Approval request model (`ApprovalRequest`) and relay record shape (title, agent, resource, scopes, justification, binding code, duration, timestamps, status, decision, deny reason)
- [x] Relay approval API — `POST /approvals` (agent, `APPROVAL_API_TOKEN`), `GET /approvals?status=pending|all&limit=n`, `GET /approvals/{id}`, `POST /approvals/{id}/decision` with `409` on already decided/expired
- [x] APNs approval alerts: category `APPROVAL`, `approvalId` + `bindingCode` in `userInfo`
- [x] Approve / Deny notification actions handled in `AppDelegate` through `ApprovalClient` (no app launch required); `409` / failures leave the request pending
- [x] Approvals tab (tab 0) with pending list and history; Tasks 1, Incidents 2, Settings 3
- [x] Binding code shown in the agent UI and on the phone; short expiry; single-use decision
- [x] Demo mode: two pending agent approval requests plus history, Approve/Deny read-only against sample data
- [x] Camunda Forms rendered natively for task completion (`GET /v2/user-tasks/{key}/form`)
- [x] Display name **Consent Companion** (app and widget) — bundle ids, product names and the Xcode project keep the legacy `camundacompanion` name
- [x] Docs: README repositioning, `docs/DELEGATION.md` protocol + standards mapping, App Store metadata, privacy policy

## What's next

- [ ] **CIBA provider against Keycloak** — point the app at Camunda Identity's Keycloak (`urn:openid:params:grant-type:ciba`, backchannel authentication endpoint) via a Keycloak authentication-channel provider; the push/Approve/Deny flow stays the same
- [ ] **Token-exchange release step** — after approval, the agent exchanges its own token for a short-lived down-scoped token with an `act` claim (RFC 8693); approved scopes become `authorization_details` (RFC 9396)
- [ ] **Deep links** — `camundacompanion://approvals/{id}` from the notification and from agent UIs; tap-through to the exact request
- [ ] **Multi-cluster** — more than one cluster/relay, per-source approvals and settings
- [ ] **Escalation / quiet hours** — delegate approver, re-push after N minutes, quiet-hours policy for non-urgent requests, fatigue budget

## M1 — Identity — done
- [x] OIDC authorization code + PKCE (S256) login against any OIDC provider
- [x] Discovery-driven endpoints (`/.well-known/openid-configuration`) with issuer match check
- [x] State + nonce validation on the callback
- [x] Token refresh and revocation on sign-out

## M2 — Push — done
- [x] APNs relay worker (device registration, incident polling, webhook broadcast)
- [x] App-side notification permission, APNs registration and relay registration

## M3 — Glanceable — done
- [x] Pending-tasks widget (Home Screen / Lock Screen)
- [x] Live Activity for waiting approvals
- [x] Face ID / Touch ID / passcode gate

## M4 — Ship — code complete, account steps remaining
- [x] App icon (rendered in CI) and App Store screenshots (captured in CI)
- [x] Privacy policy and App Store metadata
- [x] TestFlight upload workflow
- [ ] App Store Connect app record + bundle ID capabilities (Push, App Groups) — needs the Apple account
- [ ] Add `APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` secrets, deploy `push-relay`, run the `Release to TestFlight` workflow
- [ ] Submit for review
