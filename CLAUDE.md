# Command Center Mobile

Follow [AGENTS.md](AGENTS.md) and [README.md](README.md) for the Flutter app on iOS, Android and Apple CarPlay. The Worker lives in blastoinc/command-center. Use the [v1 contract](contracts/api-v1.json) and preserve the BlastoSpec v5 rules in [spec/service.blastospec](spec/service.blastospec) and [spec/i18n.blastospec](spec/i18n.blastospec).

Use separate mobile and carplay sessions on the shared client. Fail closed on CarPlay without a carplay-bound session. The Worker ignores X-Surface and rejects unbound sessions with HTTP 403. Preserve server authorization, spoken confirmations, parked actions and the official product names in both languages. Run `node scripts/validate-repo.mjs` locally and leave Flutter checks to GitHub Actions.

For Core sign-in, follow the `sso` block in the service spec and contract. Keep the OIDC client in `lib/services/core_sso.dart` with PKCE S256, the system browser and `blasto-command-center://auth/callback`. Never use the Core token for CarPlay. Sign-out must end the Core session and clear every stored session. Keep provisioned sessions working without Core.

For Trust & Guardrails, maintain the optional Core feature map separately from the Worker route list. Follow the Core v1 and CarPlay restrictions in AGENTS.md. Phone Trust keeps approvals and emergency stop, and links other Trust tools to Blasto Core. Use only Core's redacted previews. Preserve localized errors and discard scoped state on access changes.

Follow the `compiled-only-distribution` invariant in [spec/service.blastospec](spec/service.blastospec) for every customer release.

Keep the locked 06 light and 03 dark themes and `theme_preference` support described in the service spec.
