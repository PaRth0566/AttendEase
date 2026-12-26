import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';

/// A value on a spring. Unlike an [AnimationController], which starts its clock
/// again with every new simulation, it can be sent somewhere new on every frame
/// of a drag and keep moving.
class SliderSpring extends ChangeNotifier {
  SliderSpring(
    TickerProvider vsync,
    this._spring,
    this._value, {
    this.tolerance = 0.001,
  }) : _target = _value {
    _ticker = vsync.createTicker(_tick);
  }

  /// How near its target it has to be to rest there.
  final double tolerance;
  SpringDescription _spring;
  late final Ticker _ticker;
  Duration _last = Duration.zero;
  double _target;
  double _velocity = 0;

  /// Where it is resting, or on its way to.
  double get target => _target;

  double get value => _value;
  double _value;

  void jumpTo(double value) {
    _ticker.stop();
    _velocity = 0;
    if (value == _value && value == _target) return;
    _value = _target = value;
    notifyListeners();
  }

  /// On another [spring], if given, from here on.
  void springTo(double target, {SpringDescription? spring}) {
    if (spring != null) _spring = spring;
    if (target == _target) return;
    _target = target;
    _run();
  }

  /// Sets it swinging where it is.
  void kick(double velocity) {
    _velocity += velocity;
    _run();
  }

  void _run() {
    if (_ticker.isActive) return;
    _last = Duration.zero;
    _ticker.start();
  }

  void _tick(Duration elapsed) {
    final double seconds =
        (elapsed - _last).inMicroseconds / Duration.microsecondsPerSecond;
    _last = elapsed;
    if (seconds <= 0) return;
    final simulation = SpringSimulation(_spring, _value, _target, _velocity);
    _value = simulation.x(seconds);
    _velocity = simulation.dx(seconds);
    if ((_value - _target).abs() < tolerance &&
        _velocity.abs() < tolerance * 10) {
      _value = _target;
      _velocity = 0;
      _ticker.stop();
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }
}

/// The give in the lens, worked out each frame from how fast the lens really
/// moves. So a drag, a step, a tap and the last little settling all pull it out
/// of shape alike, a slow drag shows it too, and stopping sets it wobbling.
class SliderJelly extends ChangeNotifier {
  SliderJelly(TickerProvider vsync, this._position) {
    _ticker = vsync.createTicker(_tick);
  }

  /// Loose enough for a second and a third wobble before it rests.
  static const SpringDescription _spring = SpringDescription(
    mass: 1,
    stiffness: 440,
    damping: 12,
  );

  /// The most a steady speed draws it out, as a share of its length, and the
  /// speed in points a second that gets it two thirds of the way there.
  static const double _most = 0.24;
  static const double _brisk = 420;

  /// Seconds a speed is averaged over. Touches do not come on every frame.
  static const double _smoothing = 0.025;

  final double Function() _position;
  late final Ticker _ticker;
  Duration _last = Duration.zero;
  late double _seen = _position();
  double _speed = 0;

  /// How much longer it is than at rest, as a share. Under 0, shorter.
  double get stretch => _stretch;
  double _stretch = 0;
  double _stretchSpeed = 0;

  /// Which way that length lies: under 0, trailing to the left.
  double get lean => _lean;
  double _lean = 0;
  double _leanSpeed = 0;

  void wake() {
    if (_ticker.isActive) return;
    _last = Duration.zero;
    _ticker.start();
  }

  void kick(double lengths) {
    _stretchSpeed += lengths;
    wake();
  }

  /// Takes it straight to rest, where it now is.
  void rest() {
    _ticker.stop();
    _seen = _position();
    _speed = _stretch = _stretchSpeed = _lean = _leanSpeed = 0;
    notifyListeners();
  }

  void _tick(Duration elapsed) {
    final double seconds =
        (elapsed - _last).inMicroseconds / Duration.microsecondsPerSecond;
    _last = elapsed;
    if (seconds <= 0) return;
    final double position = _position();
    _speed +=
        ((position - _seen) / seconds - _speed) *
        (1 - math.exp(-seconds / _smoothing));
    _seen = position;

    final double pull = _most * (1 - math.exp(-_speed.abs() / _brisk));
    final along = SpringSimulation(_spring, _stretch, pull, _stretchSpeed);
    _stretch = along.x(seconds);
    _stretchSpeed = along.dx(seconds);
    final behind = SpringSimulation(
      _spring,
      _lean,
      -pull * _speed.sign,
      _leanSpeed,
    );
    _lean = behind.x(seconds);
    _leanSpeed = behind.dx(seconds);

    if (_speed.abs() < 1 &&
        _stretch.abs() + _lean.abs() < 0.001 &&
        _stretchSpeed.abs() + _leanSpeed.abs() < 0.02) {
      _speed = _stretch = _stretchSpeed = _lean = _leanSpeed = 0;
      _ticker.stop();
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }
}
