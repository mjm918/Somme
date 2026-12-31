import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';

import 'icons.dart';
import 'look.dart';

/// A page opened from another one: a bar on glass over what scrolls.
class PhonePage extends StatelessWidget {
  const PhonePage({
    super.key,
    required this.title,
    this.sub,
    this.end,
    this.close = false,
    this.onBack,
    required this.children,
    this.onPull,
    this.under,
    this.spaced = 16,
  });
  final String title;
  final String? sub;
  final Widget? end;
  final bool close;
  final VoidCallback? onBack;
  final List<Widget> children;
  final Future<void> Function()? onPull;

  /// Room between the parts.
  final double spaced;

  /// Stays at the bottom, over what scrolls.
  final Widget? under;

  @override
  Widget build(BuildContext context) {
    final safe = MediaQuery.paddingOf(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return Ground(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Pull(
            onPull: onPull,
            under: safe.top + 52,
            child: CustomScrollView(
              physics: listPhysics,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                SliverPadding(padding: EdgeInsets.only(top: safe.top + 52)),
                if (onPull != null && !you) CupertinoSliverRefreshControl(onRefresh: onPull),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(12, 4, 12, (keyboard > 0 ? keyboard : safe.bottom) + (under == null ? 16 : 80)),
                  sliver: SliverList.separated(
                    itemCount: children.length,
                    separatorBuilder: (_, _) => SizedBox(height: spaced),
                    itemBuilder: (_, i) => children[i],
                  ),
                ),
              ],
            ),
          ),
          const TopFade(),
          Positioned(
            top: safe.top + (you ? 6 : 2),
            left: you ? 4 : 12,
            right: you ? 4 : 12,
            child: TopBar(title: title, sub: sub, end: end, close: close, onBack: onBack),
          ),
          if (under != null) Positioned(left: 12, right: 12, bottom: keyboard > 0 ? keyboard + 8 : safe.bottom + 6, child: under!),
        ],
      ),
    );
  }
}

/// What scrolls under the bar at the top fades out there, and blurs, so the
/// title over it can be read.
class TopFade extends StatelessWidget {
  const TopFade({super.key, this.color, this.amount = 1});
  final Color? color;

  /// 0 for nothing of it, 1 for all.
  final double amount;

  @override
  Widget build(BuildContext context) {
    if (amount <= 0) return const SizedBox.shrink();
    final ground = color ?? Look.of(context).ground.first;
    final bar = MediaQuery.paddingOf(context).top + (you ? 50 : 44), whole = bar + (you ? 4 : 12);
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      height: whole,
      child: IgnorePointer(
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (!you)
              Align(
                alignment: Alignment.topCenter,
                child: ClipRect(
                  child: BackdropFilter(
                    filter: ui.ImageFilter.blur(sigmaX: 16 * amount, sigmaY: 16 * amount, tileMode: TileMode.mirror),
                    child: SizedBox(width: double.infinity, height: bar),
                  ),
                ),
              ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [0, bar / whole, 1],
                  colors: [
                    ground.withValues(alpha: amount),
                    ground.withValues(alpha: (you ? 1 : .8) * amount),
                    ground.withValues(alpha: 0),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A part of a page: a small name, and what is in it.
class Part extends StatelessWidget {
  const Part(this.name, this.child, {super.key, this.end});
  final String name;
  final Widget child;
  final Widget? end;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 6, 6),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sys(you ? 14 : 15, you ? l.blue : l.t2, weight: FontWeight.w600, line: 20),
                  ),
                ),
              ),
              ?end,
            ],
          ),
        ),
        child,
      ],
    );
  }
}

/// A line to fill in, among others on one card.
class FieldRow extends StatelessWidget {
  const FieldRow(
    this.label,
    this.controller, {
    super.key,
    this.hint = '',
    this.code = false,
    this.keys,
    this.secret = false,
    this.next = true,
    this.onDone,
    this.focus,
    this.onChanged,
  });
  final String label, hint;
  final TextEditingController controller;

  /// It holds something exact, like an address.
  final bool code;
  final TextInputType? keys;
  final bool secret, next;
  final VoidCallback? onDone;
  final FocusNode? focus;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    final style = code ? mono(15, l.tx, line: 21) : sys(17, l.tx, line: 22);
    return Semantics(
      label: label,
      child: Row(
        children: [
          const SizedBox(width: 12),
          SizedBox(
            width: 88,
            child: ExcludeSemantics(child: Text(label, style: sys(17, l.tx, line: 22))),
          ),
          Expanded(
            child: CupertinoTextField(
              controller: controller,
              focusNode: focus,
              decoration: const BoxDecoration(),
              padding: const EdgeInsets.fromLTRB(10, 11, 12, 11),
              style: style,
              placeholder: hint,
              placeholderStyle: style.copyWith(color: l.t2),
              cursorColor: l.blue,
              keyboardType: keys,
              obscureText: secret,
              autocorrect: false,
              enableSuggestions: false,
              smartDashesType: SmartDashesType.disabled,
              smartQuotesType: SmartQuotesType.disabled,
              textCapitalization: TextCapitalization.none,
              keyboardAppearance: l.dark ? Brightness.dark : Brightness.light,
              textInputAction: next ? TextInputAction.next : TextInputAction.done,
              onChanged: onChanged,
              onSubmitted: (_) => next ? FocusScope.of(context).nextFocus() : onDone?.call(),
            ),
          ),
        ],
      ),
    );
  }
}

/// A line with something to pick from a menu.
class PickRow<T> extends StatelessWidget {
  const PickRow(this.label, {super.key, required this.value, required this.choices, required this.onPick, this.sub});
  final String label;
  final String? sub;
  final T value;
  final List<(T, String, PhIcon)> choices;
  final ValueChanged<T> onPick;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    final now = choices.where((choice) => choice.$1 == value).firstOrNull?.$2 ?? '';
    return Builder(
      builder: (at) => Tap(
        scale: .985,
        round: 4,
        label: '$label, $now',
        onTap: () =>
            showMenuOf(at, [for (final (choice, name, icon) in choices) MenuChoice(name, choice == value ? PhIcon.check : icon, () => onPick(choice))]),
        child: ExcludeSemantics(
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.fromLTRB(12, 6, 11, 6),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label, style: sys(17, l.tx, line: 22)),
                      if (sub != null) Text(sub!, style: sys(14, l.t2, line: 18)),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(now, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.end, style: sys(17, l.t2, line: 22)),
                ),
                const SizedBox(width: 6),
                Ph(PhIcon.caretUpDown, size: 15, color: l.t2),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A line with a switch.
class SwitchRow extends StatelessWidget {
  const SwitchRow(this.label, {super.key, this.sub, required this.on, required this.onChanged});
  final String label;
  final String? sub;
  final bool on;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    return MergeSemantics(
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.fromLTRB(12, 6, 11, 6),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: sys(17, l.tx, line: 22)),
                  if (sub != null) Text(sub!, style: sys(14, l.t2, line: 18)),
                ],
              ),
            ),
            const SizedBox(width: 10),
            OnOff(on, onChanged: onChanged),
          ],
        ),
      ),
    );
  }
}

/// Words where a list would be, while there is nothing to list.
class NothingYet extends StatelessWidget {
  const NothingYet(this.icon, this.title, this.text, {super.key, this.action, this.onAction});
  final PhIcon icon;
  final String title, text;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    return RaisedCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          IconTile(icon, size: 38),
          const SizedBox(height: 10),
          Text(title, style: sys(20, l.tx, weight: FontWeight.w700, line: 25)),
          const SizedBox(height: 4),
          Text(text, style: sys(16, l.t2, line: 21)),
          if (action != null) ...[const SizedBox(height: 12), SolidButton(action!, main: true, round: true, height: 44, onTap: onAction)],
        ],
      ),
    );
  }
}

/// Asks something in a sheet: a title, some words, what to do and what else.
/// Gives true for [yes], and false for [no] or when it is put away.
Future<bool> askSheet(
  BuildContext context, {
  required String title,
  String? text,
  Widget? more,
  required String yes,
  String no = 'Cancel',
  bool danger = false,
}) async =>
    await showSheetOf<bool>(context, (context) {
      final l = Look.of(context);
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            textAlign: TextAlign.center,
            style: sys(22, l.tx, weight: FontWeight.w700, line: 28),
          ),
          if (text != null) ...[const SizedBox(height: 4), Text(text, textAlign: TextAlign.center, style: sys(16, l.t2, line: 21))],
          const SizedBox(height: 14),
          if (more != null) ...[more, const SizedBox(height: 14)],
          SolidButton(yes, main: !danger, danger: danger, onTap: () => Navigator.of(context).pop(true)),
          const SizedBox(height: 8),
          SolidButton(no, onTap: () => Navigator.of(context).pop(false)),
        ],
      );
    }) ??
    false;

/// Asks for one line of text, like a name. Null when it was put away.
Future<String?> askText(
  BuildContext context, {
  required String title,
  String? text,
  required String yes,
  String hint = '',
  String start = '',
  bool secret = false,
  bool pickName = false,
  bool mayBeEmpty = false,
}) async {
  final field = TextEditingController(text: start);
  // The name without its ending is what mostly changes.
  final dot = start.lastIndexOf('.');
  field.selection = TextSelection(baseOffset: 0, extentOffset: pickName && dot > 0 ? dot : start.length);
  final said = await showSheetOf<String>(context, (context) {
    final l = Look.of(context);
    void done() {
      final said = secret ? field.text : field.text.trim();
      if (said.isNotEmpty || mayBeEmpty) Navigator.of(context).pop(said);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          textAlign: TextAlign.center,
          style: sys(22, l.tx, weight: FontWeight.w700, line: 28),
        ),
        if (text != null) ...[const SizedBox(height: 4), Text(text, textAlign: TextAlign.center, style: sys(16, l.t2, line: 21))],
        const SizedBox(height: 14),
        LineField(controller: field, hint: hint, autofocus: true, secret: secret, onDone: done),
        const SizedBox(height: 12),
        SolidButton(yes, main: true, onTap: done),
        const SizedBox(height: 8),
        SolidButton('Cancel', onTap: () => Navigator.of(context).pop()),
      ],
    );
  }, mayDismiss: false);
  // The sheet still slides away with the field in it.
  Future.delayed(const Duration(seconds: 1), field.dispose);
  return said;
}

/// The same at the start of a line.
String whenWasAlone(int ms) {
  final said = whenWas(ms);
  return said[0].toUpperCase() + said.substring(1);
}

/// How long ago something was, in a word or two.
String whenWas(int ms) {
  final then = DateTime.fromMillisecondsSinceEpoch(ms), now = DateTime.now();
  final days = DateTime(now.year, now.month, now.day).difference(DateTime(then.year, then.month, then.day)).inDays;
  if (days <= 0) return 'today ${then.hour}:${then.minute.toString().padLeft(2, '0')}';
  if (days == 1) return 'yesterday';
  const week = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
  const months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
  if (days < 7) return week[then.weekday - 1];
  return '${then.day} ${months[then.month - 1]}${then.year == now.year ? '' : ' ${then.year}'}';
}

/// A size in bytes, in short.
String howBig(int bytes) {
  if (bytes < 1000) return bytes == 1 ? '1 byte' : '$bytes bytes';
  var size = bytes / 1000;
  for (final unit in const ['KB', 'MB', 'GB']) {
    if (size < 1000) return '${size < 10 ? size.toStringAsFixed(1).replaceFirst('.0', '') : size.round()} $unit';
    size /= 1000;
  }
  return '${size.toStringAsFixed(1)} TB';
}
