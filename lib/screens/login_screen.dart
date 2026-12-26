import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/blasto_theme.dart';

/// Signed-out card shared with the other Blasto mobile apps.
class LoginCard extends StatefulWidget {
  final TextEditingController url;
  final TextEditingController email;
  final TextEditingController password;
  final String? status;
  final bool busy;
  final bool showRetry;
  final VoidCallback? onSignIn;
  final VoidCallback? onPasswordSignIn;
  final VoidCallback? onScanQr;
  final VoidCallback? onRetry;
  final VoidCallback? onCancel;

  const LoginCard({
    required this.url,
    required this.email,
    required this.password,
    required this.busy,
    required this.showRetry,
    this.status,
    this.onSignIn,
    this.onPasswordSignIn,
    this.onScanQr,
    this.onRetry,
    this.onCancel,
    super.key,
  });

  @override
  State<LoginCard> createState() => _LoginCardState();
}

class _LoginCardState extends State<LoginCard> {
  bool more = false;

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
                  controller: widget.url,
                  enabled: !widget.busy,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  textInputAction: TextInputAction.go,
                  onSubmitted: (_) => widget.onSignIn?.call(),
                  decoration: InputDecoration(
                    labelText: t.coreBlastoUrl,
                    hintText: t.coreBlastoUrlHint,
                  ),
                ),
                if (widget.status != null)
                  Semantics(
                    liveRegion: true,
                    child: Text(widget.status!, textAlign: TextAlign.center, style: TextStyle(color: colors.dangerText)),
                  ),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: widget.busy ? null : widget.onSignIn,
                    child: widget.busy
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2, color: colors.onAccent),
                          )
                        : Text(t.coreSignIn),
                  ),
                ),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    onPressed: widget.busy ? null : widget.onScanQr,
                    child: Text(t.coreScanQr),
                  ),
                ),
                Text(t.coreHint, textAlign: TextAlign.center, style: TextStyle(color: colors.muted)),
                TextButton(
                  onPressed: widget.busy ? null : () => setState(() => more = !more),
                  child: Text(t.coreMoreOptions),
                ),
                if (more)
                  AutofillGroup(
                    child: Column(mainAxisSize: MainAxisSize.min, spacing: 12, children: [
                      TextField(
                        controller: widget.email,
                        enabled: !widget.busy,
                        keyboardType: TextInputType.emailAddress,
                        textInputAction: TextInputAction.next,
                        autofillHints: const [AutofillHints.username, AutofillHints.email],
                        autocorrect: false,
                        decoration: InputDecoration(labelText: t.coreEmail),
                      ),
                      TextField(
                        controller: widget.password,
                        enabled: !widget.busy,
                        obscureText: true,
                        keyboardType: TextInputType.visiblePassword,
                        textInputAction: TextInputAction.done,
                        autofillHints: const [AutofillHints.password],
                        onSubmitted: (_) => widget.onPasswordSignIn?.call(),
                        decoration: InputDecoration(labelText: t.corePassword),
                      ),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: widget.busy ? null : widget.onPasswordSignIn,
                          child: Text(t.corePasswordSignIn),
                        ),
                      ),
                    ]),
                  ),
                if (widget.showRetry)
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton(onPressed: widget.busy ? null : widget.onRetry, child: Text(t.retry)),
                  ),
                if (widget.onCancel != null)
                  TextButton(onPressed: widget.busy ? null : widget.onCancel, child: Text(t.cancel)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
