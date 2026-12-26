import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/blasto_theme.dart';

/// Signed-out card shared with the other Blasto mobile apps.
class LoginCard extends StatelessWidget {
  final TextEditingController url;
  final String? status;
  final bool busy;
  final bool showRetry;
  final VoidCallback? onSignIn;
  final VoidCallback? onRetry;
  final VoidCallback? onCancel;

  const LoginCard({
    required this.url,
    required this.busy,
    required this.showRetry,
    this.status,
    this.onSignIn,
    this.onRetry,
    this.onCancel,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final colors = BlastoColors.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Card(
          clipBehavior: Clip.antiAlias,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              height: 4,
              width: double.infinity,
              decoration: BoxDecoration(gradient: LinearGradient(colors: colors.brandGradient)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: Column(mainAxisSize: MainAxisSize.min, spacing: 12, children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: Image.asset(
                    'assets/repo-icons/command-center-512.png',
                    width: 72,
                    height: 72,
                    excludeFromSemantics: true,
                  ),
                ),
                Text('Blasto Command Center',
                    style: Theme.of(context).textTheme.titleLarge, textAlign: TextAlign.center),
                TextField(
                  controller: url,
                  enabled: !busy,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  textInputAction: TextInputAction.go,
                  onSubmitted: (_) => onSignIn?.call(),
                  decoration: InputDecoration(
                    labelText: t.coreBlastoUrl,
                    hintText: t.coreBlastoUrlHint,
                  ),
                ),
                if (status != null)
                  Semantics(
                    liveRegion: true,
                    child: Text(status!, textAlign: TextAlign.center, style: TextStyle(color: colors.dangerText)),
                  ),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: busy ? null : onSignIn,
                    child: busy
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2, color: colors.onAccent),
                          )
                        : Text(t.coreSignIn),
                  ),
                ),
                Text(t.coreHint, textAlign: TextAlign.center, style: TextStyle(color: colors.muted)),
                if (showRetry)
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton(onPressed: busy ? null : onRetry, child: Text(t.retry)),
                  ),
                if (onCancel != null) TextButton(onPressed: busy ? null : onCancel, child: Text(t.cancel)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
