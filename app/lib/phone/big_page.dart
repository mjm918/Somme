import 'package:flutter/cupertino.dart';

import 'icons.dart';
import 'look.dart';
import 'parts.dart';
import 'search_page.dart';

/// A page with a big title. As it scrolls, a small title takes the place of the
/// big one in the bar at the top and stays there, as the buttons do, and the
/// page goes on under them.
class BigPage extends StatefulWidget {
  const BigPage({super.key, required this.title, this.buttons, required this.children, this.onPull});
  final String title;
  final Widget? buttons;
  final List<Widget> children;
  final Future<void> Function()? onPull;

  @override
  State<BigPage> createState() => _BigPageState();
}

class _BigPageState extends State<BigPage> {
  /// So far up, the big title is on its way under the bar.
  static const _under = 18.0;
  final _scroll = ScrollController();
  final _small = ValueNotifier<bool>(false);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() => _small.value = _scroll.offset > _under);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _small.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = Look.of(context);
    final safe = MediaQuery.paddingOf(context);
    final swap = Duration(milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 180);
    final onPull = widget.onPull, buttons = widget.buttons;
    final barTop = safe.top + (you ? 8 : 2), barHeight = you ? 48.0 : 44.0;
    return Stack(
      children: [
        Pull(
          onPull: onPull,
          under: safe.top,
          child: CustomScrollView(
            controller: _scroll,
            physics: listPhysics,
            slivers: [
              SliverPadding(padding: EdgeInsets.only(top: safe.top + (you ? 8 : 0))),
              if (onPull != null && !you) CupertinoSliverRefreshControl(onRefresh: onPull),
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(16, 4, you ? 160 : 130, 14),
                  child: ValueListenableBuilder(
                    valueListenable: _small,
                    builder: (context, small, child) => AnimatedOpacity(duration: swap, opacity: small ? 0 : 1, child: child),
                    child: Semantics(
                      header: true,
                      child: Text(widget.title, maxLines: 1, style: sys(33, l.tx, weight: FontWeight.w700, line: 41)),
                    ),
                  ),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(12, 0, 12, safe.bottom + 80),
                sliver: SliverList.list(children: widget.children),
              ),
            ],
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: _scroll,
              builder: (context, _) => Stack(children: [TopFade(amount: _scroll.hasClients ? (_scroll.offset / _under).clamp(0, 1) : 0)]),
            ),
          ),
        ),
        Positioned(
          top: barTop,
          left: 16,
          right: 16,
          height: barHeight,
          child: IgnorePointer(
            child: Align(
              alignment: you ? Alignment.centerLeft : Alignment.center,
              child: ValueListenableBuilder(
                valueListenable: _small,
                builder: (context, small, _) => AnimatedSwitcher(
                  duration: swap,
                  child: small
                      ? Semantics(
                          header: true,
                          child: Text(
                            widget.title,
                            maxLines: 1,
                            style: sys(you ? 20 : 17, l.tx, weight: FontWeight.w600, line: you ? 25 : 22),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ),
            ),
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
          Positioned(top: safe.top + 2, right: 12, child: buttons),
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
