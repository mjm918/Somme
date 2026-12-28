import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../src/rust/api/credits.dart' as cr;
import '../../theme/tokens.dart';
import '../../widgets/controls.dart';
import '../../widgets/motion.dart';
import '../../widgets/pressable.dart';
import '../../widgets/surfaces.dart';
import '../library/common.dart';
import 'parts.dart';

/// Settings → Credits: the open source work Somme is built from. A click on
/// a row opens its page.
class CreditsSettings extends StatefulWidget {
  const CreditsSettings({super.key});

  @override
  State<CreditsSettings> createState() => _CreditsSettingsState();
}

class _CreditsSettingsState extends State<CreditsSettings> {
  final _all = cr.credits();
  late final _other = [
    for (final credit in _all)
      if (credit.kind == cr.CreditKind.other) credit,
  ];
  late final _libraries = [
    for (final credit in _all)
      if (credit.kind != cr.CreditKind.other) credit,
  ];
  late var _shown = _libraries;
  final _filter = TextEditingController();
  final _scroll = ScrollController();

  @override
  void dispose() {
    _filter.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Keeps the libraries that have every typed word in their name, their
  /// license or their kind.
  void _typed(String text) {
    final words = text.toLowerCase().split(RegExp(r'\s+')).where((word) => word.isNotEmpty).toList();
    setState(() {
      _shown = words.isEmpty
          ? _libraries
          : [
              for (final credit in _libraries)
                if (words.every('${credit.name} ${credit.license ?? ''} ${_kind(credit)}'.toLowerCase().contains)) credit,
            ];
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final count = _shown.length == _libraries.length ? '${_libraries.length} libraries' : '${_shown.length} of ${_libraries.length} libraries';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingGroup(
          'Open source',
          first: true,
          note: 'Somme is built on open source work. Thank you to everyone behind it.',
          children: [for (final credit in _other) _CreditRow(credit, tall: true)],
        ).rise(),
        const GroupTitle('Libraries'),
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            children: [
              Expanded(
                child: WField(
                  controller: _filter,
                  hint: 'Filter libraries',
                  height: 28,
                  radius: 8,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  onChanged: _typed,
                ),
              ),
              const SizedBox(width: 12),
              Text(count, style: t.caption),
            ],
          ),
        ).rise(1),
        WCard(
          radius: 12,
          child: SizedBox(
            height: 420,
            child: _shown.isEmpty
                ? Center(child: Text('No library matches.', style: t.caption))
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.all(4),
                    itemExtent: 30,
                    itemCount: _shown.length,
                    itemBuilder: (context, i) => _CreditRow(_shown[i]),
                  ),
          ),
        ).rise(1),
      ],
    );
  }
}

String _kind(cr.CreditDto credit) => switch (credit.kind) {
  cr.CreditKind.rust => 'Rust crate',
  cr.CreditKind.dart => 'Dart package',
  cr.CreditKind.other => '',
};

class _CreditRow extends StatelessWidget {
  const _CreditRow(this.credit, {this.tall = false});
  final cr.CreditDto credit;

  /// A row of a card, not of the long list.
  final bool tall;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final library = credit.kind != cr.CreditKind.other;
    return Pressable(
      radius: 7,
      label: credit.name,
      onTap: () => launchUrl(Uri.parse(credit.link)),
      builder: (context, s) => AnimatedContainer(
        duration: Motion.fast,
        curve: Motion.smooth,
        height: tall ? 36 : 30,
        padding: EdgeInsets.symmetric(horizontal: tall ? 12 : 9),
        decoration: BoxDecoration(color: s.hovered ? t.f1 : t.f1.withValues(alpha: 0), borderRadius: rounded(tall ? 0 : 7)),
        child: Row(
          children: [
            Flexible(
              flex: library ? 0 : 1,
              fit: library ? FlexFit.loose : FlexFit.tight,
              child: Text(credit.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.body),
            ),
            if (library) ...[
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  '${credit.versions}  ·  ${_kind(credit)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.caption.copyWith(color: t.t3),
                ),
              ),
            ],
            const SizedBox(width: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 240),
              child: Text(credit.license ?? 'See its page', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption),
            ),
          ],
        ),
      ),
    );
  }
}
