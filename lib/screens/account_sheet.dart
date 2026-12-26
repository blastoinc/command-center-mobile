import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../services/blasto_accounts.dart';
import '../theme/blasto_theme.dart';

Future<String?> showAccountSheet(BuildContext context, BlastoAccounts data) {
  return showModalBottomSheet<String>(
    context: context,
    builder: (ctx) {
      final t = AppLocalizations.of(ctx)!;
      final active = data.active;
      return SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            if (active != null)
              ListTile(
                leading: CircleAvatar(child: Text(_initial(active))),
                title: Text(active.label),
                subtitle: active.email.isEmpty ? null : Text(active.email),
              ),
            for (final account in data.accounts)
              if (account.id != active?.id)
                ListTile(
                  leading: CircleAvatar(child: Text(_initial(account))),
                  title: Text(account.label),
                  subtitle: account.email.isEmpty ? null : Text(account.email),
                  onTap: () => Navigator.pop(ctx, 'switch:${account.id}'),
                ),
            ListTile(
              leading: const Icon(Icons.person_add_outlined),
              title: Text(t.coreAddAccount),
              onTap: () => Navigator.pop(ctx, 'add'),
            ),
            ListTile(
              leading: const Icon(Icons.qr_code_scanner),
              title: Text(t.coreScanQrDevice),
              onTap: () => Navigator.pop(ctx, 'scanQr'),
            ),
            ListTile(
              leading: Icon(Icons.logout, color: BlastoColors.of(ctx).dangerText),
              title: Text(t.coreSignOutAccount),
              onTap: () => Navigator.pop(ctx, 'signOut'),
            ),
          ],
        ),
      );
    },
  );
}

String _initial(BlastoAccount account) {
  final text = account.label.trim();
  return text.isEmpty ? '?' : text.substring(0, 1).toUpperCase();
}
