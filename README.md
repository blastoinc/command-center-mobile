# Command Center Mobile

This repository contains the Flutter package `command_center_mobile` for iOS and Android, including the Apple CarPlay scene. The app shows the current workspace, surfaces urgent items and lets users review approvals, inspect standards and talk to the Chief of Staff. Command Center and Command Center Web share the same Worker API.

## Connect to the Worker

[ControlPlaneClient](lib/services/control_plane_client.dart) implements the [v1 contract](contracts/api-v1.json) for the Worker in [blastoinc/command-center](https://github.com/blastoinc/command-center). The contract lists all Worker routes. The mobile client uses a subset and keeps the existing `/api` paths.

On the signed-out screen, enter the Blasto URL for this install, such as `blasto.yourdomain.com`. The app adds `https://` when needed, remembers the URL, and finds Command Center and Blasto Core from it. Set the optional `COMMAND_CENTER_URL` Dart define only when a build should pre-fill that field. The host session provisioning flow obtains two distinct sessions for the same workspace. The server binds each session to exactly one surface, `mobile` or `carplay` for these clients. It rejects unbound sessions with HTTP 403. Replace legacy unbound sessions through provisioning.

| Worker binding | Native channel | iOS Keychain service | Android private `workspace` preference |
| --- | --- | --- | --- |
| `mobile` | `session` | `dev.blasto.command.center.session` | `session` |
| `carplay` | `carplaySession` | `dev.blasto.command.center.session.carplay` | `session_carplay` |

Keep the mobile value as the raw token. For CarPlay, store a UTF-8 JSON string with `surface` set to the binding confirmed by provisioning and `token` set to the issued bearer value without the Bearer prefix. Store both fields together only after the host verifies issuance for `carplay`. An opaque token cannot prove its own binding. Never relabel a phone or legacy token. Clear both entries on sign-out or workspace change. Missing entries return null. Keep credentials out of source, fixtures and logs.

- Requests send the session as a Bearer token in `Authorization`, the calling surface in `X-Surface` (`mobile` or `carplay`) and the language in `Accept-Language` (`en` or `es`).
- The Worker ignores `X-Surface`. It is not authoritative for authorization or action classification.
- The Worker sends refresh signals over `GET /api/sync/stream`. Each signal prompts a new scoped `GET /api/home`. The client reconnects after one second and also refreshes every 30 seconds.
- The Worker controls authorization, entitlements and action classification. Before a Chief of Staff turn, the client checks that the Worker reports `astra-6.3-ultra`. There is no fallback model.

## Blasto Core sign-in

The signed-out screen shows **Sign in with Blasto Core**. After the Blasto URL is saved, the app uses a saved workspace session when one is already on the phone. Otherwise, when the Worker reports `sso_enabled`, the [OIDC client](lib/services/core_sso.dart) finds Core from the Worker's `/api/auth/sso/login` redirect, opens `ASWebAuthenticationSession` or Chrome Custom Tabs at that self-hosted URL and returns to `blasto-command-center://auth/callback`. It uses an authorization code with PKCE S256. Scan QR code redeems `blasto://qr-login?v=1` at the customer's Core. More options signs in with email and password and asks the platform password manager to save them. One login works across Blasto apps. Retry appears only after a connection or sign-in error.

Core needs a public client named `command-center-mobile` for the `command_center` app, with that redirect URI. The Worker must accept the client ID in `SSO_CLIENT_ID`. The app requests the `mobile` surface, which Core signs into the token.

The app checks the new token with the Worker, then stores the tokens and removes both provisioned sessions, because they can belong to another workspace. Tokens are kept in the iOS Keychain service `dev.blasto.command.center.session.core` or the Android private `workspace` preference `session_core`, and are renewed before they expire. CarPlay never uses the Core token. Provision its session again after a Core sign-in.

A successful sign-in is saved in the shared `blasto_accounts_v1` store so Bots, Vibe, Pulse and Command Center can use the same account. On the next launch the active account opens without asking for the Blasto URL again. The account menu switches saved accounts, adds another account, scans a QR code to approve another device, or signs out of the current account. Signing out of the last account clears every session on the phone and ends the Core session. If Core does not confirm, the Core sign-out page opens in the browser. A sign-out in another Blasto app takes effect here when the Worker or Core refuses the session. Provisioned sessions work as before without Core.

## Theme

The phone uses the locked Blasto Inc product themes from [blastoinc/branding](https://github.com/blastoinc/branding): 06 Iridescent Horizon in light mode and 03 Dusk Atelier in dark mode. `theme_preference` is `system` (default), `light` or `dark`. The value is stored on the device. After a Core sign-in, `GET` and `PUT /api/profile/theme` sync the same setting with the Core profile. If Core does not confirm, the phone keeps the local value. CarPlay never uses the Core token.

## Trust & Guardrails

The optional [Core v1 client](lib/services/trust_client.dart) uses the same HTTPS origin and provisioned surface sessions. Deployments must route /api/trust to Core and expose capabilities.trust_guardrails through /api/capabilities. The [service spec](spec/service.blastospec) lists the supported flags separately from the Worker contract. Older deployments keep the existing home screen. The nested version must be v1 and the base must be /api/trust.

Core enforces fleet:manage, owner restrictions, MFA, workspace isolation and action risk. X-Blasto-Surface reflects the active binding. The client never selects a principal. The CarPlay menu offers immediate pause for the current user and visible bot, store and organization IDs. Only a pending message.send can be approved by voice. Resume stays on the phone.

The phone Trust screen shows pending approvals and emergency stop, and polls those lists every 30 seconds. Limits, history, temporary permissions, previews and automatic pauses open in Blasto Core. Standards on the phone show rules as plain sentences.

## Help Assistant

Tap the question mark on the phone home screen to open Help Assistant. The app bundles the [English](docs/en.md) and [Spanish](docs/es.md) guides so they work offline. Help Assistant, Chief of Staff replies, conversation history, standard descriptions and bot objectives render Markdown, including headings, lists, emphasis, code, links and tables. Update both guides together when the phone or CarPlay controls change.

## Apple CarPlay

The [iOS scene](ios/Runner/CommandCenter.swift) reports connection changes to the [session manager](lib/services/session_manager.dart). While connected, all requests including sync, confirmation and undo use the dedicated CarPlay session. The client fails closed if the record is missing, unbound, malformed or duplicates the phone token. It clears the urgent queue and refuses voice actions without retrying as mobile. Disconnecting restores the phone session and refreshes the workspace.

The native templates connect to the [voice controller](lib/services/car_play_voice_controller.dart). Drivers can request a briefing, ask a question or hear urgent items. Reads need no confirmation. Operational writes require spoken confirmation. The Worker parks high-impact actions for review outside CarPlay.

Device releases need signing, release icons, session provisioning and Apple approval for the CarPlay entitlement. The phone shows local notifications during synchronization. Delivery while the app is terminated requires separate push integration.

## Review changes

Run the dependency-free validator from the repository root with Node 22.

```sh
node scripts/validate-repo.mjs
```

It checks the [BlastoSpec v5 service](spec/service.blastospec), [localization rules](spec/i18n.blastospec), API contract, app names, model pin and English/Spanish parity. Keep shared messages in [locales](locales) and Flutter ARBs in [lib/l10n](lib/l10n). Use formal Spanish (usted) and preserve placeholders in each pair.

[GitHub Actions](.github/workflows/ci.yml) runs the validator and handles dependency resolution, localization generation, static analysis and tests with Flutter 3.47.9 stable on pushes and pull requests. Native packaging, device tests and live Worker integration require a release environment.
