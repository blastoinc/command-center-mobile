import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../services/app_switcher.dart';
import '../theme/blasto_theme.dart';

class _Palette {
  final BlastoColors colors;
  _Palette(BuildContext context) : colors = BlastoColors.of(context);
  bool get dark => colors == BlastoColors.dark;
  Color get surface => colors.surface;
  Color get ink => colors.ink;
  Color get muted => colors.muted;
  Color get line => colors.line;
  Color get accent => colors.accent;
  Color get selected => colors.accentSoft;

  TextStyle label(double size, [FontWeight weight = FontWeight.w600]) =>
      TextStyle(fontFamily: 'Inter', fontSize: size, fontWeight: weight, color: ink);

  ButtonStyle button({bool row = false, bool active = false}) => TextButton.styleFrom(
    minimumSize: Size(BlastoRadii.touch, row ? 56 : BlastoRadii.touch),
    padding: row ? const EdgeInsets.symmetric(horizontal: 16, vertical: 8)
        : const EdgeInsets.only(left: 8, right: 12),
    visualDensity: VisualDensity.standard,
    backgroundColor: active ? selected : null,
    shape: row ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(BlastoRadii.button))
        : const StadiumBorder(),
  ).copyWith(
    overlayColor: WidgetStatePropertyAll(ink.withValues(alpha: 0.1)),
    side: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.focused)
        ? BorderSide(color: accent, width: 2) : BorderSide.none),
  );

  Widget icon(String id) => Container(
    foregroundDecoration: dark ? BoxDecoration(
      borderRadius: BorderRadius.circular(5.25),
      border: Border.all(color: muted.withValues(alpha: 0.70)),
    ) : null,
    child: Image.asset('assets/repo-icons/$id-512.png', width: 24, height: 24,
        excludeFromSemantics: true),
  );
}

AppBar switcherBar(BuildContext context, SwitcherController controller, List<Widget> actions,
    {bool enabled = true}) {
  final colors = _Palette(context);
  return AppBar(
    toolbarHeight: 56,
    centerTitle: false,
    titleSpacing: 4,
    backgroundColor: colors.surface,
    surfaceTintColor: Colors.transparent,
    shape: Border(bottom: BorderSide(color: colors.line)),
    title: _Trigger(controller, enabled),
    actions: actions,
  );
}

class _Trigger extends StatefulWidget {
  final SwitcherController controller;
  final bool enabled;
  const _Trigger(this.controller, this.enabled);

  @override
  State<_Trigger> createState() => _TriggerState();
}

class _TriggerState extends State<_Trigger> {
  final focus = FocusNode();

  @override
  void dispose() {
    focus.dispose();
    super.dispose();
  }

  Future<void> showApps() async {
    final controller = widget.controller;
    if (controller.apps.length <= 1) {
      return;
    }
    final colors = _Palette(context);
    final t = AppLocalizations.of(context)!;
    final target = await showModalBottomSheet<SwitcherApp>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 480),
      backgroundColor: colors.colors.raised,
      barrierLabel: t.switcherClose,
      barrierColor: colors.ink.withValues(alpha: colors.dark ? 0.56 : 0.40),
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(BlastoRadii.sheet))),
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation : const AnimationStyle(duration: Duration(milliseconds: 240)),
      builder: (_) => _Sheet(controller),
    );
    if (!mounted || !widget.enabled || controller.apps.length <= 1) {
      return;
    }
    focus.requestFocus();
    if (target == null || target.id == currentApp) {
      return;
    }
    bool allowed() => mounted && widget.enabled && controller.apps.length > 1 &&
        controller.apps.contains(target);
    final opened = await target.open(allowed: allowed);
    if (mounted && !opened && allowed()) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t.switcherError)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = _Palette(context);
    final interactive = widget.enabled && widget.controller.apps.length > 1;
    final mark = Row(mainAxisSize: MainAxisSize.min, children: [
      colors.icon(currentApp),
      const SizedBox(width: 8),
      Flexible(child: Text('Command Center', style: colors.label(15),
          maxLines: 1, overflow: TextOverflow.ellipsis)),
      if (interactive) ...[
        const SizedBox(width: 8),
        Icon(Icons.keyboard_arrow_down, size: 16, color: colors.muted),
      ],
    ]);
    if (!interactive) {
      return Padding(padding: const EdgeInsets.only(left: 8), child: mark);
    }
    return Semantics(
      label: AppLocalizations.of(context)!.switcherAriaLabel,
      child: TextButton(focusNode: focus, style: colors.button(), onPressed: showApps, child: mark),
    );
  }
}

class _Sheet extends StatefulWidget {
  final SwitcherController controller;
  const _Sheet(this.controller);

  @override
  State<_Sheet> createState() => _SheetState();
}

class _SheetState extends State<_Sheet> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(update);
  }

  void update() {
    if (widget.controller.apps.length <= 1 && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context);
    } else {
      setState(() {});
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(update);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final colors = _Palette(context);
    return Semantics(
      label: t.switcherMenuLabel,
      container: true,
      explicitChildNodes: true,
      child: SafeArea(top: false, child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(8, 12, 8, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Center(child: Container(width: 32, height: 4,
              decoration: BoxDecoration(color: colors.muted, borderRadius: BorderRadius.circular(2)))),
          const SizedBox(height: 8),
          const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: BrandRule()),
          const SizedBox(height: 8),
          Padding(padding: const EdgeInsets.all(8),
              child: Semantics(header: true, child: Text(t.switcherSheetTitle, style: colors.label(16)))),
          for (final app in widget.controller.apps) row(app, colors, t),
        ]),
      )),
    );
  }

  Widget row(SwitcherApp app, _Palette colors, AppLocalizations t) {
    final active = app.id == currentApp;
    return Semantics(
      selected: active,
      child: TextButton(
        style: colors.button(row: true, active: active),
        onPressed: () => Navigator.pop(context, app),
        child: Row(children: [
          colors.icon(app.id),
          const SizedBox(width: 12),
          Expanded(child: Text(app.name, style: colors.label(16, active ? FontWeight.w600 : FontWeight.w500))),
          if (active) Icon(Icons.check, size: 20, color: colors.accent, semanticLabel: t.switcherCurrentBadge),
        ]),
      ),
    );
  }
}
