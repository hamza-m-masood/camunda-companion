# Agent delegation — protocol and architecture

Consent Companion is the human end of an agent permission request. An AI agent (or any
automated principal) asks its push relay for scoped permission; the relay turns that into an
APNs alert on your iPhone with a binding code and **Approve** / **Deny** actions; the decision
is recorded by the relay and returned to the agent.

This document is the reference for that protocol: the request object, the relay endpoints,
the notification flow, the security rules, and how the shape maps to the OIDC standards for
on-behalf-of authorization.

## The approval request

A record is stored by the relay in Workers KV and returned by every approval endpoint. The
iOS model is `ApprovalRequest` in `ios/CamundaCompanion/Models/ApprovalModels.swift`.

| Field | Type | Notes |
| --- | --- | --- |
| `id` | string | Relay-assigned, stable; used in every follow-up call. |
| `title` | string | One line, shown first on the phone and in the agent UI. |
| `agentName` | string | Human-readable, e.g. `release-agent`. |
| `agentId` | string? | Stable identifier, e.g. `agent:release@ci`. |
| `resource` | string | What the permission is for, e.g. `kubernetes/prod/payments-api`. |
| `scopes` | string[] | The exact permissions requested, e.g. `["deploy:write"]`. |
| `justification` | string? | Agent's reason. Never put secrets or credentials here. |
| `bindingCode` | string? | Short code (e.g. `K7-QX2`) shown in the agent UI *and* the phone. |
| `durationMinutes` | int? | How long the permission is wanted for; becomes part of the decision. |
| `requestedAt` | string | ISO-8601 timestamp. |
| `expiresAt` | string | ISO-8601; after this the request is dead even if undecided. |
| `status` | string | `pending` · `approved` · `denied` · `expired`. |
| `decidedAt` | string? | ISO-8601, set once. |
| `decidedBy` | string? | Optional label of the deciding principal/device. |
| `denyReason` | string? | Optional free-text reason on a deny. |

## Relay endpoints

The relay is the Cloudflare Worker in [`push-relay/`](../push-relay). Approvals reuse the URL
and `RELAY_TOKEN` already configured for push notifications in Settings.

| Method & path | Auth | Body | Result |
| --- | --- | --- | --- |
| `POST /approvals` | `Bearer APPROVAL_API_TOKEN` (agent) | request fields (title, agentName, agentId, resource, scopes, justification, durationMinutes) | `201` full record including `id` and `bindingCode`; an APNs alert is pushed to every registered device |
| `GET /approvals?status=pending\|all&limit=n` | `RELAY_TOKEN` or `APPROVAL_API_TOKEN` | – | `{ "items": [ …records ] }` |
| `GET /approvals/{id}` | `RELAY_TOKEN` or `APPROVAL_API_TOKEN` | – | the record, or `404` |
| `POST /approvals/{id}/decision` | `RELAY_TOKEN` | `{ "decision": "approve" \| "deny", "reason"?: "…", "by"?: "…" }` | the updated record, or `409` if the request was already decided or has expired |
| `POST /register` / `POST /unregister` | `Bearer RELAY_TOKEN` | `{ "deviceToken": "…" }` | unchanged push registration |
| `GET /health` | none | – | liveness |

Missing or unset secrets fail closed (`401`), and an unknown id is `404`. There is no
"re-decide" endpoint: a `409` is final.

## Notification action flow

`AppDelegate` registers a `UNNotificationCategory` with identifier `APPROVAL` and two actions,
`APPROVE` and `DENY` (the constants live in `ApprovalNotification` in `ApprovalModels.swift`).
The relay's APNs payload sets `aps.category = "APPROVAL"` and puts `approvalId` — and, for
display, `bindingCode` — in `userInfo`.

1. The full alert shows title, agent name, resource and binding code; the user compares the
   code with the one the agent is displaying.
2. **Approve** or **Deny** fires `userNotificationCenter(_:didReceive:)` with the action
   identifier. If `userInfo["approvalId"]` is present, the handler builds `ApprovalClient` from
   the stored cluster config (`ApprovalClient.fromStoredConfig()`, which reads the relay URL
   from `UserDefaults` and `RELAY_TOKEN` from the Keychain) and posts the decision.
3. The relay answers `200` with the record, or `409` if it was already decided/expired. The
   app broadcasts `.approvalsChanged` so an open Approvals tab reloads.
4. Tapping the alert without an action opens the Approvals tab (`.openApprovalsTab`); an
   incident alert still opens Incidents.

Deciding in the app goes through the same `POST /approvals/{id}/decision` path, with the same
`409` handling; the detail view surfaces the error instead of swallowing it.

## Security guidance

- **Binding code.** A short, single-display code ties the phone prompt to the agent's own UI.
  Treat it like an OTP in reverse: the human compares, the agent cannot self-approve. Don't
  put the code in logs.
- **Short expiry.** `expiresAt` should be minutes, not hours. An expired request is dead;
  the relay flips it to `expired` and decisions on it return `409`.
- **Single-use decisions.** Status is terminal. `409` on already decided or expired requests
  is what prevents a replay or a double-tap from becoming a second grant.
- **Fail closed.** No token, wrong token, unknown route → `401`/`404`, never a silent allow.
  The iOS client refuses to operate without both a relay URL and a Keychain token.
- **Least privilege in the request.** Ask for the narrowest `scopes`, the shortest
  `durationMinutes`, and one resource. The phone shows exactly what is being granted — if the
  request is vague, deny and ask again.
- **No secrets in `justification`.** It is stored in KV, returned by `GET /approvals`, and
  displayed in the notification. Prompts, tokens, customer data do not belong there.
- **Transport and storage.** Use HTTPS for the relay; the token lives in the iOS Keychain.
  `decidedBy` is an optional label, not an authenticated identity — the relay's own token is
  the access control.
- **Best effort on the action.** A notification action is a single POST with no retry; if it
  fails the request stays `pending` and can still be decided in the app. Never treat "I tapped
  Approve" as proof — read the record.

## Mapping to on-behalf-of standards

The flow is deliberately shaped like the OIDC delegated-authorization standards, so it can
graduate to a real IdP without changing the app.

| Standard | What it corresponds to here |
| --- | --- |
| **CIBA** — OpenID Connect Client-Initiated Backchannel Authentication | `POST /approvals` is the backchannel authentication request; the iPhone is the authentication device; **Approve**/**Deny** is the user's confirmation on that device. CIBA's `binding_message` is this app's `bindingCode`. |
| **RFC 8693** — OAuth 2.0 Token Exchange | After approval, the agent exchanges its own token for a short-lived, down-scoped token with an `act` claim naming the user (and the agent as actor). The exchange is the *release* step: consent first, token second. |
| **RFC 9396** — Rich Authorization Requests | `scopes[]` is the simple form of `authorization_details`; the approved set is what the exchange may grant. |
| **RFC 9449** — DPoP (optional) | Sender-constrained tokens so the approved permission is bound to the agent's key and cannot be replayed by a bearer. |

In this repo the relay plays the authorization server's role for the consent step only: it
mints no OAuth tokens and makes no RFC 8693 exchange. That is intentional — the device is
useful before an IdP integration exists, and the record it keeps is the audit trail that a
later token exchange can cite.

## How an agent uses it

```sh
RELAY="https://camunda-companion-push.<account>.workers.dev"

# 1. Ask. 201 returns the record with id + bindingCode.
curl -sS -X POST "$RELAY/approvals" \
  -H "Authorization: Bearer $APPROVAL_API_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "title": "Deploy payments-api v2.4.1 to production",
    "agentName": "release-agent",
    "agentId": "agent:release@ci",
    "resource": "kubernetes/prod/payments-api",
    "scopes": ["deploy:write"],
    "justification": "Release 2.4.1 passed staging smoke tests and is inside the change window.",
    "durationMinutes": 30
  }'

# 2. The agent shows the bindingCode to the human, then waits for the decision.
curl -sS "$RELAY/approvals/$ID" -H "Authorization: Bearer $APPROVAL_API_TOKEN"
# -> { "id": "…", "status": "pending", "bindingCode": "K7-QX2", "expiresAt": "…" }

# 3. Poll until status is approved | denied | expired, then act on it (or fail closed).
```

The agent must refuse to proceed on `pending` or `expired`, and must honour `denied` with its
`denyReason`. If it needs the permission again it submits a new request — it never reuses the
old id.

## Path to Keycloak CIBA

Camunda Identity ships Keycloak, whose OIDC discovery advertises
`urn:openid:params:grant-type:ciba` and a `backchannel_authentication_endpoint`. The relay can
be swapped for a Keycloak CIBA flow: the agent calls Keycloak's backchannel authentication
endpoint, a Keycloak **authentication channel provider** pushes to this app, and the app's
Approve/Deny answers that channel. The app-side flow — push with a binding code, Approve/Deny,
the Approvals tab — stays the same; only the HTTP destination changes, plus a token exchange
(`urn:ietf:params:oauth:grant-type:token-exchange`) to mint the actor token. That path is not
implemented here and is listed in [ROADMAP.md](../ROADMAP.md).

## Limitations

- **APNs is best effort.** A push can be delayed or dropped; the request may expire unseen.
  The Approvals tab is the source of truth, and the agent should not assume delivery.
- **No escalation.** One human, one decision. There is no delegate, backup approver, or
  second signature — keep the relay's token holders small.
- **Approval fatigue.** A stream of prompts trains rubber-stamping. Keep `scopes` narrow and
  `durationMinutes` short; batch work rather than asking per call.
- **No token issuance.** The relay records consent; it does not mint or exchange tokens. Until
  the CIBA/token-exchange step exists, the agent must enforce the decision itself.
- **Single shared credential.** `RELAY_TOKEN` authorizes decisions and device registration;
  anyone holding it can approve. It is a personal relay, not a multi-tenant approver.
- **Demo mode is read-only.** Sample approvals can be approved/denied in memory; nothing is
  sent anywhere.
