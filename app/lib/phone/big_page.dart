import 'package:flutter/cupertino.dart';

import 'icons.dart';
import 'look.dart';
import 'now_bar.dart';
import 'search_page.dart';

/// A page with a big title that scrolls away, and buttons that stay.
class BigPage extends StatelessWidget {
  const BigPage({super.key, required this.title, this.buttons, required this.children, this.onPull});
  final String title;
  final Widget? buttons;
  final List<Widget> children;
  final Future<void> Function()? onPull;

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    final safe = MediaQuery.paddingOf(context);
    return Stack(
      children: [
        Pull(
          onPull: onPull,
          under: safe.top,
          child: CustomScrollView(
            physics: listPhysics,
            slivers: [
              SliverPadding(padding: EdgeInsets.only(top: safe.top + (you ? 8 : 0))),
              if (onPull != null && !you) CupertinoSliverRefreshControl(onRefresh: onPull),
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(16, 4, you ? 160 : 130, 14),
                  child: Semantics(
                    header: true,
                    child: Text(title, maxLines: 1, style: sys(33, l.tx, weight: FontWeight.w700, line: 41)),
                  ),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(12, 0, 12, safe.bottom + 80),
                sliver: SliverList.list(children: children),
              ),
              SliverToBoxAdapter(
                child: ValueListenableBuilder(
                  valueListenable: NowBar.showing,
                  builder: (context, shows, _) => SizedBox(height: shows ? NowBar.height : 0),
                ),
              ),
            ],
          ),
        ),
        if (you)
          Positioned(
            top: safe.top + 8,
            right: 4,
            // The way to search is among the pages elsewhere.
            child: Row(
              children: [
                RoundButton(PhIcon.magnifyingGlass, label: 'Search', onTap: () => openSearch(context)),
                ?buttons,
              ],
            ),
          )
        else if (buttons != null)
          Positioned(top: safe.top + 2, right: 12, child: buttons!),
      ],
    );
  }
}

/// Cards, two in a row.
class CardGrid extends StatelessWidget {
  const CardGrid(this.cards, {super.key});
  final List<Widget> cards;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final across = box.maxWidth > 560 ? 3 : 2;
      final width = (box.maxWidth - 8 * (across - 1)) / across;
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [for (final card in cards) SizedBox(width: width, child: card)],
      );
    },
  );
}
