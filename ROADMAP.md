# Roadmap

All milestones are implemented in the repo; what remains is account-bound work (see the bottom section).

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
