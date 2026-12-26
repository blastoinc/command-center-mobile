# Command Center Mobile engineering

Work from the Flutter package root. Keep the iOS, Android and Apple CarPlay clients independent of other checkouts. Use [contracts/api-v1.json](contracts/api-v1.json) for the Worker API in blastoinc/command-center. Keep [spec/service.blastospec](spec/service.blastospec) and the Dart client aligned with that contract.

- Keep authorization and action classification in the Worker. Never take tenant, role, consent or model selection from a model response. Preserve the `astra-6.3-ultra` pin and keep deterministic operations independent of Astra.
- Test visibility changes across tenant, store, team, product, audit, conversation and handoff boundaries. Preserve spoken confirmation for operational writes and park high-impact actions on CarPlay.
- Keep credentials out of source, fixtures and logs. Read separate mobile and CarPlay sessions through the native channel. While connected, fail closed without a carplay-bound session. The Worker ignores X-Surface and rejects unbound sessions with HTTP 403.
- Follow [spec/i18n.blastospec](spec/i18n.blastospec). Maintain English and formal Spanish (usted) keys and placeholders in both `locales/` and `lib/l10n/`. Keep Command Center, Command Center Mobile and Command Center Web literal in all locales.
- Use the locked 06 light and 03 dark tokens. Persist `theme_preference` as `system`, `light` or `dark` and sync it with Core after sign-in. Keep 44px touch targets.

Use Node 22 for `node scripts/validate-repo.mjs`. Leave dependency installation, Flutter localization generation, analysis and tests to GitHub Actions. Keep generated files out of source control.

## Blasto Core sign-in

Treat Core sign-in as optional and offer it only when the Worker reports `sso_enabled`. Keep the `sso` blocks in [spec/service.blastospec](spec/service.blastospec) and [contracts/api-v1.json](contracts/api-v1.json) aligned. Accept only HTTPS Core endpoints on the issuer's origin, never follow redirects and check state, nonce and the ID token claims.

- Request the `mobile` surface. CarPlay keeps its own provisioned session and fails closed without one.
- Save a sign-in only after the Worker accepts its token. It then replaces both provisioned sessions. Never fall back to them.
- Send the access token only to the Worker. Send refresh and ID tokens only to Core. Core accepts each refresh token once, so share renewals.
- Keep the Trust & Guardrails session through token renewals. Discard it on sign-in, sign-out and surface changes.
- Test changes in `test/core_sso_test.dart`, including the provisioned session without Core.

## Trust & Guardrails

Keep the optional Core v1 consumer in [spec/service.blastospec](spec/service.blastospec) aligned with blastoinc/core's spec/trust-guardrails.blasto.blastospec. Check the nested version, base and individual flags. Use the provisioned HTTPS origin and bound session. Core owns fleet:manage, MFA, owner checks, identity, risk floors, redaction and enforcement. Never retry writes automatically. On CarPlay allow emergency pause and spoken approval of pending message.send only. Keep resume on mobile. Phone Trust shows approvals and emergency stop. Other Trust tools open in Blasto Core. Test capability loss, stale sessions, negative decisions and wire formats.

## Customer releases

Follow the `compiled-only-distribution` invariant in [spec/service.blastospec](spec/service.blastospec) for every customer release.
