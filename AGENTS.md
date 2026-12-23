# Command Center Mobile engineering

Work from the Flutter package root. Keep the iOS, Android and Apple CarPlay clients independent of other checkouts. Use [contracts/api-v1.json](contracts/api-v1.json) for the Worker API in blastoinc/command-center. Keep [spec/service.blastospec](spec/service.blastospec) and the Dart client aligned with that contract.

- Keep authorization and action classification in the Worker. Never take tenant, role, consent or model selection from a model response. Preserve the `astra-6.3-ultra` pin and keep deterministic operations independent of Astra.
- Test visibility changes across tenant, store, team, product, audit, conversation and handoff boundaries. Preserve spoken confirmation for operational writes and park high-impact actions on CarPlay.
- Keep credentials out of source, fixtures and logs. Read separate mobile and CarPlay sessions through the native channel. While connected, fail closed without a carplay-bound session. The Worker ignores X-Surface and rejects unbound sessions with HTTP 403.
- Follow [spec/i18n.blastospec](spec/i18n.blastospec). Maintain English and formal Spanish (usted) keys and placeholders in both `locales/` and `lib/l10n/`. Keep Command Center, Command Center Mobile and Command Center Web literal in all locales.

Use Node 22 for `node scripts/validate-repo.mjs`. Leave dependency installation, Flutter localization generation, analysis and tests to GitHub Actions. Keep generated files out of source control.

## Trust & Guardrails

Keep the optional Core v1 consumer in [spec/service.blastospec](spec/service.blastospec) aligned with blastoinc/core's spec/trust-guardrails.blasto.blastospec. Check the nested version, base and individual flags. Use the provisioned HTTPS origin and bound session. Core owns fleet:manage, MFA, owner checks, identity, risk floors, redaction and enforcement. Never log lease tokens or retry writes automatically. On CarPlay allow emergency pause and spoken approval of pending message.send only. Keep resume, undo and management on mobile. Test capability loss, stale sessions, negative decisions and wire formats.

## Customer releases

Follow the `compiled-only-distribution` invariant in [spec/service.blastospec](spec/service.blastospec) for every customer release.
