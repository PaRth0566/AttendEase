import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../services/haptics.dart';
import '../theme/app_colors.dart';
import '../theme/app_dimens.dart';
import '../theme/glass_button.dart';
import '../theme/glass_surface.dart';
import 'app_messenger.dart';
import 'toast_message.dart';

/// The app's message: a card with a solid icon, a bold title and a quiet line
/// under it.
///
/// Its look and motion are those of the Reacticx toast
/// (reacticx.com/components/toast): it arrives on one soft spring, goes down
/// with a flick, and slides left to show a Clear button behind it.
///
/// It is still a [SnackBar], so the [Scaffold] keeps placing it above the nav
/// bar, the keyboard and any floating button. No screen makes one: they show a
/// plain snack bar, and [AppMessenger] turns it into this.
class AppToast extends SnackBar {
  AppToast({
    super.key,
    required this.message,
    this.leading,
    super.action,
    super.margin,
    super.width,
    super.duration,
    super.animation,
    required this.life,
  }) : super(
         content: Text(message.title),
         behavior: SnackBarBehavior.floating,
         // [life] ends it, since a finger on it has to be able to wait.
         persist: true,
       );

  final ToastMessage message;

  /// In place of the icon: the ring that counts down an Undo.
  final Widget? leading;
  final ToastLife life;

  /// How long it takes to arrive, by when the spring is at rest, and to leave.
  static const Duration enter = Duration(milliseconds: 900);
  static const Duration exit = Duration(milliseconds: 200);
  static const AnimationStyle style = AnimationStyle(
    duration: enter,
    reverseDuration: exit,
  );

  @override
  SnackBar withAnimation(Animation<double> newAnimation, {Key? fallbackKey}) =>
      AppToast(
        key: key ?? fallbackKey,
        message: message,
        leading: leading,
        action: action,
        margin: margin,
        width: width,
        duration: duration,
        animation: newAnimation,
        life: life,
      );

  @override
  State<SnackBar> createState() => _AppToastState();
}

/// How long one toast stays. Shared by every page that shows it, so that it
/// carries on when a page closes under it.
class ToastLife {
  ToastLife({required this.duration, required this.waits, required this.end});

  final Duration duration;

  /// Whether a finger on it stops the clock. Not with an Undo, whose time is
  /// up when its ring is.
  final bool waits;

  /// Takes this toast away, if it is still the one on screen.
  final void Function(SnackBarClosedReason reason) end;

  Timer? _timer;
  bool _over = false;

  /// Starts the clock, unless it is running.
  void start() {
    if (_over || _timer != null) return;
    _timer = Timer(duration, () => end(SnackBarClosedReason.timeout));
  }

  void hold() {
    if (!waits) return;
    _timer?.cancel();
    _timer = null;
  }

  void stop() {
    _over = true;
    _timer?.cancel();
    _timer = null;
  }
}

class _AppToastState extends State<SnackBar> with TickerProviderStateMixin {
  AppToast get _toast => widget as AppToast;
  Animation<double> get _shown => widget.animation!;

  static final SpringSimulation _glide = SpringSimulation(
    const SpringDescription(mass: 1, stiffness: 170, damping: 32),
    0,
    1,
    0,
  );
  static const SpringDescription _snappy = SpringDescription(
    mass: 0.8,
    stiffness: 280,
    damping: 24,
  );

  /// How a swiped row settles on iOS: slow out, with a long tail.
  static const Curve _settle = Cubic(0.22, 0.82, 0.18, 1);

  static const double _clearWidth = 76;
  static const double _flick = 300;
  static const double _fling = 1600;

  late final AnimationController _x = AnimationController.unbounded(
    vsync: this,
    value: 0,
  );
  late final AnimationController _y = AnimationController.unbounded(
    vsync: this,
    value: 0,
  );

  /// 1 until it has been swiped away.
  late final AnimationController _there = AnimationController(
    vsync: this,
    value: 1,
  );
  late final Listenable _motion = Listenable.merge([_shown, _x, _y, _there]);

  final GlobalKey _card = GlobalKey();

  /// Where the way out began, for one that is called back while arriving.
  double _leftAt = 1;
  double _leftFrom = 1;
  double _presence = 0;

  Axis? _axis;
  Offset _pull = Offset.zero;
  double _pulledFrom = 0;
  bool _open = false;
  bool _armed = false;
  bool _going = false;

  @override
  void initState() {
    super.initState();
    _shown.addStatusListener(_onStatus);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A screen reader needs longer than the clock gives to reach a button.
    final bool reading = MediaQuery.accessibleNavigationOf(context);
    if (!reading || widget.action == null) _toast.life.start();
  }

  @override
  void dispose() {
    _shown.removeStatusListener(_onStatus);
    // A finger may still be on it.
    _toast.life.start();
    _x.dispose();
    _y.dispose();
    _there.dispose();
    super.dispose();
  }

  void _onStatus(AnimationStatus status) {
    if (status != AnimationStatus.reverse) return;
    _leftAt = math.max(_shown.value, 0.001);
    _leftFrom = _presence;
    setState(() {});
  }

  /// 0 when away and 1 when in place.
  double _presenceNow() {
    if (_shown.status == AnimationStatus.reverse) {
      final double left = (_shown.value / _leftAt).clamp(0, 1);
      return _leftFrom * Curves.easeInOut.transform(left);
    }
    if (_shown.isCompleted) return 1;
    return _glide.x(
      _shown.value *
          AppToast.enter.inMilliseconds /
          Duration.millisecondsPerSecond,
    );
  }

  /// How wide the card is, measured as a finger lands.
  double _width = 320;

  /// Far enough left to clear it without letting go over the button.
  double get _commit => math.max(_clearWidth + 24, _width * 0.65);

  void _start(DragStartDetails details) {
    _toast.life.hold();
    _width = _card.currentContext?.size?.width ?? _width;
    _x.stop();
    _y.stop();
    _axis = null;
    _pull = Offset.zero;
    _pulledFrom = _x.value;
    _armed = false;
  }

  void _update(DragUpdateDetails details) {
    if (_going) return;
    _pull += details.delta;
    if (_axis == null) {
      // The first report can be of no movement at all, which has no direction.
      if (_pull.distance < 4) return;
      _axis = _pull.dx.abs() >= _pull.dy.abs()
          ? Axis.horizontal
          : Axis.vertical;
    }
    if (_axis == Axis.vertical) {
      _y.value = _pull.dy > 0 ? _pull.dy : _pull.dy * 0.2;
      return;
    }
    _x.value = _shaped(_pulledFrom + _pull.dx, _width);
    final bool armed = -_x.value >= _commit;
    if (armed != _armed && armed) Haptics.selection();
    _armed = armed;
  }

  void _end(DragEndDetails details) {
    if (_going) return;
    // It hardly moved.
    if (_axis == null) return _return();
    final Offset speed = details.velocity.pixelsPerSecond;
    if (_axis == Axis.vertical) {
      final bool away =
          _y.value > 0 && (_y.value >= 45 || speed.dy.abs() >= _flick);
      if (away) {
        unawaited(_drop());
      } else {
        _return();
      }
      return;
    }
    final double open = -_x.value;
    if (open >= _commit || (open >= _clearWidth && speed.dx <= -_fling)) {
      unawaited(_clear());
      return;
    }
    _slide(open >= _clearWidth / 2 || (open >= 18 && speed.dx <= -_flick));
  }

  /// Lets go of it where it was.
  void _return() {
    _toast.life.start();
    unawaited(_y.animateWith(SpringSimulation(_snappy, _y.value, 0, 0)));
    _slide(_open);
  }

  void _slide(bool open) {
    _toast.life.start();
    if (open != _open) setState(() => _open = open);
    unawaited(
      _x.animateTo(
        open ? -_clearWidth : 0,
        duration: const Duration(milliseconds: 370),
        curve: _settle,
      ),
    );
  }

  Future<void> _drop() async {
    _going = true;
    unawaited(
      _there.animateTo(0, duration: AppToast.exit, curve: Curves.easeInOut),
    );
    try {
      await _y
          .animateTo(
            _y.value + 160,
            duration: AppToast.exit,
            curve: Curves.easeInOut,
          )
          .orCancel;
    } on TickerCanceled {
      // The page closed under it.
    }
    _toast.life.end(SnackBarClosedReason.swipe);
  }

  Future<void> _clear() async {
    if (_going) return;
    _going = true;
    _toast.life.hold();
    Haptics.impact();
    try {
      await _x
          .animateTo(
            -_width,
            duration: const Duration(milliseconds: 330),
            curve: _settle,
          )
          .orCancel;
      await _there
          .animateTo(0, duration: AppToast.exit, curve: Curves.easeInOut)
          .orCancel;
    } on TickerCanceled {
      // The page closed under it.
    }
    _toast.life.end(SnackBarClosedReason.dismiss);
  }

  /// How far it moves for a pull of [raw]: with the finger until Clear is out,
  /// then less and less, and barely the other way.
  static double _shaped(double raw, double width) {
    double rubber(double over, double room) =>
        over <= 0 ? 0 : (1 - 1 / (over * 0.55 / room + 1)) * room;
    final double pull = raw.abs();
    if (raw > 0) return rubber(pull, width * 0.2);
    if (pull <= _clearWidth) return raw;
    if (pull <= width) {
      final double rest = width - _clearWidth;
      final double t = (pull - _clearWidth) / rest;
      return -(_clearWidth + rest * t * (0.82 + 0.18 * t));
    }
    return -(width + rubber(pull - width, width * 0.25));
  }

  void _act() {
    if (_going) return;
    _going = true;
    widget.action!.onPressed();
    _toast.life.end(SnackBarClosedReason.action);
  }

  @override
  Widget build(BuildContext context) {
    final SnackBarThemeData theme = SnackBarTheme.of(context);
    final double? width = widget.width ?? theme.width;
    final EdgeInsets margin =
        widget.margin?.resolve(Directionality.of(context)) ??
        theme.insetPadding ??
        const EdgeInsets.fromLTRB(16, 8, 16, 4);

    final Widget card = GestureDetector(
      onPanStart: _start,
      onPanUpdate: _update,
      onPanEnd: _end,
      onPanCancel: _toast.life.start,
      onTap: _open ? () => _slide(false) : null,
      child: Stack(
        children: [
          Positioned.fill(
            child: AnimatedBuilder(
              animation: _x,
              builder: (context, _) => _ClearLayer(
                width: _clearWidth,
                revealed: math.max(0, -_x.value),
                commit: _commit,
                onPressed: _open ? _clear : null,
              ),
            ),
          ),
          AnimatedBuilder(
            animation: _x,
            builder: (context, child) =>
                Transform.translate(offset: Offset(_x.value, 0), child: child),
            child: ToastCard(
              key: _card,
              message: _toast.message,
              leading: _toast.leading,
              actionLabel: widget.action?.label,
              onAction: widget.action == null ? null : _act,
            ),
          ),
        ],
      ),
    );

    // It moves by paint alone: the Scaffold places it once, where it ends up.
    final Widget moving = AnimatedBuilder(
      animation: _motion,
      builder: (context, child) {
        final double p = _presence = _presenceNow();
        final double away = 1 - p;
        final double fade = 1 - math.min(1, _y.value.abs() / 200);
        return Opacity(
          opacity: (p * fade * _there.value).clamp(0, 1),
          child: Transform.translate(
            offset: Offset(0, 16 * away + _y.value),
            child: FractionalTranslation(
              translation: Offset(0, away),
              child: Transform.scale(scale: 0.94 + 0.06 * p, child: child),
            ),
          ),
        );
      },
      child: RepaintBoundary(child: card),
    );

    return Hero(
      // As in Flutter's own: a page that closes hands it to the one below.
      tag: '<SnackBar Hero tag - ${widget.content}>',
      transitionOnUserGestures: true,
      child: Material(
        type: MaterialType.transparency,
        child: Semantics(
          container: true,
          liveRegion: true,
          onDismiss: () => _toast.life.end(SnackBarClosedReason.dismiss),
          child: IgnorePointer(
            ignoring: _shown.status == AnimationStatus.reverse,
            child: SafeArea(
              top: false,
              bottom: false,
              // Given a width, the Scaffold centres it.
              child: width == null
                  ? Padding(padding: margin, child: moving)
                  : Padding(
                      padding: EdgeInsets.only(
                        top: margin.top,
                        bottom: margin.bottom,
                      ),
                      child: SizedBox(width: width, child: moving),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The red button behind the card.
class _ClearLayer extends StatelessWidget {
  const _ClearLayer({
    required this.width,
    required this.revealed,
    required this.commit,
    required this.onPressed,
  });

  final double width;
  final double revealed;
  final double commit;

  /// Null until the card is out of its way.
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    if (revealed < 0.5) return const SizedBox.shrink();
    // Past the point of no return, the button follows the card.
    final double follow = ((revealed - commit) / 56).clamp(0, 1);
    return Align(
      alignment: Alignment.centerRight,
      child: SizedBox(
        width: math.max(revealed, width),
        height: double.infinity,
        child: Material(
          color: const Color(0xFFD92D20),
          borderRadius: ToastCard.radius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: Align(
              alignment: Alignment.centerRight,
              child: Transform.translate(
                offset: Offset(-math.max(0.0, revealed - width) * follow, 0),
                child: SizedBox(
                  width: width,
                  child: const Column(
                    mainAxisSize: MainAxisSize.min,
                    spacing: AppDimens.space2,
                    children: [
                      Icon(Icons.close_rounded, size: 20, color: Colors.white),
                      Text(
                        'Clear',
                        maxLines: 1,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          height: 1.3,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What a toast looks like, standing still.
class ToastCard extends StatelessWidget {
  const ToastCard({
    super.key,
    required this.message,
    this.leading,
    this.actionLabel,
    this.onAction,
  });

  final ToastMessage message;
  final Widget? leading;
  final String? actionLabel;
  final VoidCallback? onAction;

  static const BorderRadius radius = BorderRadius.all(Radius.circular(18));

  static Color colorOf(BuildContext context, ToastKind kind) {
    final AppColors c = context.appColors;
    return switch (kind) {
      // The app's green is too deep for a small icon on the dark card.
      ToastKind.success =>
        Theme.of(context).brightness == Brightness.dark
            ? const Color(0xFF4CB85A)
            : c.success,
      ToastKind.error || ToastKind.absent => c.danger,
      ToastKind.warning => c.warning,
      ToastKind.info => Theme.of(context).colorScheme.primary,
    };
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool dark = theme.brightness == Brightness.dark;
    final SnackBarThemeData bar = SnackBarTheme.of(context);
    final TextStyle base = bar.contentTextStyle ?? const TextStyle();
    final Widget? mark =
        leading ??
        switch (message.kind) {
          final ToastKind kind => Icon(
            kind.icon,
            size: 20,
            color: colorOf(context, kind),
          ),
          null => null,
        };
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: bar.backgroundColor,
        shape: GlassBorder(
          borderRadius: radius,
          brightness: theme.brightness,
          rim: GlassRim.floating,
        ),
        shadows: [
          BoxShadow(
            color: Color(dark ? 0x73000000 : 0x241B2333),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppDimens.space16,
          vertical: 14,
        ),
        child: Row(
          spacing: AppDimens.space12,
          children: [
            ?mark,
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 3,
                children: [
                  Text(
                    message.title,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: base.copyWith(
                      fontSize: 14,
                      height: 19 / 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (message.detail case final String detail)
                    Text(
                      detail,
                      maxLines: 5,
                      overflow: TextOverflow.ellipsis,
                      style: base.copyWith(
                        fontSize: 13,
                        height: 18 / 13,
                        color: dark
                            ? const Color(0xFFA6A8AF)
                            : const Color(0xFF5D6B80),
                      ),
                    ),
                ],
              ),
            ),
            if (actionLabel case final String label)
              OutlinedButton(
                onPressed: onAction,
                style: GlassButtons.small(
                  theme.brightness,
                  ink: GlassButtons.accent(theme.brightness),
                ),
                child: Text(label),
              ),
          ],
        ),
      ),
    );
  }
}
