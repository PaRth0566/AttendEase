import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';

/// A line of text whose letters roll over one after another when it changes:
/// the old one blurs away as the new one comes into focus. Letters that stay
/// the same only slide to their new place.
class RollingTitle extends StatefulWidget {
  const RollingTitle({super.key, required this.words, required this.rank});

  /// Letters are matched within their own word, counted from its start. So a
  /// year keeps its digits however long the month before it is.
  final List<String> words;

  /// Which way it rolls: up to a title of a higher rank, down to a lower one.
  final int rank;

  @override
  State<RollingTitle> createState() => _RollingTitleState();
}

/// How far a letter that set off [seconds] ago has come, from 0 to 1.
double _arrived(double seconds) {
  if (seconds <= 0) return 0;
  if (seconds > 1) return 1;
  final double t = _RollingTitleState.pace * seconds;
  return 1 - (1 + t) * math.exp(-t);
}

/// A number on its way to another, picking up from the speed it already has.
class _Slide {
  _Slide(double at) : _from = SpringSimulation(_spring, at, at, 0);

  static final SpringDescription _spring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: _RollingTitleState.pace * _RollingTitleState.pace,
  );

  SpringSimulation _from;
  double _since = 0;

  double at(double now) => _from.x(now - _since);

  void to(double target, double now) {
    final double passed = now - _since;
    _from = SpringSimulation(
      _spring,
      _from.x(passed),
      target,
      _from.dx(passed),
    );
    _since = now;
  }
}

class _Letter {
  _Letter(this.letter, double x, {this.enters = double.negativeInfinity})
    : x = _Slide(x);

  final String letter;
  final _Slide x;

  /// When it sets off, in seconds on the title's clock.
  final double enters;
  double leaves = double.infinity;

  /// Where it comes in from and goes out to, in letter heights. Down is over 0.
  double enterFrom = 0;
  double leaveTo = 0;
}

class _RollingTitleState extends State<RollingTitle>
    with SingleTickerProviderStateMixin {
  /// How brisk the springs are, for the letters and for where they stand.
  static const double pace = 22;

  /// A whole change is about this long, shared out between its letters.
  static const double _spread = 0.36;

  /// Long enough for the last letter to have come to rest.
  static const double _rest = 0.42;

  late final Ticker _ticker = createTicker(_tick);

  /// Seconds on a clock that only runs while something moves.
  double _now = 0;
  double _startedAt = 0;
  double _doneAt = 0;

  /// The letters of each word, and the ones on their way out.
  List<List<_Letter>> _letters = const [];
  final List<_Letter> _leaving = [];
  _Slide _width = _Slide(0);

  TextStyle _style = const TextStyle();
  TextScaler _scaler = TextScaler.noScaling;
  TextDirection _direction = TextDirection.ltr;
  double _height = 0;
  double _restWidth = 0;
  final Map<String, TextPainter> _painters = {};

  String get _text => widget.words.join(' ');

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final TextStyle style = DefaultTextStyle.of(context).style;
    final TextScaler scaler = MediaQuery.textScalerOf(context);
    final TextDirection direction = Directionality.of(context);
    if (style == _style && scaler == _scaler && direction == _direction) return;
    final bool moved =
        _letters.isEmpty ||
        scaler != _scaler ||
        direction != _direction ||
        style.compareTo(_style) == RenderComparison.layout;
    _style = style;
    _scaler = scaler;
    _direction = direction;
    _forgetPainters();
    if (moved) _settle();
  }

  @override
  void didUpdateWidget(RollingTitle old) {
    super.didUpdateWidget(old);
    if (old.words.join(' ') == _text) return;
    if (MediaQuery.disableAnimationsOf(context)) return _settle();
    _roll(up: widget.rank > old.rank);
  }

  @override
  void dispose() {
    _ticker.dispose();
    _forgetPainters();
    super.dispose();
  }

  void _forgetPainters() {
    for (final painter in _painters.values) {
      painter.dispose();
    }
    _painters.clear();
  }

  TextPainter _painterOf(String text) => _painters[text] ??= TextPainter(
    text: TextSpan(text: text, style: _style),
    textDirection: _direction,
    textScaler: _scaler,
    maxLines: 1,
  )..layout();

  /// Where every letter of the title stands once at rest.
  List<List<double>> _measure() {
    final painter = TextPainter(
      text: TextSpan(text: _text, style: _style),
      textDirection: _direction,
      textScaler: _scaler,
      maxLines: 1,
    )..layout();
    _height = painter.height;
    _restWidth = painter.width;
    var start = 0;
    final places = <List<double>>[];
    for (final word in widget.words) {
      places.add([
        for (var i = 0; i < word.length; i++)
          painter
              .getOffsetForCaret(TextPosition(offset: start + i), Rect.zero)
              .dx,
      ]);
      start += word.length + 1;
    }
    painter.dispose();
    return places;
  }

  /// Straight to the title as it is, with nothing moving.
  void _settle() {
    final places = _measure();
    _ticker.stop();
    _leaving.clear();
    _letters = [
      for (final (w, word) in widget.words.indexed)
        [for (var i = 0; i < word.length; i++) _Letter(word[i], places[w][i])],
    ];
    _width = _Slide(_restWidth);
  }

  void _roll({required bool up}) {
    final places = _measure();
    final double from = up ? 0.42 : -0.42;

    var changes = 0;
    for (final (w, word) in widget.words.indexed) {
      for (var i = 0; i < word.length; i++) {
        final now = w < _letters.length ? _letters[w] : const <_Letter>[];
        if (i >= now.length || now[i].letter != word[i]) changes++;
      }
    }
    final double apart = (_spread / math.max(1, changes)).clamp(0.045, 0.09);

    void dismiss(_Letter letter, double at, double leaveTo) {
      // Still waiting for its turn to come in, so nobody has seen it.
      if (letter.enters >= _now) return;
      letter
        ..leaves = at
        ..leaveTo = leaveTo;
      _leaving.add(letter);
    }

    var turn = 0;
    final next = <List<_Letter>>[];
    for (final (w, word) in widget.words.indexed) {
      final before = w < _letters.length ? _letters[w] : const <_Letter>[];
      final after = <_Letter>[];
      for (var i = 0; i < word.length; i++) {
        final double x = places[w][i];
        final _Letter? old = i < before.length ? before[i] : null;
        old?.x.to(x, _now);
        if (old != null && old.letter == word[i]) {
          after.add(old);
          continue;
        }
        final double at = _now + apart * turn++;
        if (old != null) dismiss(old, at, -from);
        after.add(_Letter(word[i], x, enters: at)..enterFrom = from);
      }
      // Letters the new word is too short for go at once, where they stand.
      for (final letter in before.skip(word.length)) {
        dismiss(letter, _now, 0);
      }
      next.add(after);
    }
    for (final word in _letters.skip(widget.words.length)) {
      for (final letter in word) {
        dismiss(letter, _now, 0);
      }
    }
    _letters = next;
    _width.to(_restWidth, _now);
    _doneAt = _now + apart * turn + _rest;
    if (!_ticker.isActive) {
      _startedAt = _now;
      _ticker.start();
    }
  }

  void _tick(Duration elapsed) => setState(() {
    _now = _startedAt + elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    _leaving.removeWhere((letter) => _now - letter.leaves > _rest);
    if (_now >= _doneAt) _settle();
  });

  @override
  Widget build(BuildContext context) {
    if (!_ticker.isActive) return Text(_text, maxLines: 1, softWrap: false);
    return Semantics(
      label: _text,
      child: CustomPaint(
        size: Size(math.max(0, _width.at(_now)), _height),
        painter: _RollingPainter(this),
      ),
    );
  }
}

class _RollingPainter extends CustomPainter {
  _RollingPainter(this.title) : now = title._now;

  final _RollingTitleState title;
  final double now;

  @override
  void paint(Canvas canvas, Size size) {
    for (final letter in title._leaving) {
      _draw(canvas, letter);
    }
    for (final letter in title._letters.expand((word) => word)) {
      _draw(canvas, letter);
    }
  }

  void _draw(Canvas canvas, _Letter letter) {
    final double here = _arrived(now - letter.enters);
    final double gone = _arrived(now - letter.leaves);
    final double shown = here * (1 - gone);
    if (shown < 0.01) return;

    final TextPainter glyph = title._painterOf(letter.letter);
    final double tall = title._scaler.scale(title._style.fontSize ?? 14);
    final double unset = (1 - here) + gone;
    final double x = letter.x.at(now);
    if (unset < 0.004) return glyph.paint(canvas, Offset(x, 0));

    final double soft = tall * 0.13 * unset;
    canvas
      ..save()
      ..translate(
        x + glyph.width / 2,
        title._height / 2 +
            tall * (letter.enterFrom * (1 - here) + letter.leaveTo * gone),
      )
      ..scale(1 - 0.4 * unset.clamp(0.0, 1.0));
    final Offset corner = Offset(-glyph.width / 2, -title._height / 2);
    canvas.saveLayer(
      (corner & glyph.size).inflate(soft * 3 + 1),
      Paint()
        ..color = Color.fromRGBO(0, 0, 0, shown)
        ..imageFilter = ui.ImageFilter.blur(
          sigmaX: soft,
          sigmaY: soft,
          tileMode: TileMode.decal,
        ),
    );
    glyph.paint(canvas, corner);
    canvas
      ..restore()
      ..restore();
  }

  @override
  bool shouldRepaint(_RollingPainter old) => true;
}
