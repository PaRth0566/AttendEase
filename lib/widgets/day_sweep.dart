import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';

import '../theme/app_dimens.dart';
import '../theme/glass_button.dart';

/// One piece of a day in a [DaySweep].
sealed class SweepItem {
  const SweepItem({this.key});

  final Key? key;
}

/// A card. Its [surface] stretches with speed, and its words only grow a
/// little: stretched along with it, they are hard to read.
class SweepCard extends SweepItem {
  const SweepCard({super.key, required this.surface, required this.child});

  /// The empty card, drawn as large as [child].
  final Widget surface;
  final Widget child;
}

/// All there is on a day without records: a drop of glass, which rolls in, and
/// what there is to say under it.
class SweepDrop extends SweepItem {
  const SweepDrop({super.key, required this.icon, required this.message});

  final DropIcon icon;
  final String message;
}

/// What a [SweepDrop] holds.
enum DropIcon { calendar, sofa }

/// The cards of the open day. Open another, and they slide out as its own slide
/// in from the side that day is on: a later one from the right, an earlier one
/// from the left. They stretch with speed and settle like jelly.
///
/// It only moves what is already drawn, so a frame of it costs next to nothing.
class DaySweep extends StatefulWidget {
  const DaySweep({
    super.key,
    required this.day,
    required this.items,
    this.padding = EdgeInsets.zero,
  });

  /// Null while there is no day to open.
  final DateTime? day;

  /// Null while the day is loading. The last one leaves at once, and this one
  /// comes in as soon as it is there.
  final List<SweepItem>? items;

  final EdgeInsets padding;

  /// How tall a day without cards is, and one that is loading.
  static const double emptyHeight = 320;

  @override
  State<DaySweep> createState() => _DaySweepState();
}

class _DaySweepState extends State<DaySweep>
    with SingleTickerProviderStateMixin {
  /// More than this many days on their way out are only a blur of cards.
  static const int _mostLeaving = 2;

  late final Ticker _ticker;

  /// Seconds that days have been moving for. Every flight is timed by it.
  final ValueNotifier<double> _clock = ValueNotifier(0);
  double _startedAt = 0;

  /// The open day last, after the ones still on their way out.
  final List<_Day> _days = [];
  _Day? _open;
  int _nextId = 0;

  /// 1 for a later day, which comes from the right, and -1 for an earlier one.
  int _side = 1;
  double _screen = 0;
  double _width = 0;

  bool get _still =>
      MediaQuery.disableAnimationsOf(context) ||
      // Off screen nothing moves, and it would only start once it is seen.
      !TickerMode.getValuesNotifier(context).value.enabled;

  /// From the middle to just off the screen.
  double get _away => (_screen + _width) / 2 + 20;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _screen = MediaQuery.sizeOf(context).width;
    if (_days.isEmpty && widget.items != null) {
      _show(widget.items!, still: true);
    }
  }

  @override
  void didUpdateWidget(DaySweep old) {
    super.didUpdateWidget(old);
    final DateTime? from = old.day, to = widget.day;
    final bool turned = from != to;
    if (turned && from != null && to != null) _side = to.isAfter(from) ? 1 : -1;
    final List<SweepItem>? items = widget.items;
    if (turned || items == null) _leave();
    if (items == null) return;
    if (_open case final _Day open) {
      // The same day read again: what changed is swapped where it stands.
      open.items = items;
    } else {
      _show(items, still: _still);
    }
  }

  void _show(List<SweepItem> items, {required bool still}) {
    final day = _Day(_nextId++, items);
    if (!still) {
      final double now = _clock.value;
      day.flights = [
        for (var i = 0; i < items.length; i++)
          _Flight.into(_side * (_away + i * 26), now + 0.05 + i * 0.036),
      ];
    }
    _days.add(_open = day);
    _run();
  }

  void _leave() {
    final _Day? day = _open;
    _open = null;
    if (day == null) return;
    if (_still) {
      _days.remove(day);
      return;
    }
    final double now = _clock.value;
    day.leaving = true;
    day.flights = [
      for (var i = 0; i < day.items.length; i++)
        day.flightOf(i)?.waits(now) ?? false
            // Not on the screen yet, so it does not have to cross it.
            ? null
            : _Flight.outOf(
                day.flightOf(i),
                now,
                to: -_side * (_away + 20),
                after: i * 0.022,
              ),
    ];
    final leaving = _days.where((day) => day.leaving).toList();
    for (final old in leaving.take(
      math.max(0, leaving.length - _mostLeaving),
    )) {
      _days.remove(old);
    }
    _run();
  }

  void _run() {
    if (_ticker.isActive || !_days.any((day) => day.flights.isNotEmpty)) return;
    _startedAt = _clock.value;
    _ticker.start();
  }

  void _tick(Duration elapsed) {
    final double now =
        _startedAt + elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    final gone = _days
        .where((day) => day.leaving && day.isGone(now, _away))
        .toList();
    if (gone.isNotEmpty) setState(() => gone.forEach(_days.remove));
    final _Day? open = _open;
    if (open != null && open.isDone(now)) open.flights = const [];
    _clock.value = now;
    if (_days.every((day) => day.flights.isEmpty)) _ticker.stop();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      _width = box.maxWidth;
      return Stack(
        clipBehavior: Clip.none,
        children: [
          if (_open == null) const _Waiting(),
          for (final day in _days)
            if (day.leaving)
              Positioned(
                key: ValueKey(day.id),
                left: 0,
                right: 0,
                top: 0,
                child: IgnorePointer(
                  child: ExcludeSemantics(child: _pieces(day)),
                ),
              )
            else
              KeyedSubtree(key: ValueKey(day.id), child: _pieces(day)),
        ],
      );
    },
  );

  Widget _pieces(_Day day) => Padding(
    padding: day.items.every((item) => item is SweepCard)
        ? widget.padding
        : EdgeInsets.zero,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppDimens.space10,
      children: [
        for (final (index, item) in day.items.indexed)
          _Piece(
            key: item.key ?? ValueKey(index),
            item: item,
            clock: _clock,
            flight: () => day.flightOf(index),
            gone: day.leaving,
          ),
      ],
    ),
  );
}

/// One day's pieces, and the flight that each of them is on.
class _Day {
  _Day(this.id, this.items);

  final int id;
  List<SweepItem> items;
  bool leaving = false;

  /// Empty once they all lie still.
  List<_Flight?> flights = const [];

  _Flight? flightOf(int index) =>
      index < flights.length ? flights[index] : null;

  bool isDone(double now) =>
      flights.every((flight) => flight == null || flight.isDone(now));

  bool isGone(double now, double away) =>
      flights.every((flight) => flight == null || flight.at(now).abs() >= away);
}

/// Where a piece is on its way in or out, as points from its place.
class _Flight {
  _Flight(this._spring, this._start);

  /// Softly sprung, so it runs a little past its place and comes back.
  factory _Flight.into(double from, double start) =>
      _Flight(SpringSimulation(_in, from, 0, 0), start);

  /// From wherever [last] had got it to, and as fast as it was going.
  factory _Flight.outOf(
    _Flight? last,
    double now, {
    required double to,
    required double after,
  }) {
    final double from = last?.at(now) ?? 0;
    final double speed = last?.speedAt(now) ?? 0;
    // One already moving does not stop to wait its turn.
    return _Flight(
      SpringSimulation(_out, from, to, speed),
      speed.abs() > 1 ? now : now + after,
    );
  }

  static const SpringDescription _in = SpringDescription(
    mass: 1,
    stiffness: 120,
    damping: 15.5,
  );
  static const SpringDescription _out = SpringDescription(
    mass: 1,
    stiffness: 95,
    damping: 18,
  );

  final SpringSimulation _spring;
  final double _start;

  bool waits(double now) => now < _start;

  double at(double now) => _spring.x(math.max(0, now - _start));

  double speedAt(double now) => waits(now) ? 0 : _spring.dx(now - _start);

  /// How much light the glass catches: more as it sets off, and less again once
  /// it has settled.
  double wetAt(double now) {
    final double t = math.max(0, now - _start);
    final double moving = 1 - math.exp(-7 * math.min(t, _settled));
    return restingWet +
        (1 - restingWet) * moving * math.exp(-7 * math.max(0, t - _settled));
  }

  static const double restingWet = 0.35;

  /// Seconds until it lies still, and until its light has gone down too.
  static const double _settled = 1.1;
  static const double _over = _settled + 0.7;

  bool isDone(double now) => now - _start > _over;
}

class _Piece extends StatelessWidget {
  const _Piece({
    super.key,
    required this.item,
    required this.clock,
    required this.flight,
    required this.gone,
  });

  final SweepItem item;
  final ValueNotifier<double> clock;
  final _Flight? Function() flight;

  /// Whether a piece without a flight has left, rather than lying still.
  final bool gone;

  /// The most that speed draws a piece out, as a share, and how fast it would
  /// have to go to be twice as long.
  static const double _most = 0.16;
  static const double _brisk = 9000;

  @override
  Widget build(BuildContext context) {
    final SweepItem item = this.item;
    final Widget child = switch (item) {
      SweepCard() => RepaintBoundary(child: item.child),
      SweepDrop() => _DropWords(item.message),
    };
    return AnimatedBuilder(
      animation: clock,
      child: child,
      builder: (context, child) {
        final _Flight? flight = this.flight();
        final double now = clock.value;
        final double x = flight?.at(now) ?? 0;
        final double stretch = math.min(
          _most,
          (flight?.speedAt(now) ?? 0).abs() / _brisk,
        );
        return Visibility(
          visible: flight != null || !gone,
          maintainSize: true,
          maintainAnimation: true,
          maintainState: true,
          child: Transform.translate(
            offset: Offset(x, 0),
            child: switch (item) {
              SweepCard() => _card(item, stretch, child!),
              SweepDrop() => _drop(
                context,
                item,
                x,
                stretch,
                flight?.wetAt(now) ?? _Flight.restingWet,
                child!,
              ),
            },
          ),
        );
      },
    );
  }

  Widget _card(SweepCard card, double stretch, Widget child) => Stack(
    fit: StackFit.passthrough,
    clipBehavior: Clip.none,
    children: [
      Positioned.fill(child: _stretched(0.7 * stretch, stretch, card.surface)),
      Transform.scale(scale: 1 + 0.28 * stretch, child: child),
    ],
  );

  Widget _drop(
    BuildContext context,
    SweepDrop drop,
    double x,
    double stretch,
    double wet,
    Widget words,
  ) {
    const double size = _DropGlass.size;
    final Brightness brightness = Theme.of(context).brightness;
    final double grown = 1 + math.min(0.25, 1.6 * stretch);
    return SizedBox(
      height: DaySweep.emptyHeight,
      child: Stack(
        alignment: Alignment.topCenter,
        clipBehavior: Clip.none,
        children: [
          Positioned(
            top: _top,
            child: SizedBox.square(
              dimension: size,
              child: _stretched(
                1.6 * stretch,
                stretch,
                CustomPaint(
                  painter: _DropGlass(
                    brightness: brightness,
                    fill: Theme.of(context).cardColor,
                    wet: wet,
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: _top,
            child: Transform.scale(
              scale: grown,
              // About the middle of the drop, words and all.
              alignment: Alignment.topCenter,
              origin: const Offset(0, size / 2),
              child: Column(
                spacing: 14,
                children: [
                  SizedBox.square(
                    dimension: size,
                    child: Center(
                      // It rolls just as far as it goes.
                      child: Transform.rotate(
                        angle: x / (size / 2),
                        child: CustomPaint(
                          size: const Size.square(34),
                          painter: _DropIconPainter(
                            drop.icon,
                            GlassButtons.main(brightness),
                          ),
                        ),
                      ),
                    ),
                  ),
                  words,
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// From the top of the list to the drop.
  static const double _top = 32;

  /// Drawn longer and thinner in place of scaled, so its corners stay round.
  static Widget _stretched(double longer, double stretch, Widget child) =>
      CustomSingleChildLayout(
        delegate: _Stretch(1 + longer, 1 - 0.8 * stretch),
        child: child,
      );
}

class _Stretch extends SingleChildLayoutDelegate {
  const _Stretch(this.along, this.across);

  final double along;
  final double across;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.tight(
        Size(constraints.maxWidth * along, constraints.maxHeight * across),
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) =>
      Offset(size.width - childSize.width, size.height - childSize.height) / 2;

  @override
  bool shouldRelayout(_Stretch old) =>
      along != old.along || across != old.across;
}

class _DropWords extends StatelessWidget {
  const _DropWords(this.message);

  final String message;

  @override
  Widget build(BuildContext context) => Text(
    message,
    textAlign: TextAlign.center,
    style: TextStyle(
      fontSize: 15,
      height: 1.4,
      color: Theme.of(context).textTheme.bodyMedium?.color,
    ),
  );
}

/// The glass of a drop: the card's own colour, a lit line round it, and a finer
/// one just inside, which is how thick the glass is.
class _DropGlass extends CustomPainter {
  const _DropGlass({
    required this.brightness,
    required this.fill,
    required this.wet,
  });

  static const double size = 76;

  final Brightness brightness;
  final Color fill;

  /// How much light it catches. The most while it moves.
  final double wet;

  /// Light round the edge, from the right and on clockwise. It arrives at the
  /// top left, and less of it leaves again across from there.
  static const int _steps = 32;
  static final List<double> _lit = [
    for (var i = 0; i <= _steps; i++) _litAt(i / _steps * 2 * math.pi),
  ];
  static final List<double> _resting = [
    for (var i = 0; i <= _steps; i++) _restingAt(i / _steps * 2 * math.pi),
  ];

  static double _litAt(double angle) {
    final double face = -0.6 * math.cos(angle) - 0.8 * math.sin(angle);
    final double t = ((face.abs() - 0.1) / 0.9).clamp(0, 1);
    return (0.3 + 0.7 * t * t * (3 - 2 * t)) * (face < 0 ? 0.62 : 1);
  }

  static double _restingAt(double angle) {
    final double along = 0.5 + 0.25 * (math.cos(angle) + math.sin(angle));
    return along < 0.5
        ? 0.75 + (0.24 - 0.75) * along * 2
        : 0.24 + (0.5 - 0.24) * (along * 2 - 1);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final bool dark = brightness == Brightness.dark;
    final Rect rect = Offset.zero & size;
    final RRect shape = RRect.fromRectAndRadius(
      rect,
      Radius.circular(math.min(_DropGlass.size, rect.shortestSide) / 2),
    );
    if (!dark) {
      canvas.drawRRect(
        shape.shift(const Offset(0, 6)),
        Paint()
          ..color = const Color(0x131B2333)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
      );
    }
    canvas.drawRRect(shape, Paint()..color = fill);

    void line(
      double inset,
      double width,
      Color color,
      double Function(int step) alpha,
    ) => canvas.drawRRect(
      shape.deflate(inset),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..shader = SweepGradient(
          colors: [
            for (var i = 0; i <= _steps; i++)
              color.withValues(alpha: alpha(i).clamp(0, 1)),
          ],
        ).createShader(rect),
    );

    if (dark) {
      canvas.drawRRect(
        shape,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              for (final double left in const [1, 0.56, 0.25, 0.06, 0])
                Color.fromRGBO(255, 255, 255, 0.045 * left * wet),
            ],
          ).createShader(rect),
      );
      const Color white = Color(0xFFFFFFFF);
      line(3.4, 1.3, white, (i) => 0.15 * _lit[i] * _lit[i] * wet);
      line(1.9, 1.6, white, (i) => 0.1 * _lit[i] * wet);
      line(0.55, 1.1, white, (i) => 0.42 * _resting[i] + 0.72 * wet * _lit[i]);
    } else {
      const Color shade = Color(0xFF1B2333);
      line(1.6, 2.4, shade, (i) => 0.1 * (1 - 0.7 * _lit[i]) * wet);
      line(2.6, 1.5, const Color(0xFFFFFFFF), (i) => _lit[i] * wet);
      line(0.55, 1.1, shade, (i) => 0.13 + 0.2 * wet * (1 - 0.4 * _lit[i]));
    }
  }

  @override
  bool shouldRepaint(_DropGlass old) =>
      brightness != old.brightness || fill != old.fill || wet != old.wet;
}

class _DropIconPainter extends CustomPainter {
  const _DropIconPainter(this.icon, this.color);

  final DropIcon icon;
  final Color color;

  static final Path _calendar = Path()
    ..addRRect(RRect.fromLTRBR(4, 5, 20, 20, const Radius.circular(3)))
    ..moveTo(8, 3)
    ..lineTo(8, 7)
    ..moveTo(16, 3)
    ..lineTo(16, 7)
    ..moveTo(4, 10)
    ..lineTo(20, 10)
    ..moveTo(8.5, 14.5)
    ..lineTo(15.5, 14.5);

  static final Path _sofa = () {
    const three = Radius.circular(3), two = Radius.circular(2);
    return Path()
      ..moveTo(5, 11)
      ..lineTo(5, 8)
      ..arcToPoint(const Offset(8, 5), radius: three)
      ..lineTo(16, 5)
      ..arcToPoint(const Offset(19, 8), radius: three)
      ..lineTo(19, 11)
      ..moveTo(3, 12.5)
      ..arcToPoint(const Offset(7, 12.5), radius: two)
      ..lineTo(7, 15)
      ..lineTo(17, 15)
      ..lineTo(17, 12.5)
      ..arcToPoint(const Offset(21, 12.5), radius: two)
      ..lineTo(21, 17)
      ..arcToPoint(const Offset(19, 19), radius: two)
      ..lineTo(5, 19)
      ..arcToPoint(const Offset(3, 17), radius: two)
      ..close();
  }();

  @override
  void paint(Canvas canvas, Size size) => canvas
    ..scale(size.width / 24)
    ..drawPath(
      switch (icon) {
        DropIcon.calendar => _calendar,
        DropIcon.sofa => _sofa,
      },
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = color,
    );

  @override
  bool shouldRepaint(_DropIconPainter old) =>
      icon != old.icon || color != old.color;
}

/// A day is read in a few milliseconds, so this shows only if it takes long.
class _Waiting extends StatelessWidget {
  const _Waiting();

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: const Duration(milliseconds: 600),
    curve: const Interval(0.65, 1),
    builder: (context, shown, child) => Opacity(opacity: shown, child: child),
    child: SizedBox(
      height: DaySweep.emptyHeight,
      child: Center(
        child: CircularProgressIndicator(
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    ),
  );
}
