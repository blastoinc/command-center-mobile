# Command Center Mobile

Follow [AGENTS.md](AGENTS.md) and [README.md](README.md) for the Flutter app on iOS, Android and Apple CarPlay. The Worker lives in blastoinc/command-center. Use the [v1 contract](contracts/api-v1.json) and preserve the BlastoSpec v5 rules in `spec/`.

Use separate mobile and carplay sessions on the shared client. Fail closed on CarPlay without a carplay-bound session. The Worker ignores X-Surface and rejects unbound sessions with HTTP 403. Preserve server authorization, spoken confirmations, parked actions and the official product names in both languages. Run `node scripts/validate-repo.mjs` locally and leave Flutter checks to GitHub Actions.
