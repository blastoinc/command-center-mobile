import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../services/control_plane_client.dart';
import '../services/theme_preference.dart';
import '../theme/blasto_theme.dart';

Future<void> showThemeSheet(BuildContext context, ThemeController theme,
    {ControlPlaneClient? client, void Function(String)? onSaved}) async {
  final t = AppLocalizations.of(context)!;
  final colors = BlastoColors.of(context);
  await showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    backgroundColor: colors.raised,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(BlastoRadii.sheet)),
    ),
    builder: (ctx) => ListenableBuilder(
      listenable: theme,
      builder: (ctx, _) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(child: Container(width: 32, height: 4,
                decoration: BoxDecoration(color: colors.muted, borderRadius: BorderRadius.circular(2)))),
            const SizedBox(height: 12),
            const BrandRule(),
            const SizedBox(height: 16),
            Semantics(header: true, child: Text(t.appearance, style: Theme.of(ctx).textTheme.titleMedium)),
            const SizedBox(height: 4),
            Text(t.themeHelp, style: TextStyle(color: colors.muted)),
            const SizedBox(height: 12),
            for (final (value, label, icon) in [
              ('system', t.themeSystem, Icons.brightness_auto),
              ('light', t.themeLight, Icons.light_mode_outlined),
              ('dark', t.themeDark, Icons.dark_mode_outlined),
            ])
              ListTile(
                minTileHeight: BlastoRadii.touch,
                leading: Icon(icon),
                title: Text(label),
                selected: theme.preference == value,
                trailing: theme.preference == value ? Icon(Icons.check, color: colors.accent) : null,
                onTap: () async {
                  final synced = await theme.choose(value, client: client);
                  if (!ctx.mounted) return;
                  onSaved?.call(synced ? t.themeSaved : t.themeLocal);
                },
              ),
          ]),
        ),
      ),
    ),
  );
}
