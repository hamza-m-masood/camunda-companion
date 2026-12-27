# App Store submission notes

The code, icon, screenshots, privacy policy and TestFlight upload workflow are in this repo. Everything below needs your Apple Developer account — that is the only part that cannot be automated here.

## Before you create the app record

1. **Naming / trademark.** App Store guideline 5.2.1 discourages other companies' trademarks in app names without permission. Options:
   - Ship as **"Process Companion"** (subtitle "for Camunda 8") — safest; the display name lives in `ios/project.yml` (`INFOPLIST_KEY_CFBundleDisplayName`) and the App Store Connect name is separate from code.
   - Or keep "Camunda Companion" if your employer approves — as a Camunda employee you are well placed to ask.
   The description may freely reference Camunda 8 (nominative use). Push **Privacy → Data Not Collected** (matches `PRIVACY.md`).
2. **Apple Developer portal → Identifiers**
   - `dev.hamzamasood.camundacompanion` — enable **Push Notifications** and **App Groups** (`group.dev.hamzamasood.camundacompanion`).
   - `dev.hamzamasood.camundacompanion.widget` — App Group shared with the app.
3. **APNs key** — Keys → create a key with Apple Push Notifications service; download the `.p8` once (for `push-relay`).
4. **App Store Connect API key** — Users and Access → Integrations → App Store Connect API → App Manager key; note Key ID, Issuer ID, download `.p8`.

## App Store Connect listing

| Field | Value |
| --- | --- |
| Name | Process Companion *(or Camunda Companion — see naming note)* |
| Subtitle | Tasks & incidents for Camunda 8 |
| Bundle ID | dev.hamzamasood.camundacompanion |
| Primary category | Developer Tools |
| Age rating | 4+ |
| Price | Free |
| Screenshots | `docs/screenshots/01-connect.png`, `02-tasks.png`, `03-incidents.png` (6.9" — 1320×2868, captured by CI) |
| Support URL | https://github.com/hamza-m-masood/camunda-companion |
| Privacy policy URL | host `PRIVACY.md` (e.g. GitHub Pages or a gist) |

**Description (suggested)**

> Camunda Companion is an unofficial mobile client for Camunda 8. Sign in with your organization's OpenID Connect provider, then watch and act on your orchestration cluster from your iPhone: see open user tasks and complete or claim them; see active incidents and resolve them; receive push alerts when new incidents open; lock the app behind Face ID; and keep an eye on pending approvals from a widget or Live Activity. Connect to Camunda 8 Run, a self-managed cluster, or Camunda 8 SaaS. Not affiliated with or endorsed by Camunda.

**Keywords**: `camunda,zeebe,bpmn,workflow,tasks,incidents,oidc,on-call,operations`

**Review notes**

> The app connects only to a cluster the user configures. To review without a cluster, tap “Explore with demo data” on the first screen — it loads bundled sample tasks and incidents. No account is required and no data is collected.

**App Privacy answers**: Data Not Collected. `ITSAppUsesNonExemptEncryption` is already `NO` (standard TLS only).

## Upload to TestFlight

1. Add repository secrets: `APPLE_TEAM_ID` (e.g. `PF2MTRMV45`), `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` (full `.p8` text, with newlines).
2. Actions → **Release to TestFlight** → Run workflow. It archives both targets with automatic signing (`-allowProvisioningUpdates` + the API key), exports with `destination: upload` and sends the build to App Store Connect.
3. In App Store Connect → TestFlight, add yourself to a group, install via TestFlight, verify sign-in, tasks, incidents, push and the widget on a device.
4. Attach the build to the version, paste the metadata above, upload the screenshots from `docs/screenshots/`, and Submit for review.

## Device verification before submitting

- [ ] OIDC sign-in against your cluster's Identity (Keycloak): discovery, login, token refresh after expiry, sign-out revokes the refresh token
- [ ] Tasks: list, claim, complete
- [ ] Incidents: list, resolve
- [ ] Push: enable notifications, register with the deployed relay, resolve/trigger an incident and see the alert
- [ ] Widget: add the Pending tasks widget to the Home Screen
- [ ] Live Activity: appears with a pending task and dismisses at zero
- [ ] Face ID lock on launch and after backgrounding
