# Command Center Mobile

This repository contains the Flutter package `command_center_mobile` for iOS and Android, including the Apple CarPlay scene. The app shows the current workspace, surfaces urgent items and lets users review approvals, inspect standards and talk to the Chief of Staff. Command Center and Command Center Web share the same Worker API.

## Connect to the Worker

[ControlPlaneClient](lib/services/control_plane_client.dart) implements the [v1 contract](contracts/api-v1.json) for the Worker in [blastoinc/command-center](https://github.com/blastoinc/command-center). The contract lists all Worker routes. The mobile client uses a subset and keeps the existing `/api` paths.

Set the `COMMAND_CENTER_URL` Dart define to the Worker HTTPS origin. The native host must already have a workspace session. iOS reads the Keychain service `dev.blasto.command.center.session`. Android reads the `session` entry in private `workspace` preferences. Keep credentials out of source, fixtures and logs.

- Requests send the session as a Bearer token in `Authorization`, the calling surface in `X-Surface` (`mobile` or `carplay`) and the language in `Accept-Language` (`en` or `es`).
- The server binds the authenticated session to `mobile` or `carplay`. The required `X-Surface` header is not authoritative. Changing it cannot change the session surface or bypass CarPlay restrictions.
- The Worker sends refresh signals over `GET /api/sync/stream`. Each signal prompts a new scoped `GET /api/home`. The client reconnects after one second and also refreshes every 30 seconds.
- The Worker controls authorization, entitlements and action classification. Before a Chief of Staff turn, the client checks that the Worker reports `astra-6.3-ultra`. There is no fallback model.

## Help Assistant

Tap the question mark on the phone home screen to open Help Assistant. The app bundles the [English](docs/en.md) and [Spanish](docs/es.md) guides so they work offline. Update both guides together when the phone or CarPlay controls change.

## Apple CarPlay

The [iOS scene](ios/Runner/CommandCenter.swift) shares the phone's Dart client and connects the native templates to the [voice controller](lib/services/car_play_voice_controller.dart). Drivers can request a briefing, ask a question or hear urgent items. Reads need no confirmation. Operational writes require spoken confirmation. The Worker parks high-impact actions for review outside CarPlay.

Device releases need signing, release icons, session provisioning and Apple approval for the CarPlay entitlement. The phone shows local notifications during synchronization. Delivery while the app is terminated requires separate push integration.

## Review changes

Run the dependency-free validator from the repository root with Node 22.

```sh
node scripts/validate-repo.mjs
```

It checks the [BlastoSpec v5 service](spec/service.json), [localization rules](spec/i18n.json), API contract, app names, model pin and English/Spanish parity. Keep shared messages in [locales](locales) and Flutter ARBs in [lib/l10n](lib/l10n). Use formal Spanish (usted) and preserve placeholders in each pair.

[GitHub Actions](.github/workflows/ci.yml) runs the validator and handles dependency resolution, localization generation, static analysis and tests with Flutter 3.47.9 stable on pushes and pull requests. Native packaging, device tests and live Worker integration require a release environment.
