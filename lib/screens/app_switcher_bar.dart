import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../services/app_switcher.dart';

class _Palette {
  final bool dark;
  _Palette(BuildContext context) : dark = Theme.of(context).brightness == Brightness.dark;
  Color get surface => dark ? const Color(0xff282725) : const Color(0xfffffefa);
  Color get ink => dark ? const Color(0xfff7f6f2) : const Color(0xff1f1e1d);
  Color get muted => dark ? const Color(0xffa9a79d) : const Color(0xff5b5c53);
  Color get line => dark ? const Color(0xff3a3936) : const Color(0xffd9d9cf);
  Color get accent => dark ? const Color(0xfff29a75) : const Color(0xffad4828);
  Color get selected => dark ? const Color(0xff2e2521) : const Color(0xfffff1e6);

  TextStyle label(double size, [FontWeight weight = FontWeight.w600]) =>
      TextStyle(fontFamily: 'Inter', fontSize: size, fontWeight: weight, color: ink);

  ButtonStyle button({bool row = false, bool active = false}) => TextButton.styleFrom(
    minimumSize: Size(48, row ? 56 : 48),
    padding: row ? const EdgeInsets.symmetric(horizontal: 16, vertical: 8)
        : const EdgeInsets.only(left: 8, right: 12),
    visualDensity: VisualDensity.standard,
    backgroundColor: active ? selected : null,
    shape: row ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))
        : const StadiumBorder(),
  ).copyWith(
    overlayColor: WidgetStatePropertyAll(ink.withValues(alpha: 0.1)),
    side: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.focused)
        ? BorderSide(color: accent, width: 2) : BorderSide.none),
  );

  Widget icon(String id) => Container(
    foregroundDecoration: dark ? BoxDecoration(
      borderRadius: BorderRadius.circular(5.25),
      border: Border.all(color: const Color.fromRGBO(169, 167, 157, 0.70)),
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
      backgroundColor: colors.surface,
      barrierLabel: t.switcherClose,
      barrierColor: colors.dark ? const Color.fromRGBO(0, 0, 0, 0.56)
          : const Color.fromRGBO(31, 30, 29, 0.40),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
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
