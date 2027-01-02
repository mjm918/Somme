import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../theme/dress.dart';
import '../theme/tokens.dart';

/// The stickers Somme comes with, in `assets/stickers`, by kind. All are
/// open: see the note beside them.
const stickerKinds = <String, List<String>>{
  'Cats': [
    'kitty',
    'cat-happy',
    'cat-love',
    'cat-kiss',
    'cat-laugh',
    'kitty-sleepy',
    'kitty-black',
    'paws',
    'cat-grin',
    'cat-wry',
    'cat-cross',
    'cat-cry',
    'cat-weary',
    'paw-prints',
  ],
  'Bows and hearts': [
    'ribbon',
    'bow-heart',
    'hearts',
    'heart-sparkle',
    'growing-heart',
    'love-letter',
    'heart-red',
    'heart-pink',
    'heart-purple',
    'heart-blue',
    'heart-white',
    'heart-arrow',
    'heart-hands',
    'hearts-round',
    'heart-mend',
    'kiss',
    'ring',
    'gem',
    'lipstick',
    'nail-polish',
    'handbag',
    'dress',
    'ballet',
    'hair-bow',
  ],
  'Animals': [
    'bunny',
    'bunny-face',
    'hamster',
    'teddy',
    'bear',
    'panda',
    'koala',
    'puppy',
    'fox',
    'chick',
    'unicorn',
    'dino',
    'mouse',
    'tiger',
    'lion',
    'cow',
    'pig',
    'monkey',
    'monkey-shy',
    'frog',
    'hedgehog',
    'otter',
    'sloth',
    'raccoon',
    'deer',
    'giraffe',
    'elephant',
    'llama',
    'owl',
    'duck',
    'swan',
    'parrot',
    'flamingo',
    'bird',
    'hatching',
    'polar-bear',
    'squirrel',
    'butterfly',
    'ladybug',
    'bee',
    'snail',
    'dragon',
    'sauropod',
  ],
  'Sea': [
    'whale',
    'penguin',
    'dolphin',
    'octopus',
    'turtle',
    'seal',
    'shark',
    'fish',
    'pufferfish',
    'crab',
    'jellyfish',
    'shell',
    'coral',
    'wave',
    'bubbles',
    'sailboat',
    'anchor',
    'island',
  ],
  'Food': [
    'strawberry',
    'cherries',
    'cupcake',
    'cake',
    'donut',
    'ice-cream',
    'lollipop',
    'candy',
    'cookie',
    'bubble-tea',
    'milk',
    'coffee',
    'peach',
    'watermelon',
    'pineapple',
    'lemon',
    'avocado',
    'grapes',
    'blueberries',
    'banana',
    'birthday-cake',
    'pancakes',
    'waffle',
    'custard',
    'chocolate',
    'honey',
    'pretzel',
    'croissant',
    'pizza',
    'burger',
    'fries',
    'ramen',
    'sushi',
    'onigiri',
    'dango',
    'taco',
    'egg',
    'popcorn',
    'tea',
    'teapot',
    'juice',
  ],
  'Flowers and plants': [
    'blossom',
    'flower',
    'sunflower',
    'cactus',
    'mushroom',
    'rose',
    'tulip',
    'daisy',
    'lotus',
    'hyacinth',
    'bouquet',
    'clover',
    'leaf',
    'leaves',
    'seedling',
    'plant',
    'palm',
    'tree',
  ],
  'Sky and space': [
    'rainbow',
    'cloud',
    'sun',
    'moon',
    'star',
    'sparkles',
    'rocket',
    'moon-face',
    'full-moon',
    'shooting-star',
    'planet',
    'earth',
    'ufo',
    'alien',
    'astronaut',
    'comet',
    'telescope',
    'satellite',
    'storm',
    'rain',
    'snowflake',
    'lightning',
    'umbrella',
    'tornado',
    'fuji',
  ],
  'Faces': [
    'ghost',
    'robot',
    'smile',
    'cool',
    'love-eyes',
    'loved',
    'star-eyes',
    'party-face',
    'wink',
    'tongue',
    'thinking',
    'nerd',
    'sleepy',
    'pleading',
    'melting',
    'hug',
    'angel',
    'devil',
    'laugh',
    'mind-blown',
    'monster',
    'clown',
    'skull',
    'poo',
  ],
  'Play': [
    'game',
    'headphone',
    'balloon',
    'gift',
    'party',
    'confetti',
    'joystick',
    'dice',
    'puzzle',
    'eight-ball',
    'football',
    'basketball',
    'skateboard',
    'roller-skate',
    'guitar',
    'piano',
    'music',
    'microphone',
    'mirror-ball',
    'palette',
    'crayon',
    'camera',
    'ferris-wheel',
    'carousel',
    'kite',
    'yarn',
    'trophy',
    'medal',
  ],
  'Work': [
    'fire',
    'laptop',
    'keyboard',
    'mouse-computer',
    'desktop',
    'floppy',
    'bulb',
    'gear',
    'wrench',
    'toolbox',
    'lock',
    'key',
    'shield',
    'bug',
    'package',
    'pencil',
    'memo',
    'books',
    'notebook',
    'clip',
    'pin',
    'magnet',
    'test-tube',
    'brain',
    'eyes',
    'hundred',
    'check',
    'warning',
    'construction',
    'police-light',
    'bell',
    'chart',
    'bomb',
  ],
  'Magic': ['crown', 'wand', 'crystal', 'castle', 'top-hat', 'nazar', 'mirror', 'candle', 'ninja', 'swords', 'tarot', 'lantern'],
  'Days': [
    'christmas-tree',
    'santa',
    'snowman',
    'pumpkin',
    'firework',
    'sparkler',
    'red-envelope',
    'moon-cake',
    'diya',
    'star-crescent',
    'pinata',
    'dolls',
    'wind-chime',
    'koi',
  ],
};

/// Their names, all together.
final stickerNames = {for (final kind in stickerKinds.values) ...kind};

/// The pictures the user added, for stickers and the background. They stay
/// on this computer: a look names them, and where there is none by that
/// name nothing is drawn.
class OwnPictures extends ChangeNotifier {
  Directory? _folder;
  Map<String, File> _files = const {};

  static const kinds = ['png', 'jpg', 'jpeg', 'webp', 'gif'];

  /// A picture may be this big. It is read whole each time it is drawn anew.
  static const most = 20 << 20;

  List<String> get names => _files.keys.toList();
  File? operator [](String name) => _files[name];

  /// Reads what is in the folder, which may not be there yet.
  void open(String dataDir) {
    _folder = Directory(p.join(dataDir, 'looks', 'pictures'));
    _read();
  }

  void _read() {
    final folder = _folder;
    final found = <String, File>{};
    try {
      if (folder != null && folder.existsSync()) {
        final files = [
          for (final file in folder.listSync(followLinks: false))
            if (file is File && kinds.contains(_kind(file.path))) file,
        ]..sort((a, b) => p.basename(a.path).compareTo(p.basename(b.path)));
        for (final file in files) {
          found[p.basenameWithoutExtension(file.path)] = file;
        }
      }
    } on FileSystemException {
      // A folder that can't be read has no pictures.
    }
    _files = found;
    notifyListeners();
  }

  static String _kind(String path) => p.extension(path).replaceFirst('.', '').toLowerCase();

  /// Takes a copy of a picture in. Gives its name, or throws words to show.
  Future<String> add(String path) async {
    final folder = _folder, kind = _kind(path), file = File(path);
    if (folder == null) throw 'Somme is still starting.';
    if (!kinds.contains(kind)) throw 'Somme can use PNG, JPEG, WebP and GIF pictures.';
    if (await file.length() > most) throw 'This picture is over 20 MB. Pick a smaller one.';
    try {
      // Read once here, so a file that is no picture is told at once.
      final codec = await ui.instantiateImageCodec(await file.readAsBytes(), targetWidth: 32);
      codec.dispose();
    } on Object {
      throw 'This file could not be read as a picture.';
    }
    final wanted = p.basenameWithoutExtension(path).toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');
    final base = wanted.isEmpty ? 'picture' : wanted.substring(0, math.min(wanted.length, 40));
    var name = base;
    for (var n = 2; _files.containsKey(name) || stickerNames.contains(name); n++) {
      name = '$base-$n';
    }
    await folder.create(recursive: true);
    await file.copy(p.join(folder.path, '$name.$kind'));
    _read();
    return name;
  }

  /// Deletes Somme's copy. The file it came from stays.
  Future<void> remove(String name) async {
    final file = _files[name];
    if (file == null) return;
    await file.delete();
    // The next picture may get this one's name.
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    _read();
  }
}

final ownPictures = OwnPictures();

/// Whether stickers may move: the window is in front, and Settings lets
/// things move. Else they stand still, so they cost nothing.
bool stickersMove(BuildContext context, AppLifecycleState? state) => (state == null || state == AppLifecycleState.resumed) && Motion.moves(context);

/// One sticker's picture, filling a square of [size]. Nothing when there is
/// none by that name here.
class StickerPicture extends StatelessWidget {
  const StickerPicture(this.name, {super.key, required this.size});
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: ownPictures,
    builder: (context, _) {
      final ImageProvider picture;
      if (ownPictures[name] case final file?) {
        // Read at a few sizes only, so that making it bigger by hand does
        // not read the file over and over.
        final pixels = size * MediaQuery.devicePixelRatioOf(context);
        final side = pixels <= 256 ? 256 : (pixels <= 512 ? 512 : 1024);
        picture = ResizeImage(FileImage(file), width: side, height: side, policy: ResizeImagePolicy.fit);
      } else if (stickerNames.contains(name)) {
        picture = AssetImage('assets/stickers/$name.webp');
      } else {
        return SizedBox.square(dimension: size);
      }
      return Image(
        image: picture,
        width: size,
        height: size,
        fit: BoxFit.contain,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
    },
  );
}

/// One clock for every sticker that floats, wiggles, bounces or spins. It
/// ticks 24 times a second, and only while one is listening.
class _Clock extends ChangeNotifier {
  Timer? _timer;
  double seconds = 0;

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    _timer ??= Timer.periodic(const Duration(microseconds: 1000000 ~/ 24), (_) {
      seconds += 1 / 24;
      notifyListeners();
    });
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (hasListeners) return;
    _timer?.cancel();
    _timer = null;
  }
}

final _clock = _Clock();

/// A sticker with its tilt and its move, in a square of its size.
class StickerView extends StatelessWidget {
  const StickerView(this.spot, {super.key, this.moves = true, this.beat = 0});
  final StickerSpot spot;
  final bool moves;

  /// Sets it apart from the others, so they don't all move as one.
  final int beat;

  @override
  Widget build(BuildContext context) {
    Widget picture = TickerMode(
      enabled: moves,
      child: StickerPicture(spot.name, size: spot.size),
    );
    if (spot.clear > 0) picture = Opacity(opacity: 1 - spot.clear / 100, child: picture);
    final tilt = spot.tilt * math.pi / 180;
    final still = spot.move == StickerMove.still || !moves;
    return RepaintBoundary(
      child: ListenableBuilder(
        listenable: still ? const AlwaysStoppedAnimation(0) : _clock,
        builder: (context, child) {
          if (still) return Transform.rotate(angle: tilt, child: child);
          final t = _clock.seconds + beat * .73, side = spot.size;
          final (Offset by, double turn) = switch (spot.move) {
            StickerMove.float => (Offset(0, math.sin(t * 1.5) * side * .06), 0.0),
            StickerMove.wiggle => (Offset.zero, math.sin(t * 5) * .13),
            StickerMove.bounce => (Offset(0, -math.sin(t * 4).abs() * side * .14), 0.0),
            StickerMove.spin => (Offset.zero, t * .9),
            StickerMove.still => (Offset.zero, 0.0),
          };
          return Transform.translate(
            offset: by,
            child: Transform.rotate(angle: tilt + turn, child: child),
          );
        },
        child: picture,
      ),
    );
  }
}

/// Knows whether the window is in front, and builds again when it changes.
mixin InFront<T extends StatefulWidget> on State<T> {
  late final AppLifecycleListener _life;
  AppLifecycleState? inFront = WidgetsBinding.instance.lifecycleState;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(onStateChange: (state) => setState(() => inFront = state));
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }
}

/// What a look puts behind everything in the window, over its colors: a
/// pattern, a picture, and the stickers that sit behind the panels.
class DressedGround extends StatefulWidget {
  const DressedGround({super.key});

  @override
  State<DressedGround> createState() => _DressedGroundState();
}

class _DressedGroundState extends State<DressedGround> with InFront {
  @override
  Widget build(BuildContext context) {
    final t = context.tk, ground = t.dress.ground;
    final behind = [
      for (final (index, spot) in t.dress.stickers.indexed)
        if (spot.behind) (index, spot),
    ];
    if (ground.pattern == Pattern.none && ground.picture.isEmpty && behind.isEmpty) return const SizedBox.expand();
    final moves = stickersMove(context, inFront);
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, box) => Stack(
          fit: StackFit.expand,
          children: [
            if (ground.picture.isNotEmpty) _picture(context, ground, moves),
            if (ground.pattern != Pattern.none)
              RepaintBoundary(
                child: PatternFill(
                  ground.pattern,
                  // At full strength a pattern still leaves names readable.
                  color: (ground.patternColor ?? (t.dark ? Colors.white : Colors.black)).withValues(
                    alpha: ground.strength * (ground.patternColor == null ? .22 : .5),
                  ),
                ),
              ),
            for (final (index, spot) in behind)
              Positioned.fromRect(
                rect: spot.box(box.biggest),
                child: StickerView(spot, moves: moves, beat: index),
              ),
          ],
        ),
      ),
    );
  }

  Widget _picture(BuildContext context, GroundDress ground, bool moves) => ListenableBuilder(
    listenable: ownPictures,
    builder: (context, _) {
      final file = ownPictures[ground.picture];
      if (file == null) return const SizedBox.expand();
      return RepaintBoundary(
        child: TickerMode(
          enabled: moves,
          child: Opacity(
            // Names sit right on it, so the window's color stays in front.
            opacity: ground.strength * .55,
            child: Image(
              image: ResizeImage(FileImage(file), width: 2560, height: 2560, policy: ResizeImagePolicy.fit),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              filterQuality: FilterQuality.medium,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => const SizedBox.expand(),
            ),
          ),
        ),
      );
    },
  );
}

/// A pattern that fills its box. One tile of it is drawn once and laid side
/// by side, so a big window costs no more than a small one.
class PatternFill extends StatefulWidget {
  const PatternFill(this.pattern, {super.key, required this.color});
  final Pattern pattern;
  final Color color;

  @override
  State<PatternFill> createState() => _PatternFillState();
}

class _PatternFillState extends State<PatternFill> {
  ui.Image? _tile;
  double _dpr = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final dpr = MediaQuery.devicePixelRatioOf(context);
    if (dpr != _dpr) _make(dpr);
  }

  @override
  void didUpdateWidget(PatternFill old) {
    super.didUpdateWidget(old);
    if (old.pattern != widget.pattern || old.color != widget.color) _make(_dpr);
  }

  void _make(double dpr) {
    _dpr = dpr;
    _tile?.dispose();
    final recorder = ui.PictureRecorder();
    final side = patternTile(widget.pattern);
    final canvas = Canvas(recorder)..scale(dpr);
    drawPattern(canvas, widget.pattern, widget.color);
    final picture = recorder.endRecording();
    _tile = picture.toImageSync((side.width * dpr).round(), (side.height * dpr).round());
    picture.dispose();
  }

  @override
  void dispose() {
    _tile?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(painter: _TilePainter(_tile!, _dpr), isComplex: true, child: const SizedBox.expand());
}

class _TilePainter extends CustomPainter {
  _TilePainter(this.tile, this.dpr);
  final ui.Image tile;
  final double dpr;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawRect(
    Offset.zero & size,
    Paint()
      ..shader = ImageShader(
        tile,
        TileMode.repeated,
        TileMode.repeated,
        Matrix4.diagonal3Values(1 / dpr, 1 / dpr, 1).storage,
        filterQuality: FilterQuality.low,
      ),
  );

  @override
  bool shouldRepaint(_TilePainter old) => old.tile != tile || old.dpr != dpr;
}

/// How big one tile of a pattern is.
Size patternTile(Pattern pattern) => switch (pattern) {
  Pattern.dots => const Size(22, 22),
  Pattern.grid => const Size(28, 28),
  Pattern.stripes => const Size(24, 24),
  Pattern.checks => const Size(44, 44),
  Pattern.waves => const Size(56, 28),
  Pattern.clouds => const Size(150, 110),
  _ => const Size(84, 84),
};

/// One tile of a pattern. What leaves it at one side comes in at the other.
void drawPattern(Canvas canvas, Pattern pattern, Color color) {
  final fill = Paint()
    ..color = color
    ..isAntiAlias = true;
  final line = Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.4;
  void twice(Path shape, double size, {double tilt = .25}) {
    void put(double x, double y, double turn) {
      canvas
        ..save()
        ..translate(x, y)
        ..rotate(turn)
        ..scale(size)
        ..drawPath(shape, fill)
        ..restore();
    }

    put(21, 21, -tilt);
    put(63, 63, tilt);
  }

  switch (pattern) {
    case Pattern.none:
      break;
    case Pattern.dots:
      canvas.drawCircle(const Offset(11, 11), 2.2, fill);
    case Pattern.grid:
      canvas
        ..drawRect(const Rect.fromLTWH(0, 0, 28, 1), fill)
        ..drawRect(const Rect.fromLTWH(0, 1, 1, 27), fill);
    case Pattern.stripes:
      // One slanted band, and the two corners that finish it next door.
      canvas
        ..drawPath(Path()..addPolygon(const [Offset(0, 24), Offset(24, 0), Offset(24, 12), Offset(12, 24)], true), fill)
        ..drawPath(Path()..addPolygon(const [Offset(0, 0), Offset(12, 0), Offset(0, 12)], true), fill);
    case Pattern.checks:
      canvas
        ..drawRect(const Rect.fromLTWH(0, 0, 22, 22), fill)
        ..drawRect(const Rect.fromLTWH(22, 22, 22, 22), fill);
    case Pattern.waves:
      canvas.drawPath(
        Path()
          ..moveTo(0, 14)
          ..cubicTo(9.3, 5, 18.7, 5, 28, 14)
          ..cubicTo(37.3, 23, 46.7, 23, 56, 14),
        line,
      );
    case Pattern.hearts:
      twice(_heart, 9);
    case Pattern.stars:
      twice(_star, 9.5);
    case Pattern.paws:
      twice(_paw, 9.5, tilt: .45);
    case Pattern.flowers:
      twice(_flower, 9.5);
    case Pattern.clouds:
      for (final at in const [Offset(40, 32), Offset(112, 84)]) {
        canvas
          ..save()
          ..translate(at.dx, at.dy)
          ..scale(20)
          ..drawPath(_cloud, fill)
          ..restore();
      }
  }
}

// Shapes about the middle, from -1 to 1.

final _heart = Path()
  ..moveTo(0, .92)
  ..cubicTo(-1.5, -.1, -.95, -1.05, -.42, -.9)
  ..cubicTo(-.2, -.84, -.06, -.66, 0, -.46)
  ..cubicTo(.06, -.66, .2, -.84, .42, -.9)
  ..cubicTo(.95, -1.05, 1.5, -.1, 0, .92)
  ..close();

final _star = () {
  final path = Path();
  for (var i = 0; i < 10; i++) {
    final far = i.isEven ? 1.0 : .46, turn = -math.pi / 2 + i * math.pi / 5;
    final x = math.cos(turn) * far, y = math.sin(turn) * far;
    i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
  }
  return path..close();
}();

Path _joined(List<Rect> ovals) => ovals.map((r) => Path()..addOval(r)).reduce((a, b) => Path.combine(PathOperation.union, a, b));

Rect _oval(double x, double y, double w, [double? h]) => Rect.fromCenter(center: Offset(x, y), width: w, height: h ?? w);

final _paw = _joined([_oval(0, .36, 1.16, .96), _oval(-.78, -.14, .42, .56), _oval(-.3, -.64, .44, .6), _oval(.3, -.64, .44, .6), _oval(.78, -.14, .42, .56)]);

final _flower = Path.combine(
  PathOperation.difference,
  _joined([for (var i = 0; i < 5; i++) _oval(math.sin(i * math.pi * .4) * .56, -math.cos(i * math.pi * .4) * .56, .82)]),
  Path()..addOval(_oval(0, 0, .46)),
);

final _cloud = _joined([_oval(-.62, .16, .8), _oval(-.08, -.16, 1.06), _oval(.6, .1, .84), _oval(0, .32, 1.7, .5)]);
