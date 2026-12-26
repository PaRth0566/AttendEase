import 'dart:math' as math;
import 'dart:ui' show Offset, Rect, lerpDouble;

/// The movement of a `GlassMenuPicker`: a button that melts into a drop, and a drop
/// that swells into a menu.
///
/// A port of `GlassMotion`, `GlassSpring` and `GlassJelly` from
/// rit3zh/expo-glass-custom-menu (MIT, see `shaders/clear_glass.LICENSE`), whose
/// web version is the menu this one was asked to match. Lengths are in points,
/// times in seconds.
class GlassMenuMotion {
  GlassMenuMotion({
    required Rect button,
    required Rect pressedButton,
    required Rect menu,
    required this.menuRadius,
  }) : _button = button,
       _menu = menu {
    final double width = menu.width;
    _x = MenuSpring(button.center.dx);
    _y = MenuSpring(button.center.dy);
    // The drop starts as a circle, whatever the shape of the menu.
    _width = MenuSpring(width);
    _height = MenuSpring(width);
    _radius = MenuSpring(width / 2);
    _dropScale = MenuSpring.fine(_restingScale);
    _buttonX = MenuSpring(button.center.dx);
    _buttonY = MenuSpring(button.center.dy);
    // Still swollen from the finger that pressed it.
    _buttonWidth = MenuSpring(pressedButton.width);
    _buttonHeight = MenuSpring(pressedButton.height);
  }

  final double menuRadius;
  Rect _button;
  final Rect _menu;

  /// Whether it is opening or open, rather than closing.
  bool get expanded => _expanded;
  bool _expanded = false;

  double _elapsed = 0;
  bool _cornersSet = false;
  bool _neckLetGo = false;
  bool _opticsLetGo = false;
  bool _dropKickOver = false;
  bool _buttonKickOver = false;

  late final MenuSpring _x, _y, _width, _height, _radius, _dropScale;
  late final MenuSpring _buttonX, _buttonY, _buttonWidth, _buttonHeight;
  final MenuSpring _buttonScale = MenuSpring.fine(1);
  final MenuSpring _dropKick = MenuSpring(0);
  final MenuSpring _buttonKick = MenuSpring(0);
  final MenuSpring _content = MenuSpring.fine(0);
  final MenuSpring _rows = MenuSpring.fine(0);
  final MenuSpring _words = MenuSpring.fine(1);
  final MenuSpring _lens = MenuSpring.fine(1);
  final MenuSpring _haze = MenuSpring.fine(0);
  final MenuSpring _neck = MenuSpring(0);

  late final List<MenuSpring> _springs = [
    _x, _y, _width, _height, _radius, _dropScale, //
    _buttonX, _buttonY, _buttonWidth, _buttonHeight, _buttonScale,
    _dropKick, _buttonKick, _content, _rows, _words, _lens, _haze, _neck,
  ];

  // ── What to draw ──────────────────────────────────────────

  /// The drop, which ends as the menu.
  Rect get drop {
    final double scale = math.max(_dropScale.value, 0.001);
    return Rect.fromCenter(
      center: Offset(_x.value, _y.value + _dropKick.value * scale),
      width: math.max(_width.value * scale, 1),
      height: math.max(_height.value * scale, 1),
    );
  }

  double get dropRadius => math.max(_radius.value * _dropScale.value, 0);

  /// What is left of the button.
  Rect get button {
    final double scale = math.max(_buttonScale.value, 0.01);
    return Rect.fromCenter(
      center: Offset(
        _buttonX.value,
        _buttonY.value + _buttonKick.value * scale,
      ),
      width: math.max(_buttonWidth.value * scale, 1),
      height: math.max(_buttonHeight.value * scale, 1),
    );
  }

  /// How far the two reach for each other.
  double get neck => math.max(_neck.value, 0);

  /// 0 for the glass of the button, 1 for that of the menu.
  ///
  /// The rows are gone long before the menu is back in the button. Its glass
  /// goes by its size, or the page would come through it on the way.
  double get progress => math.max(_content.value, _grown).clamp(0, 1);

  double get _grown =>
      (_dropScale.value - _restingScale) / math.max(1 - _restingScale, 0.001);

  /// How nearly there is only the button, 1 for nothing else. Then it can be
  /// painted as it is on the page, and the change cannot be seen.
  double get plainButton {
    final Rect shell = button;
    final Rect inner = drop;
    final double out = [
      0.0,
      shell.left - inner.left,
      shell.top - inner.top,
      inner.right - shell.right,
      inner.bottom - shell.bottom,
    ].reduce(math.max);
    return math.min(
      ((wordsOpacity - 0.82) / 0.15).clamp(0, 1),
      math.min(1 - (out / 4).clamp(0, 1), 1 - ((neck - 1.5) / 6).clamp(0, 1)),
    );
  }

  double get rowsOpacity => _rows.value.clamp(0, 1);
  double get rowsBlur => _rowsBlur * (1 - rowsOpacity);
  double get wordsOpacity => _words.value.clamp(0, 1);
  double get wordsBlur => _wordsBlur * (1 - wordsOpacity);

  /// Over the words and the rows both, half way across.
  double get haze => _hazeBlur * math.max(_haze.value, 0);
  double get zoom {
    final double tall = ((_menu.height - 215) / 305).clamp(0, 1);
    return 1 + (lerpDouble(1.65, 1.2, tall)! - 1) * _haze.value;
  }

  /// How deep into the drop its edge bends what is on it.
  double get lensDepth =>
      75 * _lens.value.clamp(0, 1) * math.min(drop.size.shortestSide / 250, 1);

  // ── Timing ────────────────────────────────────────────────

  /// How fast all of it goes. A little slower than the menu it was modelled on,
  /// so that the eye can follow the drop.
  static const double pace = 0.87;

  static const double _speed = 0.7;
  static const double _rowsBlur = 18;
  static const double _wordsBlur = 4;
  static const double _hazeBlur = 6;
  static const double _neckReach = 20;

  /// How small the button gets inside the drop, and how much narrower the menu
  /// is than a circle as it is drawn back.
  static const double _buttonShrink = 0.25;
  static const double _closePinch = 0.84;

  static const double _cornersAt = 0.1 * _speed;
  static const double _neckOpensUntil = 0.3 * _speed;
  static const double _neckClosesUntil = 0.1 * _speed;
  static const double _opticsOpenUntil = 0.12 * _speed;
  static const double _opticsCloseUntil = 0.1 * _speed;
  static const double _dropKickUntil = 0.1 * _speed;
  static const double _buttonKickUntil = 0.15 * _speed;

  static final MenuSpringSpec _collapse = MenuSpringSpec(1, 0.3 * _speed);
  static final MenuSpringSpec _eject = MenuSpringSpec(0.8, 0.34);
  static final MenuSpringSpec _absorb = MenuSpringSpec(0.84, 0.36);
  static final MenuSpringSpec _kick = MenuSpringSpec(1, 0.2 * _speed);
  static final MenuSpringSpec _hazeIn = MenuSpringSpec(1, 0.3 * _speed);
  static final MenuSpringSpec _hazeOut = MenuSpringSpec(0.8, 0.45 * _speed);
  static final MenuSpringSpec _lensOn = MenuSpringSpec(1, 0.2 * _speed);
  static final MenuSpringSpec _lensOffOpen = MenuSpringSpec(1, 0.6 * _speed);
  static final MenuSpringSpec _lensOffClosed = MenuSpringSpec(1, 0.4 * _speed);
  static final MenuSpringSpec _rowsIn = MenuSpringSpec(1, 0.3);
  static final MenuSpringSpec _rowsOut = MenuSpringSpec(1, 0.15);
  static final MenuSpringSpec _neckIn = MenuSpringSpec(1, 0.1 * _speed);
  static final MenuSpringSpec _neckOut = MenuSpringSpec(1, 0.6 * _speed);

  void open() {
    _start(expanded: true);
    _buttonKickOver = true;
    final double side = _button.shortestSide;
    double inside(double at, double start, double end) => end - start < side / 4
        ? (start + end) / 2
        : at.clamp(start + side / 8, end - side / 8);
    _buttonX.go(
      inside(
        lerpDouble(_button.center.dx, _menu.center.dx, 0.25)!,
        _menu.left,
        _menu.right,
      ),
      _eject,
    );
    _buttonY.go(
      inside(
        lerpDouble(_button.center.dy, _menu.center.dy, 0.25)!,
        _menu.top,
        _menu.bottom,
      ),
      _eject,
    );
    _buttonWidth.go(side, _collapse);
    _buttonHeight.go(side, _collapse);
    _buttonScale.go(_buttonShrink, _eject);
    _x.go(_menu.center.dx, _eject);
    _y.go(_menu.center.dy, _eject);
    _width.go(_menu.width, _eject);
    _height.go(_menu.height, _eject);
    // Rounder than a circle at first, which draws the drop to a point.
    _radius.go(_menu.width, _eject);
    _dropKick.go(_kickOf(-80), _kick);
    _dropScale.go(1, _eject);
    _buttonKick.go(0, _kick);
    _words.go(0, _eject);
    _content.go(1, _eject);
    _rows.go(1, _rowsIn);
    _neck.go(_neckReach, _collapse);
  }

  void close() {
    _start(expanded: false);
    _aimAtButton();
    _content.go(0, _rowsOut);
    _rows.go(0, _rowsOut);
    _words.go(1, _absorb);
    _buttonScale.go(1, _absorb);
  }

  /// The button moved, or its words changed its width, while closing into it.
  void moveButton(Rect button) {
    if (button == _button) return;
    _button = button;
    if (!_expanded) _aimAtButton();
  }

  void _start({required bool expanded}) {
    _expanded = expanded;
    _elapsed = 0;
    _cornersSet = _neckLetGo = _opticsLetGo = false;
    _dropKickOver = _buttonKickOver = false;
    _haze.go(1, _hazeIn);
    _lens.go(1, _lensOn);
  }

  void _aimAtButton() {
    _x.go(_button.center.dx, _absorb);
    _y.go(_button.center.dy, _absorb);
    _width.go(_menu.width * _closePinch, _absorb);
    _height.go(_menu.width, _absorb);
    _radius.go(_menu.width / 2, _absorb);
    _dropScale.go(_restingScale, _absorb);
    _buttonX.go(_button.center.dx, _absorb);
    _buttonY.go(_button.center.dy, _absorb);
    _buttonWidth.go(_button.width, _absorb);
    _buttonHeight.go(_button.height, _absorb);
    _dropKick.go(_dropKickOver ? 0 : _kickOf(-80), _kick);
    _buttonKick.go(_buttonKickOver ? 0 : _kickOf(40), _kick);
    _neck.go(_neckLetGo ? 0 : _neckReach, _neckLetGo ? _neckOut : _neckIn);
  }

  /// The drop is hidden in the button at this size.
  double get _restingScale =>
      math.max(_menu.width * 0.5 * _button.height / _menu.longestSide, 1) /
      _menu.width;

  /// A shove away from the button, for as far as the menu reaches from it.
  double _kickOf(double points) {
    final double tall = ((_menu.height - 60) / 140).clamp(0.5, 1);
    final double anchor = ((_button.center.dy - _menu.top) / _menu.height)
        .clamp(0, 1);
    return points * tall * (2 * anchor - 1);
  }

  /// Moves on by [seconds]. True once there is nothing left to move.
  bool advance(double seconds) {
    double left = math.max(seconds, 0) * pace;
    while (left > 0) {
      _keepTime();
      double next = double.infinity;
      if (_expanded && !_cornersSet) next = math.min(next, _cornersAt);
      if (!_opticsLetGo) next = math.min(next, _opticsUntil);
      if (!_neckLetGo) next = math.min(next, _neckUntil);
      if (!_expanded && !_dropKickOver) next = math.min(next, _dropKickUntil);
      if (!_expanded && !_buttonKickOver) {
        next = math.min(next, _buttonKickUntil);
      }
      final double step = math.min(left, math.max(next - _elapsed, 1e-6));
      for (final spring in _springs) {
        spring.advance(step);
      }
      _elapsed += step;
      left -= step;
    }
    _keepTime();
    if (!_expanded && _isBackInButton) {
      for (final spring in _springs) {
        spring.finish();
      }
      return true;
    }
    return (!_expanded || _neckLetGo) &&
        _springs.every((spring) => spring.isSettled);
  }

  double get _opticsUntil => _expanded ? _opticsOpenUntil : _opticsCloseUntil;
  double get _neckUntil => _expanded ? _neckOpensUntil : _neckClosesUntil;

  /// Lets go of whatever was only held for a while.
  void _keepTime() {
    final double now = _elapsed + 1e-6;
    if (!_opticsLetGo && now >= _opticsUntil) {
      _opticsLetGo = true;
      _haze.go(0, _hazeOut);
      _lens.go(0, _expanded ? _lensOffOpen : _lensOffClosed);
    }
    if (!_neckLetGo && now >= _neckUntil) {
      _neckLetGo = true;
      _neck.go(0, _neckOut);
    }
    if (_expanded) {
      if (!_cornersSet && now >= _cornersAt) {
        _cornersSet = true;
        _radius.go(math.min(menuRadius, _menu.shortestSide / 2), _eject);
        _dropKick.go(0, _kick);
      }
      return;
    }
    if (!_dropKickOver && now >= _dropKickUntil) {
      _dropKickOver = true;
      _dropKick.go(0, _kick);
    }
    if (!_buttonKickOver && now >= _buttonKickUntil) {
      _buttonKickOver = true;
      _buttonKick.go(0, _kick);
    }
  }

  bool get _isBackInButton {
    const double close = 0.5;
    final Rect shell = button;
    final Rect inner = drop;
    return (shell.left - _button.left).abs() < close &&
        (shell.top - _button.top).abs() < close &&
        (shell.right - _button.right).abs() < close &&
        (shell.bottom - _button.bottom).abs() < close &&
        inner.left >= _button.left - close &&
        inner.top >= _button.top - close &&
        inner.right <= _button.right + close &&
        inner.bottom <= _button.bottom + close &&
        _content.value < 0.02 &&
        wordsOpacity > 0.98 &&
        _dropKick.value.abs() < close &&
        _buttonKick.value.abs() < close &&
        neck < close &&
        _lens.value < 0.02;
  }
}

/// How an open menu gives under a finger: it swells where it is pressed,
/// stretches after a finger that drags, and wobbles as it is let go. A light
/// follows the finger about.
class GlassMenuJelly {
  final MenuSpring _x = MenuSpring(0);
  final MenuSpring _y = MenuSpring(0);
  final MenuSpring _press = MenuSpring.fine(0);
  final MenuSpring _glow = MenuSpring.fine(0);
  final MenuSpring _lightX = MenuSpring(0);
  final MenuSpring _lightY = MenuSpring(0);

  static final MenuSpringSpec _follow = MenuSpringSpec(0.7, 0.24);
  static final MenuSpringSpec _wobble = MenuSpringSpec(0.45, 0.52);
  static final MenuSpringSpec _lightFollow = MenuSpringSpec(0.85, 0.22);
  static final MenuSpringSpec _glowIn = MenuSpringSpec(1, 0.18);
  static final MenuSpringSpec _glowOut = MenuSpringSpec(1, 0.6);
  static const double _reach = 200;
  static const double _stretch = 20;
  static const double _squash = 21;
  static const double _shift = 21;

  /// How much wider and taller it is while it is pressed.
  static const double _swell = 5;

  late final List<MenuSpring> _springs = [
    _x, _y, _press, _glow, _lightX, _lightY, //
  ];

  bool get isSettled => _springs.every((spring) => spring.isSettled);

  /// 0 at rest, 1 pressed. It passes both on the way.
  double get press => _press.value;
  double get glow => _glow.value.clamp(0, 1);
  Offset get light => Offset(_lightX.value, _lightY.value);

  /// How far it is pulled sideways, -1 to 1.
  double get lean => _tanh(_x.value / 90);

  void hold(Offset at) {
    if (_glow.value < 0.02) {
      _lightX.jumpTo(at.dx);
      _lightY.jumpTo(at.dy);
    }
    _press.go(1, _wobble);
    _glow.go(1, _glowIn);
    _moveLight(at);
  }

  void _moveLight(Offset to) {
    _lightX.go(to.dx, _lightFollow);
    _lightY.go(to.dy, _lightFollow);
  }

  void pull(Offset by, {required Offset at}) {
    _x.go(by.dx, _follow);
    _y.go(by.dy, _follow);
    _moveLight(at);
  }

  void letGo() {
    _x.go(0, _wobble);
    _y.go(0, _wobble);
    _press.go(0, _wobble);
    _glow.go(0, _glowOut);
  }

  void advance(double seconds) {
    for (final spring in _springs) {
      spring.advance(seconds);
    }
  }

  /// [rect] as it is pulled. [away] points from the button into the menu.
  Rect shape(Rect rect, Offset away) {
    final double pullX = _tanh(_x.value * away.dx / _reach);
    final double pullY = _tanh(_y.value * away.dy / _reach);
    final double swell = _swell * _press.value;
    return Rect.fromCenter(
      center:
          rect.center +
          Offset(_tanh(_x.value / _reach), _tanh(_y.value / _reach)) * _shift,
      width: rect.width + swell + _stretch * pullX - _squash * pullY,
      height: rect.height + swell + _stretch * pullY - _squash * pullX,
    );
  }

  static double _tanh(double x) {
    final double e = math.exp(2 * x);
    return (e - 1) / (e + 1);
  }
}

/// A spring told by how much it bounces and how long one swing takes.
class MenuSpringSpec {
  MenuSpringSpec(this.damping, double response)
    : omega = 2 * math.pi / response;

  /// 1 comes to rest without passing its target.
  final double damping;
  final double omega;
  late final double alpha = damping * omega;
  late final double frequency = omega * math.sqrt(1 - damping * damping);
}

/// A value on a spring that can be given a new target, and a new feel, on the
/// way.
class MenuSpring {
  MenuSpring(this.value, {double close = 0.2, double slow = 3})
    : _close = close,
      _slow = slow,
      _target = value;

  /// For a value from 0 to 1.
  MenuSpring.fine(double value) : this(value, close: 0.001, slow: 0.01);

  final double _close;
  final double _slow;
  double value;
  double _velocity = 0;
  double _target;
  MenuSpringSpec _spec = MenuSpringSpec(1, 0.3);

  double get target => _target;

  bool get isSettled =>
      (value - _target).abs() < _close && _velocity.abs() < _slow;

  void go(double target, MenuSpringSpec spec) {
    _target = target;
    _spec = spec;
  }

  void jumpTo(double to) {
    value = _target = to;
    _velocity = 0;
  }

  void finish() => jumpTo(_target);

  void advance(double seconds) {
    final double away = value - _target;
    final double alpha = _spec.alpha;
    final double decay = math.exp(-alpha * seconds);
    if (_spec.damping >= 0.9999) {
      final double c = _velocity + _spec.omega * away;
      value = _target + decay * (away + c * seconds);
      _velocity = decay * (_velocity - _spec.omega * c * seconds);
    } else {
      final double f = _spec.frequency;
      final double cos = math.cos(f * seconds);
      final double sin = math.sin(f * seconds);
      final double c = (_velocity + alpha * away) / f;
      value = _target + decay * (away * cos + c * sin);
      _velocity =
          decay *
          (-alpha * (away * cos + c * sin) + f * (-away * sin + c * cos));
    }
    if (isSettled) finish();
  }
}
