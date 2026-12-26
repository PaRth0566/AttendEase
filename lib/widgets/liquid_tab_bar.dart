import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../theme/app_theme.dart';
import '../theme/glass_button.dart';

/// One tab of a [LiquidTabBar]. A screen reader says [name] in place of a
/// shortened [label].
typedef LiquidTab = ({String label, String name});

/// A row of tabs with a coloured pill on the chosen one.
///
/// Touched, the pill lifts into a clear lens that stands out above and below
/// the bar, runs to the finger and stays with it, bending the words it crosses.
/// Let go, it settles on the tab under it and takes its colour again. It gives
/// like jelly as it speeds up and slows down, and pulled past an end it holds
/// back and tugs the whole bar along.
class LiquidTabBar extends StatefulWidget {
  const LiquidTabBar({
    super.key,
    required this.tabs,
    required this.selectedIndex,
    required this.onChanged,
  }) : assert(tabs.length > 1);

  final List<LiquidTab> tabs;
  final int selectedIndex;

  /// Called once the finger is let go on another tab.
  final ValueChanged<int> onChanged;

  @override
  State<LiquidTabBar> createState() => _LiquidTabBarState();
}

class _LiquidTabBarState extends State<LiquidTabBar>
    with SingleTickerProviderStateMixin {
  static ui.FragmentProgram? _program;

  final _PillMotion _pill = _PillMotion();
  late final Ticker _ticker;
  Duration _last = Duration.zero;

  /// Without it, and until it is there, the row is painted without bending.
  ui.FragmentShader? _shader;
  _Layout? _layout;
  ui.Image? _words;

  /// The finger that has hold of the pill, and where it landed.
  int? _finger;
  Offset _landed = Offset.zero;
  bool _dragging = false;

  /// How far past an end tab the lens may be pulled before it would leave the
  /// screen.
  double _room = double.infinity;

  bool get _still => MediaQuery.disableAnimationsOf(context);

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
    unawaited(_loadShader());
  }

  @override
  void didUpdateWidget(LiquidTabBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selectedIndex != oldWidget.selectedIndex && _finger == null) {
      _settleOn(widget.selectedIndex);
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _pill.dispose();
    _shader?.dispose();
    _words?.dispose();
    _layout?.dispose();
    super.dispose();
  }

  Future<void> _loadShader() async {
    try {
      final ui.FragmentProgram program = _program ??=
          await ui.FragmentProgram.fromAsset('shaders/liquid_tab.frag');
      if (mounted) setState(() => _shader = program.fragmentShader());
    } catch (error) {
      debugPrint('Tab shader unavailable: $error');
    }
  }

  void _tick(Duration elapsed) {
    final double seconds =
        (elapsed - _last).inMicroseconds / Duration.microsecondsPerSecond;
    _last = elapsed;
    if (_pill.advance(seconds) && _finger == null) _ticker.stop();
  }

  void _wake() {
    if (_still) {
      _pill.rest();
    } else if (!_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    }
  }

  void _settleOn(int index) {
    final _Layout? layout = _layout;
    if (layout == null) return;
    if (_pill.goTo(layout.middleOf(index))) _wake();
  }

  void _choose(int index) {
    _settleOn(index);
    if (index != widget.selectedIndex) widget.onChanged(index);
  }

  void _land(PointerDownEvent event) {
    if (_finger != null || event.buttons != kPrimaryButton) return;
    _finger = event.pointer;
    _landed = event.localPosition;
    _dragging = false;
    if (_still) return;
    _room = _roomBeside();
    _pill.hold(_under(event.localPosition.dx));
    _wake();
  }

  void _move(PointerMoveEvent event) {
    if (event.pointer != _finger) return;
    final Offset moved = event.localPosition - _landed;
    if (!_dragging) {
      // Off up or down: the finger is scrolling the page.
      if (moved.dy.abs() > kTouchSlop && moved.dy.abs() > moved.dx.abs()) {
        _letGo();
        return;
      }
      if (moved.dx.abs() < _slop) return;
      _dragging = true;
    }
    if (_still) return;
    _pill.follow(
      _under(event.localPosition.dx),
      tug: _layout!.tugOf(moved.dx),
    );
    _wake();
  }

  void _lift(PointerUpEvent event) {
    if (event.pointer != _finger) return;
    _finger = null;
    _choose(_layout!.tabAt(event.localPosition.dx));
  }

  /// Back to the tab it was on.
  void _letGo() {
    _finger = null;
    _settleOn(widget.selectedIndex);
  }

  static const double _slop = 4;

  /// Where the pill goes for a finger at [x]. Past an end tab it holds back
  /// more and more.
  double _under(double x) {
    final _Layout layout = _layout!;
    final double on = x.clamp(
      layout.middleOf(0),
      layout.middleOf(widget.tabs.length - 1),
    );
    final double most = math.min(12.2 * layout.unit, _room);
    final double past = (x - on).abs();
    if (past == 0 || most <= 0) return on;
    return on + (x - on).sign * most * (1 - 1 / (past * 2 / most + 1));
  }

  double _roomBeside() {
    final _Layout layout = _layout!;
    final RenderBox box = context.findRenderObject()! as RenderBox;
    final double left = box.localToGlobal(Offset.zero).dx;
    final double right =
        MediaQuery.sizeOf(context).width - left - box.size.width;
    // The lens reaches this much further than its tab, and the bar is tugged.
    final double reach =
        layout.lifted.width / 2 - layout.slot / 2 + 3 * layout.unit;
    return math.max(0, math.min(left, right) - reach);
  }

  /// Lays the row out again only when something it depends on has changed.
  _Layout _layOut(double width) {
    final look = _Look(
      width: width,
      textScale: MediaQuery.textScalerOf(context).scale(14) / 14,
      pixelRatio: MediaQuery.devicePixelRatioOf(context),
      brightness: Theme.of(context).brightness,
    );
    final _Layout? old = _layout;
    if (old != null && old.look == look && listEquals(old.tabs, widget.tabs)) {
      return old;
    }
    final layout = _Layout(widget.tabs, look);
    _layout = layout;
    old?.dispose();
    _words?.dispose();
    _words = null;
    _pill
      ..unit = layout.unit
      ..goTo(layout.middleOf(widget.selectedIndex))
      ..rest();
    unawaited(_drawWords(layout));
    return layout;
  }

  Future<void> _drawWords(_Layout layout) async {
    final ui.Image? words = await layout.picture();
    if (words == null) return;
    if (!mounted || _layout != layout) {
      words.dispose();
      return;
    }
    setState(() => _words = words);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final _Layout layout = _layOut(box.maxWidth);
      return SizedBox(
        height: layout.height,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                // The lens answers the finger as it lands. A gesture would
                // first wait to see whether the page is being scrolled.
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: _land,
                  onPointerMove: _move,
                  onPointerUp: _lift,
                  onPointerCancel: (event) {
                    if (event.pointer == _finger) _letGo();
                  },
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    excludeFromSemantics: true,
                    // Only so that nothing around the row, such as a page that
                    // swipes, takes the drag as its own.
                    onHorizontalDragStart: (_) {},
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: _RowPainter(
                          layout: layout,
                          pill: _pill,
                          shader: _words == null ? null : _shader,
                          words: _words,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            for (final (index, tab) in widget.tabs.indexed)
              Positioned(
                left: layout.slot * index,
                width: layout.slot,
                top: 0,
                bottom: 0,
                child: Semantics(
                  container: true,
                  button: true,
                  selected: index == widget.selectedIndex,
                  label: tab.name,
                  onTap: () => _choose(index),
                  child: const SizedBox.expand(),
                ),
              ),
          ],
        ),
      );
    },
  );
}

/// A damped spring: how hard it pulls, and how much it is held back.
typedef _Spring = ({double pull, double drag});

/// Where the pill is, how far it is lifted, and how it gives.
///
/// Every number was fitted, at 60 frames a second, to the control in the
/// recording this row is made after. Its bar was 36 points high, which is what
/// [unit] scales from.
class _PillMotion extends ChangeNotifier {
  /// To a finger that lands away from it.
  static const _Spring _reach = (pull: 224, drag: 26.1);

  /// With a finger that moves.
  static const _Spring _follow = (pull: 1104, drag: 68.1);

  /// To its tab, once let go.
  static const _Spring _settle = (pull: 103, drag: 14.6);

  /// Into a lens and back.
  static const _Spring _lifting = (pull: 600, drag: 49);

  /// The bar, let go after a tug.
  static const _Spring _tugBack = (pull: 248, drag: 30);

  /// The speed, smoothed, and the jelly that answers changes in it.
  static const _Spring _sensing = (pull: 297.6, drag: 25.1);
  static const _Spring _jelly = (pull: 134.6, drag: 14.1);
  static const double _give = 4.38e-5;

  /// The most it is drawn out or squashed, as a share.
  static const double _mostGive = 0.2;

  /// How far it is lifted before it may come down again, and for how long it
  /// stays up once let go.
  static const double _lifted = 0.983;
  static const double _linger = 0.05;

  static const double _step = 1 / 480;

  double unit = 1;

  _Spring _by = _settle;
  double _middle = 0, _speed = 0, _target = 0;
  double _up = 0, _upSpeed = 0;
  double _tug = 0, _tugSpeed = 0, _tugged = 0;
  double _sensed = 0, _sensedSpeed = 0;
  double _stretch = 0, _stretching = 0;
  bool _held = false, _raised = false;
  double _sinceLetGo = 0;
  double _spare = 0;

  /// The middle of the pill, with the bar's tug.
  double get middle => _middle + _tug;

  /// From 0, a coloured pill, to 1, a clear lens.
  double get up => _up.clamp(0, 1);

  /// How far the bar is pulled along.
  double get tug => _tug;

  /// How much longer it is than at rest, as a share. Under 0, shorter.
  double get stretch {
    final double share = (_stretch / _mostGive).abs();
    return _stretch / math.pow(1 + math.pow(share, 4), 0.25);
  }

  void hold(double target) {
    _held = _raised = true;
    _by = _reach;
    _target = target;
    _tugged = 0;
  }

  void follow(double target, {required double tug}) {
    _by = _follow;
    _target = target;
    _tugged = tug;
  }

  /// Sends it to rest at [target]. Returns whether it has anywhere to go.
  bool goTo(double target) {
    final bool wasHeld = _held;
    _held = false;
    _sinceLetGo = 0;
    if (!wasHeld && target == _target) return false;
    if (!wasHeld) {
      // Sent there by something other than a finger, it lifts on the way too.
      _raised = true;
      _by = _reach;
    } else if (_by != _reach) {
      _by = _settle;
    }
    // After a tap it keeps up its run until the lens comes down.
    _target = target;
    _tugged = 0;
    return true;
  }

  void rest() {
    _middle = _target;
    _by = _settle;
    _speed = _up = _upSpeed = _tug = _tugSpeed = _tugged = 0;
    _sensed = _sensedSpeed = _stretch = _stretching = _spare = 0;
    _held = _raised = false;
    notifyListeners();
  }

  /// Returns whether it has come to rest.
  bool advance(double seconds) {
    // After a long hitch it carries on from where it was.
    _spare += math.min(seconds, 0.1);
    while (_spare >= _step) {
      _spare -= _step;
      _advance();
    }
    final bool rested =
        !_held &&
        !_raised &&
        (_target - _middle).abs() < 0.05 &&
        _speed.abs() < 0.5 &&
        _up.abs() < 0.001 &&
        _upSpeed.abs() < 0.01 &&
        _tug.abs() < 0.02 &&
        _tugSpeed.abs() < 0.2 &&
        _stretch.abs() < 0.001 &&
        _stretching.abs() < 0.01 &&
        _sensed.abs() < 1;
    if (rested) {
      rest();
    } else {
      notifyListeners();
    }
    return rested;
  }

  void _advance() {
    if (!_held && _raised) {
      _sinceLetGo += _step;
      if (_up >= _lifted && _sinceLetGo >= _linger) {
        _raised = false;
        _by = _settle;
      }
    }
    _speed += (_by.pull * (_target - _middle) - _by.drag * _speed) * _step;
    _middle += _speed * _step;

    _upSpeed +=
        (_lifting.pull * ((_raised ? 1 : 0) - _up) - _lifting.drag * _upSpeed) *
        _step;
    _up += _upSpeed * _step;

    if (_held) {
      _tug = _tugged;
      _tugSpeed = 0;
    } else {
      _tugSpeed += (-_tugBack.pull * _tug - _tugBack.drag * _tugSpeed) * _step;
      _tug += _tugSpeed * _step;
    }

    _sensedSpeed +=
        (_sensing.pull * (_speed / unit - _sensed) -
            _sensing.drag * _sensedSpeed) *
        _step;
    _sensed += _sensedSpeed * _step;
    // It answers a change of speed, so it stretches as it sets off and squashes
    // as it stops, and at a steady speed it is itself again.
    final double push = _jelly.pull * _give * _sensed.abs();
    final double change = _stretching + push;
    _stretching += (-_jelly.pull * _stretch - _jelly.drag * change) * _step;
    _stretch += change * _step;
  }
}

/// All that the row's looks depend on.
@immutable
class _Look {
  const _Look({
    required this.width,
    required this.textScale,
    required this.pixelRatio,
    required this.brightness,
  });

  final double width;
  final double textScale;
  final double pixelRatio;
  final Brightness brightness;

  bool get dark => brightness == Brightness.dark;

  Color get bar => dark ? const Color(0x1FFFFFFF) : const Color(0x0F1B2333);
  Color get edge => GlassButtons.edge(brightness);

  /// The app's blue, on the pill and on the word it carries.
  Color get pill =>
      AppTheme.primaryBlue.withValues(alpha: dark ? 0.42 : 0.16);
  Color get chosen => GlassButtons.accent(brightness);
  Color get plain => GlassButtons.plain(brightness);

  @override
  bool operator ==(Object other) =>
      other is _Look &&
      other.width == width &&
      other.textScale == textScale &&
      other.pixelRatio == pixelRatio &&
      other.brightness == brightness;

  @override
  int get hashCode => Object.hash(width, textScale, pixelRatio, brightness);
}

/// Where everything in the row goes. Its tabs share the width equally.
class _Layout {
  _Layout(this.tabs, this.look) {
    slot = look.width / tabs.length;
    double longest = 0;
    for (final tab in tabs) {
      final TextPainter word = _word(tab.label, 100, FontWeight.w600);
      longest = math.max(longest, word.width / 100);
      word.dispose();
    }
    font = math.min(14 * look.textScale, slot / (longest + 0.7));
    // 13 points of text in a bar of 36.
    barHeight = math.max(36, font * 36 / 13);
    unit = barHeight / 36;
    height = math.max(barHeight, kMinInteractiveDimension);
    bar = Rect.fromLTWH(0, (height - barHeight) / 2, look.width, barHeight);
    resting = Size(slot - 4 * unit, barHeight - 4 * unit);
    lifted = Size(resting.width + 29 * unit, resting.height + 19.1 * unit);
    _plain = [for (final tab in tabs) _word(tab.label, font, FontWeight.w400)];
    _chosen = [for (final tab in tabs) _word(tab.label, font, FontWeight.w600)];
  }

  final List<LiquidTab> tabs;
  final _Look look;

  late final double slot, font, barHeight, height;

  /// A point of the original.
  late final double unit;
  late final Rect bar;

  /// The pill on a tab, and lifted into a lens.
  late final Size resting, lifted;
  late final List<TextPainter> _plain, _chosen;

  double middleOf(int index) => slot * (index + 0.5);

  int tabAt(double x) => (x / slot).floor().clamp(0, tabs.length - 1);

  /// How far the bar gives to a finger this far from where it landed.
  double tugOf(double moved) =>
      moved.sign *
      2 *
      unit *
      Curves.easeOut.transform(math.min(1, moved.abs() / look.width));

  static TextPainter _word(String label, double size, FontWeight weight) =>
      TextPainter(
        text: TextSpan(
          text: label,
          style: TextStyle(
            fontFamily: AppTheme.fontFamily,
            fontSize: size,
            fontWeight: weight,
            height: 1.2,
            color: Colors.white,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();

  void paintWords(Canvas canvas, Color color, {required bool chosen}) {
    canvas.saveLayer(
      bar,
      Paint()..colorFilter = ColorFilter.mode(color, BlendMode.srcIn),
    );
    _paintWords(canvas, chosen ? _chosen : _plain);
    canvas.restore();
  }

  void _paintWords(Canvas canvas, List<TextPainter> words) {
    for (final (index, word) in words.indexed) {
      word.paint(
        canvas,
        Offset(
          middleOf(index) - word.width / 2,
          bar.center.dy - word.height / 2,
        ),
      );
    }
  }

  /// The words in red, and as they are under the pill in green. Twice as fine as
  /// the screen, so they stay sharp wherever the row falls between pixels.
  ///
  /// It goes by way of its bytes because OpenGL phones hand a shader an image
  /// drawn on the GPU upside down.
  Future<ui.Image?> picture() async {
    final double scale = look.pixelRatio * 2;
    final int width = (bar.width * scale).round();
    final int height = (bar.height * scale).round();
    if (width < 1 || height < 1) return null;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)
      ..drawColor(Colors.black, BlendMode.src)
      ..scale(width / bar.width, height / bar.height)
      ..translate(-bar.left, -bar.top);
    for (final (color, words) in [
      (const Color(0xFFFF0000), _plain),
      (const Color(0xFF00FF00), _chosen),
    ]) {
      canvas.saveLayer(
        bar,
        Paint()
          ..blendMode = BlendMode.plus
          ..colorFilter = ColorFilter.mode(color, BlendMode.srcIn),
      );
      _paintWords(canvas, words);
      canvas.restore();
    }
    final ui.Picture picture = recorder.endRecording();
    ui.Image? drawn;
    try {
      drawn = await picture.toImage(width, height);
      final ByteData? bytes = await drawn.toByteData();
      if (bytes == null) return null;
      final Completer<ui.Image> done = Completer();
      ui.decodeImageFromPixels(
        bytes.buffer.asUint8List(),
        width,
        height,
        ui.PixelFormat.rgba8888,
        done.complete,
      );
      return await done.future;
    } catch (error) {
      debugPrint('Tab words unavailable: $error');
      return null;
    } finally {
      drawn?.dispose();
      picture.dispose();
    }
  }

  void dispose() {
    for (final TextPainter word in [..._plain, ..._chosen]) {
      word.dispose();
    }
  }
}

class _RowPainter extends CustomPainter {
  _RowPainter({
    required this.layout,
    required this.pill,
    required this.shader,
    required this.words,
  }) : super(repaint: pill);

  final _Layout layout;
  final _PillMotion pill;

  /// Null where it cannot run.
  final ui.FragmentShader? shader;
  final ui.Image? words;

  /// How much more it gives in height than in length.
  static const double _heightGive = 1.21;

  /// Room round the lens for its shadow.
  static const double _shadow = 20;

  @override
  void paint(Canvas canvas, Size size) {
    final Size at = Size.lerp(layout.resting, layout.lifted, pill.up)!;
    final Rect lens = Rect.fromCenter(
      center: Offset(pill.middle, layout.bar.center.dy),
      width: at.width * (1 + pill.stretch),
      height: at.height * (1 - pill.stretch * _heightGive),
    );
    final Rect bar = layout.bar.shift(Offset(pill.tug, 0));
    final ui.FragmentShader? shader = this.shader;
    final ui.Image? words = this.words;
    if (shader == null || words == null) {
      _paintFlat(canvas, lens);
      return;
    }
    final _Look look = layout.look;
    int next = 0;
    void set(double a, double b, double c, double d) {
      shader
        ..setFloat(next++, a)
        ..setFloat(next++, b)
        ..setFloat(next++, c)
        ..setFloat(next++, d);
    }

    void setBox(Rect box) =>
        set(box.center.dx, box.center.dy, box.width / 2, box.height / 2);
    void setColor(Color color) => set(color.r, color.g, color.b, color.a);

    setBox(bar);
    setBox(lens);
    set(pill.up, 1 / look.pixelRatio, look.dark ? 1 : 0, layout.unit);
    set(bar.left, bar.top, bar.width, bar.height);
    setColor(look.bar);
    setColor(look.edge);
    setColor(look.pill);
    setColor(look.plain);
    setColor(look.chosen);
    shader.setImageSampler(0, words, filterQuality: FilterQuality.low);
    canvas.drawRect(
      bar
          .inflate(1)
          .expandToInclude(
            pill.up > 0 ? lens.inflate(_shadow * layout.unit) : lens.inflate(1),
          ),
      Paint()..shader = shader,
    );
  }

  static RRect _shape(Rect box) =>
      RRect.fromRectAndRadius(box, Radius.circular(box.shortestSide / 2));

  /// The same shapes without the bending.
  void _paintFlat(Canvas canvas, Rect lens) {
    final _Look look = layout.look;
    final RRect bar = _shape(layout.bar);
    final RRect glass = _shape(lens);
    canvas
      ..save()
      ..translate(pill.tug, 0)
      ..drawRRect(bar, Paint()..color = look.bar)
      ..drawRRect(
        bar.deflate(0.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..color = look.edge,
      );
    final RRect over = glass.shift(Offset(-pill.tug, 0));
    canvas
      ..drawRRect(
        over,
        Paint()..color = look.pill.withValues(alpha: look.pill.a * (1 - pill.up)),
      )
      ..drawRRect(
        over.deflate(0.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..color = look.edge.withValues(alpha: look.edge.a * pill.up),
      )
      ..save()
      ..clipPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(layout.bar.inflate(lens.height))
          ..addRRect(over),
      );
    layout.paintWords(canvas, look.plain, chosen: false);
    canvas
      ..restore()
      ..clipRRect(over);
    layout.paintWords(canvas, look.chosen, chosen: true);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RowPainter old) =>
      old.layout != layout || old.shader != shader || old.words != words;
}
