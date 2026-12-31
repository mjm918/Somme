import 'package:flutter/widgets.dart';

import '../core/core.dart';
import '../features/terminal/term_controller.dart';
import '../features/terminal/term_paint.dart';
import '../src/rust/api/terminal.dart' as rs;
import 'look.dart';

/// The newest lines of a terminal, small, as they are now.
class SmallTerm extends StatefulWidget {
  const SmallTerm(this.term, {super.key});
  final TermController term;

  @override
  State<SmallTerm> createState() => _SmallTermState();
}

class _SmallTermState extends State<SmallTerm> {
  final _scroll = ScrollController();
  final _screens = <int?, RenderTermScreen>{};
  final _still = ValueNotifier<bool>(true);
  TermPaintCache? _cache;

  @override
  void dispose() {
    _scroll.dispose();
    _still.dispose();
    _cache?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final metrics = TermMetrics.measure(family: 'JetBrains Mono', fontSize: 8, lineHeight: 1.5, dpr: MediaQuery.devicePixelRatioOf(context));
    if (_cache?.metrics != metrics) {
      _cache?.dispose();
      _cache = TermPaintCache(metrics);
    }
    return ListenableBuilder(
      listenable: Listenable.merge([widget.term, core.look]),
      builder: (context, _) {
        final f = widget.term.frame, theme = core.look.theme;
        if (f == null || theme == null) return const SizedBox.expand();
        final ink = Color(0xFF000000 | theme.foreground);
        final lines = <Widget>[];
        if (f.altScreen || !f.showsBlocks) {
          lines.add(_screen(f, null, f.altScreen ? f.lines : f.mainRows, theme));
        } else {
          // Enough of the last commands to fill the card.
          var rows = 0;
          for (final block in widget.term.blocks.reversed) {
            if (rows > 9) break;
            rows += block.rows + 2;
            lines.insert(
              0,
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!block.startup) ...[
                    if (block.cwd != null) Text(block.cwd!, maxLines: 1, style: mono(8, ink.withValues(alpha: .6), line: 12), textScaler: TextScaler.noScaling),
                    Text(
                      block.command,
                      maxLines: 2,
                      style: mono(8, ink, weight: FontWeight.w500, line: 12),
                      textScaler: TextScaler.noScaling,
                    ),
                  ],
                  if (block.rows > 0) _screen(f, block.id, block.rows, theme),
                ],
              ),
            );
          }
        }
        return LayoutBuilder(
          builder: (context, box) => SingleChildScrollView(
            controller: _scroll,
            reverse: true,
            physics: const NeverScrollableScrollPhysics(),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: box.maxHeight),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 7, 0, 4),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: lines),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _screen(rs.Frame f, int? block, int rows, rs.TermTheme theme) => TermScreen(
    term: widget.term,
    block: block,
    rows: rows,
    columns: f.columns,
    cache: _cache!,
    scroll: _scroll,
    generation: f.generation,
    cursor: null,
    selection: null,
    selectionColor: const Color(0x00000000),
    cursorColor: const Color(0x00000000),
    background: Color(0xFF000000 | theme.background),
    focused: false,
    blink: _still,
    screens: _screens,
  );
}
