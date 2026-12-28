import 'dart:async' show scheduleMicrotask;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/services.dart';

import '../services/haptics.dart';
import '../theme/app_dimens.dart';
import '../theme/glass_button.dart';
import '../theme/glass_nav_theme.dart';
import 'glass_menu_motion.dart';
import 'jelly.dart';

/// One choice of a [GlassMenuPicker].
typedef GlassMenuItem<T> = ({T value, String label});

/// A glass button that says what is chosen, and melts into a menu of the
/// choices.
///
/// Tap to open it. Or hold it, slide to a choice and let go. The menu closes
/// back into the button.
///
/// Phones without `ClearGlass` get the same movement on a plain panel.
class GlassMenuPicker<T> extends StatefulWidget {
  const GlassMenuPicker({
    super.key,
    required this.items,
    required this.value,
    required this.onChanged,
    required this.semanticLabel,
    this.hint = '',
    this.label,
    this.helper,
    this.helperStyle,
    this.fillsWidth = true,
    this.small = false,
    this.icon,
    this.words,
    this.clarity = middle,
  });

  final List<GlassMenuItem<T>> items;

  /// Null, or anything not among [items], shows the [hint].
  final T? value;
  final ValueChanged<T> onChanged;

  /// What a screen reader calls it.
  final String semanticLabel;
  final String hint;

  /// Named inside the button, where the choice alone does not explain itself.
  final String? label;

  /// A line under the button.
  final String? helper;
  final TextStyle? helperStyle;

  /// As wide as it can be, like a field of a form. Otherwise as wide as its
  /// words.
  final bool fillsWidth;

  /// A button beside other things in a row, as tall and as blue as
  /// [GlassButtons.small] makes them. The menu is the same.
  final bool small;

  /// Ahead of the words on the button.
  final IconData? icon;

  /// What the button says, where the chosen label is too long for it.
  final String? words;

  /// How clear the glass of the menu is. From 0, frosted all over, to 1, which
  /// is calm in the middle and shows the page only where its edge bends it.
  final double clarity;

  /// What the app uses.
  static const double middle = 0.5;

  static const double height = 52;
  static const double smallHeight = 36;

  static ui.FragmentProgram? _glass;

  /// Call before the first frame. Without it, menus are plain panels.
  static Future<void> load() async {
    _glass ??= await ui.FragmentProgram.fromAsset('shaders/menu_glass.frag');
  }

  static bool _warm = false;

  /// Draws the glass once where nobody sees it. A phone builds a shader the
  /// first time it is drawn, and that would be as the first menu opens.
  static Future<void> _warmUp() async {
    if (_warm || _glass == null) return;
    _warm = true;
    ui.Image blank() {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawRect(
        const Rect.fromLTWH(0, 0, 8, 8),
        Paint()..color = const Color(0xFF808080),
      );
      final ui.Picture picture = recorder.endRecording();
      final ui.Image image = picture.toImageSync(8, 8);
      picture.dispose();
      return image;
    }

    final ui.FragmentShader shader = _glass!.fragmentShader();
    final ui.Image sharp = blank();
    final ui.Image soft = _softened(sharp, const Size(8, 8), 2, 1);
    for (var i = 0; i < _GlassPainter.uniforms; i++) {
      shader.setFloat(i, 1);
    }
    for (var i = 0; i < 6; i++) {
      shader.setImageSampler(i, i.isEven ? sharp : soft);
    }
    final recorder = ui.PictureRecorder();
    Canvas(
      recorder,
    ).drawRect(const Rect.fromLTWH(0, 0, 8, 8), Paint()..shader = shader);
    final ui.Picture picture = recorder.endRecording();
    // Asking for the picture, rather than only a promise of it, has it drawn.
    try {
      (await picture.toImage(8, 8)).dispose();
    } on Exception catch (_) {
      // Then the first menu does it.
    }
    picture.dispose();
    shader.dispose();
    sharp.dispose();
    soft.dispose();
  }

  @override
  State<GlassMenuPicker<T>> createState() => _GlassMenuPickerState<T>();
}

class _GlassMenuPickerState<T> extends State<GlassMenuPicker<T>>
    implements _MenuButton {
  final GlobalKey _box = GlobalKey();
  final GlobalKey _glass = GlobalKey();
  final GlobalKey _words = GlobalKey();

  /// What hides the button while the menu draws it.
  final GlobalKey _shown = GlobalKey();

  /// The menu, from the tap that opens it until it is back in the button.
  _Menu? _menu;

  /// Whether the menu is drawing the button for now.
  bool _away = false;

  /// The page as the finger landed, for a menu that may be about to open.
  _PagePicture? _page;
  bool _focused = false;

  int get _chosen =>
      widget.items.indexWhere((item) => item.value == widget.value);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => GlassMenuPicker._warmUp(),
    );
  }

  /// Ahead of the tap, so that the menu has nothing left to do but open.
  void _getReady(PointerDownEvent _) {
    if (_menu != null || widget.items.isEmpty) return;
    _page?.dispose();
    _page = _takePage();
  }

  _MenuLayout _layoutFrom(Rect rect) => _MenuLayout.around(
    rect,
    context: context,
    centred: widget.fillsWidth,
    ticked: _chosen >= 0,
    labels: [for (final item in widget.items) item.label],
  );

  _PagePicture? _takePage() {
    final Rect? rect = this.rect;
    if (rect == null ||
        GlassMenuPicker._glass == null ||
        !GlassNavTheme.isClear(context)) {
      return null;
    }
    return _PagePicture.of(
      context,
      // As far as the menu can be pulled.
      _layoutFrom(rect).rect.expandToInclude(rect).inflate(36),
      without: _shown.currentContext?.findRenderObject(),
    );
  }

  void _forgetPage() {
    _page?.dispose();
    _page = null;
  }

  Rect? _rectOf(GlobalKey key) {
    final RenderObject? box = key.currentContext?.findRenderObject();
    return box is RenderBox && box.attached && box.hasSize
        ? MatrixUtils.transformRect(
            box.getTransformTo(null),
            Offset.zero & box.size,
          )
        : null;
  }

  @override
  Rect? get rect => _rectOf(_box);

  @override
  ui.Image? picture(double pixelRatio) =>
      _pictureOf(_words.currentContext?.findRenderObject(), pixelRatio);

  @override
  void setAway(bool away) {
    if (mounted && away != _away) setState(() => _away = away);
  }

  @override
  void onMenuGone() => _menu = null;

  @override
  void dispose() {
    _forgetPage();
    if (_menu case final _Menu menu) {
      // The page closed under its menu. Nothing may be taken off the screen
      // while it is being taken apart.
      WidgetsBinding.instance.addPostFrameCallback((_) => menu.remove());
    }
    super.dispose();
  }

  /// [held]: by a finger that is still down, and may slide on to a choice.
  void _open({bool held = false}) {
    final Rect? rect = this.rect;
    if (_menu != null || rect == null || widget.items.isEmpty) return;
    Haptics.tap();
    // Or the keyboard comes back up as the menu closes.
    FocusManager.instance.primaryFocus?.unfocus();
    final _PagePicture? page = _page ?? _takePage();
    _page = null;
    final List<GlassMenuItem<T>> items = widget.items;
    final NavigatorState navigator = Navigator.of(context, rootNavigator: true);
    _menu = _Menu(
      navigator: navigator,
      page: page,
      button: this,
      pressed: _rectOf(_glass) ?? rect,
      chosen: _chosen,
      clarity: widget.clarity,
      semanticLabel: widget.semanticLabel,
      layout: _layoutFrom(rect),
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      onChosen: (index) {
        if (mounted) widget.onChanged(items[index].value);
      },
    )..show(modal: !held);
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Brightness brightness = theme.brightness;
    final int chosen = _chosen;
    final String words = chosen < 0 ? widget.hint : widget.items[chosen].label;

    final Widget button = Semantics(
      container: true,
      button: true,
      label: widget.semanticLabel,
      value: words,
      onTap: _open,
      excludeSemantics: true,
      child: FocusableActionDetector(
        onShowFocusHighlight: (focused) => setState(() => _focused = focused),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) => _open(),
          ),
        },
        child: RawGestureDetector(
          behavior: HitTestBehavior.opaque,
          gestures: {
            TapGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                  TapGestureRecognizer.new,
                  (tap) => tap.onTap = _open,
                ),
            LongPressGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<
                  LongPressGestureRecognizer
                >(
                  () => LongPressGestureRecognizer(
                    duration: const Duration(milliseconds: 240),
                  ),
                  (hold) => hold
                    ..onLongPress = (() => _open(held: true))
                    ..onLongPressMoveUpdate = ((move) =>
                        _menu?.view?.slideTo(move.globalPosition))
                    ..onLongPressEnd = ((end) =>
                        _menu?.view?.letGo(end.globalPosition)),
                ),
          },
          child: Listener(
            onPointerDown: _getReady,
            // The tap, if it was one, has taken the picture with it by then.
            onPointerUp: (_) => scheduleMicrotask(_forgetPage),
            onPointerCancel: (_) => _forgetPage(),
            child: RepaintBoundary(
              child: GlassMenuButtonVisibility(
                key: _shown,
                hidden: _away,
                child: SizedBox(
                  key: _box,
                  height: _MenuLayout.buttonHeight(
                    context,
                    small: widget.small,
                  ),
                  child: Jelly(
                    glass: CustomPaint(
                      key: _glass,
                      painter: GlassButtons.shadow(brightness),
                      child: DecoratedBox(
                        decoration: ShapeDecoration(
                          color: GlassButtons.fill(brightness),
                          shape: StadiumBorder(
                            side: _focused
                                ? BorderSide(
                                    color: GlassButtons.main(brightness),
                                    width: 2,
                                  )
                                : BorderSide(
                                    color: GlassButtons.edge(brightness),
                                  ),
                          ),
                        ),
                        child: const SizedBox.expand(),
                      ),
                    ),
                    child: RepaintBoundary(
                      key: _words,
                      child: _face(
                        theme,
                        widget.words ?? words,
                        isHint: chosen < 0 && widget.words == null,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: widget.fillsWidth
          ? CrossAxisAlignment.stretch
          : CrossAxisAlignment.start,
      children: [
        button,
        if (widget.helper case final String helper)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, AppDimens.space6, 18, 0),
            child: Text(
              helper,
              maxLines: 2,
              style: theme.textTheme.bodySmall?.merge(widget.helperStyle),
            ),
          ),
      ],
    );
  }

  Widget _face(ThemeData theme, String words, {required bool isHint}) {
    final bool small = widget.small;
    final Color ink = small
        ? GlassButtons.main(theme.brightness)
        : GlassButtons.plain(theme.brightness);
    final Color faint = ink.withValues(alpha: 0.66);
    final TextStyle style = small
        ? _MenuLayout.textStyle(
            theme,
          ).copyWith(fontSize: 14, height: 1.2, fontWeight: FontWeight.w700)
        : _MenuLayout.textStyle(theme);
    final Widget said = Text(
      words,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: widget.label == null ? TextAlign.start : TextAlign.end,
      style: style.copyWith(color: isHint ? faint : ink),
    );
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: _MenuLayout.maxTextScale,
      child: Padding(
        padding: small
            ? const EdgeInsets.only(left: 12, right: 8)
            : const EdgeInsets.only(left: 20, right: 14),
        child: Row(
          mainAxisSize: widget.fillsWidth ? MainAxisSize.max : MainAxisSize.min,
          spacing: small ? AppDimens.space6 : AppDimens.space8,
          children: [
            if (widget.icon case final IconData icon)
              Icon(icon, size: small ? 16 : 20, color: ink),
            if (widget.label case final String label)
              Text(label, style: style.copyWith(color: faint)),
            if (widget.fillsWidth)
              Expanded(child: said)
            else
              Flexible(child: said),
            Icon(
              Icons.unfold_more_rounded,
              size: small ? 16 : 20,
              color: faint,
            ),
          ],
        ),
      ),
    );
  }
}

/// What the menu needs of the button it grows out of.
abstract interface class _MenuButton {
  /// Where it is on the screen. Null once it is gone.
  Rect? get rect;

  /// Its words, without the glass.
  ui.Image? picture(double pixelRatio);

  void setAway(bool away);
  void onMenuGone();
}

ui.Image? _pictureOf(RenderObject? boundary, double pixelRatio) =>
    boundary is RenderRepaintBoundary &&
        boundary.attached &&
        boundary.hasSize &&
        !boundary.size.isEmpty
    ? boundary.toImageSync(pixelRatio: pixelRatio)
    : null;

/// Where the menu goes, and where each row is in it.
class _MenuLayout {
  const _MenuLayout({
    required this.rect,
    required this.labels,
    required this.tops,
    required this.style,
    required this.textLeft,
    required this.away,
  });

  final Rect rect;
  final List<String> labels;

  /// Where each row starts, and where the last one ends.
  final List<double> tops;
  final TextStyle style;

  /// Where the words start. Further in where one of the rows has a tick.
  final double textLeft;

  /// Which way the menu lies from its button.
  final Offset away;

  static const double radius = 34;
  static const double padding = 10;
  static const double plateInset = 8;
  static const double checkCentre = 28;
  static const double _textLeftOfTick = 44;
  static const double _textLeftAlone = 28;
  static const double textRight = 24;
  static const double maxTextScale = 1.6;
  static const double _minWidth = 250;
  static const double _rowHeight = 42;
  static const double _margin = 16;

  static TextStyle textStyle(ThemeData theme) =>
      (theme.textTheme.bodyLarge ?? const TextStyle()).copyWith(
        fontSize: 16,
        height: 1.25,
        letterSpacing: 0,
        fontWeight: FontWeight.w600,
      );

  static TextScaler _scaler(BuildContext context) =>
      MediaQuery.textScalerOf(context).clamp(maxScaleFactor: maxTextScale);

  static double buttonHeight(BuildContext context, {required bool small}) =>
      small
      ? math.max(GlassMenuPicker.smallHeight, _scaler(context).scale(17) + 12)
      : math.max(GlassMenuPicker.height, _scaler(context).scale(20) + 28);

  double get height => tops.last + padding;
  bool get scrolls => height > rect.height + 0.5;

  /// The menu lies over its button, and lines up with it. It opens upward only
  /// where there is no room below.
  static _MenuLayout around(
    Rect button, {
    required BuildContext context,
    required bool centred,
    required bool ticked,
    required List<String> labels,
  }) {
    final double textLeft = ticked ? _textLeftOfTick : _textLeftAlone;
    final MediaQueryData screen = MediaQueryData.fromView(View.of(context));
    final TextStyle style = textStyle(Theme.of(context));
    final List<TextPainter> painters = [
      for (final label in labels)
        TextPainter(
          text: TextSpan(text: label, style: style),
          textDirection: Directionality.of(context),
          textScaler: _scaler(context),
          maxLines: 2,
        )..layout(),
    ];
    final double widest = painters.fold(
      0,
      (most, text) => math.max(most, text.width),
    );
    final double maxWidth = screen.size.width - _margin * 2;
    final double width = (widest.ceilToDouble() + 1 + textLeft + textRight)
        .clamp(math.min(_minWidth, maxWidth), maxWidth);

    final List<double> tops = [padding];
    for (final text in painters) {
      text.layout(maxWidth: width - textLeft - textRight);
      tops.add(tops.last + math.max(_rowHeight, text.height + 20));
      text.dispose();
    }

    final double top = screen.padding.top + 4;
    final double bottom =
        screen.size.height - math.max(screen.padding.bottom, _margin);
    final double height = math.min(tops.last + padding, bottom - top);
    final double below = bottom - button.top;
    final double above = button.bottom - top;
    final bool up = below < height && above > below;
    final bool fromRight = !centred && button.center.dx > screen.size.width / 2;
    final double left = centred
        ? button.center.dx - width / 2
        : fromRight
        ? button.right - width
        : button.left;
    // On whole pixels, so that the picture of the rows is as sharp as they are.
    double whole(double v) =>
        (v * screen.devicePixelRatio).roundToDouble() / screen.devicePixelRatio;
    final Rect rect = Rect.fromLTWH(
      left.clamp(_margin, math.max(_margin, maxWidth + _margin - width)),
      (up ? button.bottom - height : button.top).clamp(
        top,
        math.max(top, bottom - height),
      ),
      width,
      height,
    );
    return _MenuLayout(
      rect: Rect.fromLTRB(
        whole(rect.left),
        whole(rect.top),
        whole(rect.right),
        whole(rect.bottom),
      ),
      labels: labels,
      tops: tops,
      style: style,
      textLeft: textLeft,
      away: Offset(fromRight ? -1 : 1, up ? -1 : 1),
    );
  }

  /// The row at [y], counted from the top of the list. Null between or past them.
  int? rowAt(double y) {
    for (var i = 0; i < labels.length; i++) {
      if (y >= tops[i] && y < tops[i + 1]) return i;
    }
    return null;
  }
}

/// An open menu, over everything else on the screen.
///
/// It is not a route: pushing one takes the finger away from whatever it is
/// holding, and a finger that holds the button goes on to slide over the menu.
/// A route with nothing on it stands in, for Back and for the keyboard, once
/// that finger is up.
class _Menu {
  _Menu({
    required this.navigator,
    required this.page,
    required this.button,
    required this.pressed,
    required this.chosen,
    required this.clarity,
    required this.semanticLabel,
    required this.layout,
    required this.themes,
    required this.onChosen,
  });

  final NavigatorState navigator;

  /// The page the menu opens over. Null for a plain panel, which hides it.
  _PagePicture? page;
  final _MenuButton button;
  final Rect pressed;
  final int chosen;
  final double clarity;
  final String semanticLabel;
  final _MenuLayout layout;
  final CapturedThemes themes;
  final ValueChanged<int> onChosen;

  final GlobalKey<_MenuViewState> _view = GlobalKey();
  _MenuViewState? get view => _view.currentState;

  late final OverlayEntry _entry = OverlayEntry(
    builder: (_) => themes.wrap(_MenuView(key: _view, menu: this)),
  );
  _BackRoute? _back;
  bool _removed = false;

  void show({required bool modal}) {
    navigator.overlay!.insert(_entry);
    if (modal) catchBack();
  }

  void catchBack() {
    if (_back != null || _removed) return;
    navigator.push(
      _back = _BackRoute(
        onBack: () {
          _back = null;
          view?.close();
        },
      ),
    );
  }

  /// The page underneath can be used again. The menu is still to be drawn in.
  void letGoOfPage() {
    final _BackRoute? back = _back;
    _back = null;
    if (back != null && back.isActive && navigator.mounted) {
      navigator.removeRoute(back);
    }
  }

  void remove() {
    if (_removed) return;
    _removed = true;
    letGoOfPage();
    // Whatever ended it, the button is there again.
    button
      ..setAway(false)
      ..onMenuGone();
    _entry
      ..remove()
      ..dispose();
    page?.dispose();
    page = null;
  }
}

/// Nothing to see or to touch: the menu lies on top.
class _BackRoute extends OverlayRoute<void> {
  _BackRoute({required this.onBack});

  final VoidCallback onBack;

  @override
  Iterable<OverlayEntry> createOverlayEntries() => [
    OverlayEntry(builder: (_) => const SizedBox.shrink()),
  ];

  @override
  bool didPop(void result) {
    onBack();
    return super.didPop(result);
  }
}

class _MenuView extends StatefulWidget {
  const _MenuView({super.key, required this.menu});

  final _Menu menu;

  @override
  State<_MenuView> createState() => _MenuViewState();
}

class _MenuViewState extends State<_MenuView>
    with SingleTickerProviderStateMixin {
  late final _Menu _menu = widget.menu;
  late final _MenuLayout _layout = _menu.layout;
  late final _Scene _scene = _Scene(
    layout: _layout,
    motion: GlassMenuMotion(
      button: _menu.button.rect ?? _menu.pressed,
      pressedButton: _menu.pressed,
      menu: _layout.rect,
      menuRadius: _MenuLayout.radius,
    ),
    button: _menu.button.rect ?? _menu.pressed,
  );
  late final Ticker _ticker = createTicker(_tick);
  late final ScrollController _scroll = ScrollController(
    initialScrollOffset: _firstOffset,
  );
  final GlobalKey _rows = GlobalKey();
  final FocusScopeNode _focus = FocusScopeNode();

  late final ui.FragmentShader? _shader = _menu.page == null
      ? null
      : GlassMenuPicker._glass?.fragmentShader();

  Duration _last = Duration.zero;
  bool _closing = false;

  // The finger, and what is under it.
  Offset _start = Offset.zero;
  bool _inside = false;
  bool _outside = false;
  bool _scrolling = false;
  bool _slid = false;
  int? _lit;

  /// Brings the chosen row into sight in a menu too long for the screen.
  double get _firstOffset {
    if (!_layout.scrolls || _menu.chosen < 0) return 0;
    final double middle =
        (_layout.tops[_menu.chosen] + _layout.tops[_menu.chosen + 1]) / 2;
    return (middle - _layout.rect.height / 2).clamp(
      0,
      _layout.height - _layout.rect.height,
    );
  }

  @override
  void initState() {
    super.initState();
    _scene.page = _menu.page;
    _scroll.addListener(() => _rowsMoved = true);
    _scene.scrolled = () => _scroll.hasClients ? _scroll.offset : 0;
    // The rows have to be on the page before there is a picture of them.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _closing) return;
      _takePictures();
      _scene.motion.open();
      _run();
    });
  }

  @override
  void dispose() {
    _ticker.dispose();
    _scroll.dispose();
    _scene.dispose();
    _shader?.dispose();
    _focus.dispose();
    super.dispose();
  }

  double get _pixelRatio => MediaQuery.devicePixelRatioOf(context);

  /// The rows have scrolled since there was a picture of them.
  bool _rowsMoved = false;

  void _takePictures() {
    final bool soften = _shader != null;
    _scene
      ..words = _Writing.of(
        _menu.button.picture(_pixelRatio),
        _pixelRatio,
        soften: soften,
      )
      ..rows = _pictureOfRows(soften: soften);
    _rowsMoved = false;
  }

  _Writing? _pictureOfRows({required bool soften}) => _Writing.of(
    _pictureOf(_rows.currentContext?.findRenderObject(), _pixelRatio),
    _pixelRatio,
    soften: soften,
  );

  void _run() {
    if (_ticker.isActive) return;
    _last = Duration.zero;
    _ticker.start();
  }

  void _tick(Duration now) {
    // A slow frame slows the menu down rather than making it jump.
    double seconds = math.min((now - _last).inMicroseconds / 1e6, 0.05);
    _last = now;
    if (MediaQuery.disableAnimationsOf(context)) seconds = 5;
    if (_closing) {
      final Rect? button = _menu.button.rect;
      if (button != null) {
        _scene.motion.moveButton(button);
        _scene.button = button;
      }
    }
    if (_scene.morphing) {
      if (_scene.motion.advance(seconds)) _scene.morphing = false;
      _menu.button.setAway(!_closing || _scene.morphing);
    }
    _scene.advance(seconds);
    // Not on [_closing] alone: a touch may have this running before the menu
    // has set off back to its button.
    if (_closing && !_scene.morphing && !_scene.motion.expanded) {
      _ticker.stop();
      _menu.remove();
    } else if (!_scene.morphing && _scene.isSettled) {
      _ticker.stop();
    }
  }

  // ── Closing ───────────────────────────────────────────────

  void _choose(int row) {
    if (_closing) return;
    Haptics.selection();
    close();
    _menu.onChosen(row);
  }

  void close() {
    if (_closing) return;
    setState(() => _closing = true);
    _menu.letGoOfPage();
    _scene.jelly.letGo();
    // By then the button says what was just chosen.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _takePictures();
      _light(null);
      _scene
        ..morphing = true
        ..motion.close();
      _run();
    });
  }

  // ── Touch ─────────────────────────────────────────────────

  void _light(int? row) {
    if (row == _lit) return;
    if (_lit != null && row != null) Haptics.selection();
    _lit = row;
    if (row == null) {
      _scene.plate.hide();
    } else {
      _scene.plate.show(_layout.tops[row], _layout.tops[row + 1]);
    }
    _run();
  }

  int? _rowAt(Offset point, {double slack = 0}) {
    if (!_layout.rect.inflate(slack).contains(point)) return null;
    final double scrolled = _scroll.hasClients ? _scroll.offset : 0;
    final double y = (point.dy - _layout.rect.top).clamp(
      _MenuLayout.padding,
      _layout.rect.height - _MenuLayout.padding - 0.01,
    );
    return _layout.rowAt(y + scrolled);
  }

  void _down(PointerDownEvent event) {
    if (_closing) return;
    // The second half of a double tap is not a choice.
    if (_scene.morphing && _scene.motion.progress < 0.5) return;
    _inside = _layout.rect.contains(event.position);
    _outside = !_inside;
    _scrolling = false;
    _start = event.position;
    if (!_inside) return;
    if (_rowsMoved) {
      _rowsMoved = false;
      _scene.rows = _pictureOfRows(soften: _shader != null);
    }
    _scene
      ..scrolling = false
      ..jelly.hold(event.position);
    _light(_rowAt(event.position));
    _run();
  }

  void _move(PointerMoveEvent event) {
    if (!_inside || _scrolling || _closing) return;
    if (_layout.scrolls && (event.position - _start).distance > kTouchSlop) {
      // Dragging a long list scrolls it, and chooses nothing.
      _scrolling = true;
      _scene
        ..scrolling = true
        ..jelly.letGo();
      _light(null);
      return;
    }
    _follow(event.position);
  }

  void _follow(Offset point) {
    _scene.jelly.pull(point - _start, at: point);
    _light(_rowAt(point, slack: 24));
    _run();
  }

  void _up(PointerUpEvent event) {
    final bool inside = _inside;
    final bool outside = _outside;
    _inside = _outside = false;
    if (_closing) return;
    if (outside) return close();
    if (inside) _end(event.position);
  }

  void _end(Offset point) {
    _scene.jelly.letGo();
    _run();
    final int? row = _scrolling ? null : _rowAt(point);
    if (row != null) {
      _choose(row);
    } else {
      _light(null);
    }
  }

  void _cancel(PointerCancelEvent event) {
    _inside = _outside = false;
    if (_closing) return;
    _scene.jelly.letGo();
    _light(null);
  }

  /// The finger that opened the menu by holding its button slides over it.
  void slideTo(Offset point) {
    if (_closing) return;
    if (!_slid) {
      if (_start == Offset.zero) _start = point;
      if ((point - _start).distance < 10) return;
      _slid = true;
      _scene.jelly.hold(point);
    }
    _follow(point);
  }

  /// It lets go. Without having slid to a row, that leaves the menu open.
  void letGo(Offset point) {
    if (_slid && !_closing) _end(point);
    if (!_closing) _menu.catchBack();
    _slid = false;
    _start = Offset.zero;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || _closing) return KeyEventResult.ignored;
    final int last = _layout.labels.length - 1;
    final int? lit = _lit;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        _light(
          lit == null ? math.max(_menu.chosen, 0) : math.min(lit + 1, last),
        );
      case LogicalKeyboardKey.arrowUp:
        _light(lit == null ? last : math.max(lit - 1, 0));
      case LogicalKeyboardKey.enter ||
              LogicalKeyboardKey.space ||
              LogicalKeyboardKey.select
          when lit != null:
        _choose(lit);
      case LogicalKeyboardKey.escape:
        close();
      default:
        return KeyEventResult.ignored;
    }
    if (_layout.scrolls && _lit != null && _scroll.hasClients) {
      _scroll.jumpTo(
        (_layout.tops[_lit!] - _layout.rect.height / 2).clamp(
          0,
          _scroll.position.maxScrollExtent,
        ),
      );
    }
    return KeyEventResult.handled;
  }

  // ── Looks ─────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final Brightness brightness = Theme.of(context).brightness;
    return IgnorePointer(
      ignoring: _closing,
      // What lies under the menu is not there for a screen reader.
      child: BlockSemantics(
        blocking: !_closing,
        child: Semantics(
          scopesRoute: true,
          namesRoute: true,
          explicitChildNodes: true,
          label: _menu.semanticLabel,
          child: FocusScope(
            node: _focus,
            autofocus: true,
            onKeyEvent: _onKey,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: _down,
              onPointerMove: _move,
              onPointerUp: _up,
              onPointerCancel: _cancel,
              child: RepaintBoundary(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (_shader == null)
                      CustomPaint(
                        painter: _PlainGlassPainter(_scene, brightness),
                      )
                    else
                      CustomPaint(
                        painter: _GlassPainter(
                          _scene,
                          shader: _shader,
                          dark: brightness == Brightness.dark,
                          pixel: 1 / _pixelRatio,
                          clarity: _menu.clarity,
                        ),
                      ),
                    Positioned.fromRect(
                      rect: _layout.rect,
                      child: ValueListenableBuilder(
                        valueListenable: _scene.pictured,
                        builder: (context, pictured, child) =>
                            GlassMenuButtonVisibility(
                              hidden: pictured,
                              child: child,
                            ),
                        child: RepaintBoundary(
                          key: _rows,
                          child: _list(brightness),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _list(Brightness brightness) => ClipRRect(
    borderRadius: BorderRadius.circular(_MenuLayout.radius),
    child: SingleChildScrollView(
      controller: _scroll,
      physics: _layout.scrolls
          ? const ClampingScrollPhysics()
          : const NeverScrollableScrollPhysics(),
      child: SizedBox(
        height: _layout.height,
        child: Stack(
          children: [
            for (final (i, label) in _layout.labels.indexed)
              Positioned(
                left: 0,
                right: 0,
                top: _layout.tops[i],
                height: _layout.tops[i + 1] - _layout.tops[i],
                child: _row(i, label, brightness),
              ),
          ],
        ),
      ),
    ),
  );

  Widget _row(int index, String label, Brightness brightness) {
    final bool chosen = index == _menu.chosen;
    final Color ink = chosen
        ? GlassButtons.accent(brightness)
        : GlassButtons.plain(brightness);
    return Semantics(
      container: true,
      button: true,
      selected: chosen,
      label: label,
      onTap: () => _choose(index),
      excludeSemantics: true,
      child: Stack(
        alignment: Alignment.centerLeft,
        children: [
          if (chosen)
            Positioned(
              left: _MenuLayout.checkCentre - 9,
              child: Icon(Icons.check_rounded, size: 18, color: ink),
            ),
          Padding(
            padding: EdgeInsets.only(
              left: _layout.textLeft,
              right: _MenuLayout.textRight,
            ),
            child: Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textScaler: _MenuLayout._scaler(context),
              style: _layout.style.copyWith(color: ink),
            ),
          ),
        ],
      ),
    );
  }
}

/// A picture drawn small and blurred. [sigma] is in points, [scale] in pixels
/// to a point.
ui.Image _softened(
  ui.Image sharp,
  Size size,
  double sigma,
  double scale, {
  TileMode edge = TileMode.clamp,
}) {
  final recorder = ui.PictureRecorder();
  Canvas(recorder)
    ..scale(scale)
    ..saveLayer(
      Offset.zero & size,
      Paint()
        ..imageFilter = ui.ImageFilter.blur(
          sigmaX: sigma,
          sigmaY: sigma,
          tileMode: edge,
        ),
    )
    ..drawImageRect(
      sharp,
      Rect.fromLTWH(0, 0, sharp.width.toDouble(), sharp.height.toDouble()),
      Offset.zero & size,
      Paint()..filterQuality = FilterQuality.medium,
    )
    ..restore();
  final ui.Picture picture = recorder.endRecording();
  final ui.Image image = picture.toImageSync(
    math.max(1, (size.width * scale).ceil()),
    math.max(1, (size.height * scale).ceil()),
  );
  picture.dispose();
  return image;
}

/// The words of the button, or the rows of the menu, sharp and blurred.
///
/// Going from one picture to the other looks like coming into focus, and costs
/// nothing. A blur worked out for every frame is what a phone cannot keep up
/// with.
class _Writing {
  _Writing._(this.sharp, this.soft, this.size);

  static _Writing? of(
    ui.Image? sharp,
    double pixelRatio, {
    required bool soften,
  }) {
    if (sharp == null) return null;
    final Size size =
        Size(sharp.width.toDouble(), sharp.height.toDouble()) / pixelRatio;
    return _Writing._(
      sharp,
      soften ? _softened(sharp, size, sigma, 1, edge: TileMode.decal) : null,
      size,
    );
  }

  /// How blurred the blurred one is.
  static const double sigma = 4;

  final ui.Image sharp;
  final ui.Image? soft;

  /// In points.
  final Size size;

  void dispose() {
    sharp.dispose();
    soft?.dispose();
  }
}

/// The page behind a menu, sharp and blurred.
class _PagePicture {
  _PagePicture._(this.sharp, this.soft, this.rect);

  /// The part of the screen in [area], leaving out what [without] hides. Null
  /// where there is nothing to take a picture of.
  ///
  /// Only as much as the menu can lie over, and not every pixel of it: it is
  /// seen through glass, and it has to be ready before the menu moves.
  static _PagePicture? of(
    BuildContext context,
    Rect area, {
    required RenderObject? without,
  }) {
    RenderRepaintBoundary? screen;
    for (
      RenderObject? at = context.findRenderObject();
      at != null;
      at = at.parent
    ) {
      if (at is RenderRepaintBoundary) screen = at;
    }
    if (screen == null || !screen.hasSize || screen.size.isEmpty) return null;
    var changing = false;
    assert(() {
      changing = screen!.debugNeedsPaint;
      return true;
    }());
    if (changing) return null;
    final Matrix4 toScreen = screen.getTransformTo(null);
    final Matrix4? fromScreen = Matrix4.tryInvert(toScreen);
    if (fromScreen == null) return null;
    final Rect part = MatrixUtils.transformRect(
      fromScreen,
      area,
    ).intersect(Offset.zero & screen.size);
    // The layer, as the boundary itself only takes pictures of all of it.
    // ignore: invalid_use_of_protected_member
    final ContainerLayer? layer = screen.layer;
    if (part.isEmpty || layer is! OffsetLayer) return null;
    final _RenderHidden? hider = without is _RenderHidden ? without : null;
    hider?._cover(true);
    final ui.Image sharp = layer.toImageSync(
      part,
      pixelRatio: math.min(MediaQuery.devicePixelRatioOf(context), 1.5),
    );
    hider?._cover(false);
    return _PagePicture._(
      sharp,
      _softened(sharp, part.size, 9, 0.35),
      MatrixUtils.transformRect(toScreen, part),
    );
  }

  final ui.Image sharp;
  final ui.Image soft;
  final Rect rect;

  void dispose() {
    sharp.dispose();
    soft.dispose();
  }
}

/// Everything about a menu that moves.
class _Scene extends ChangeNotifier {
  _Scene({required this.layout, required this.motion, required this.button});

  final _MenuLayout layout;
  final GlassMenuMotion motion;
  final GlassMenuJelly jelly = GlassMenuJelly();
  final _Plate plate = _Plate();

  /// Where the button is when nothing is drawing it out of shape.
  Rect button;

  /// Null for a plain panel.
  _PagePicture? page;

  bool get morphing => _morphing;
  bool _morphing = true;

  /// Whether the menu is on its way out of the button or back into it.
  set morphing(bool value) {
    _morphing = value;
    _choosePicture();
  }

  /// The finger is scrolling the rows, which a picture of them cannot do.
  bool scrolling = false;

  /// Whether the rows are drawn from a picture. That is what lets glass bend
  /// them. Otherwise they are themselves.
  final ValueNotifier<bool> pictured = ValueNotifier(true);

  void _choosePicture() => pictured.value =
      _morphing || !scrolling && (plate.light > 0.001 || !jelly.isSettled);

  /// Nothing yet, or nothing any more.
  bool get isEmpty => (rows == null) || (!morphing && !motion.expanded);

  Rect get drop => jelly.shape(motion.drop, layout.away);

  /// Where the picture of the rows goes.
  Rect get rowsAt {
    final Rect drop = this.drop;
    final Size size = rows?.size ?? layout.rect.size;
    return Rect.fromCenter(
      center: drop.center,
      width: size.width * drop.width / layout.rect.width * motion.zoom,
      height: size.height * drop.height / layout.rect.height * motion.zoom,
    );
  }

  /// Where the picture of the button's words goes. Its height sets the size, so
  /// the words are not squeezed as it narrows: the edge of the glass closes over
  /// them.
  Rect get wordsAt {
    final Rect left = motion.button;
    final double scale = left.height / math.max(button.height, 1) * motion.zoom;
    final Size size = words?.size ?? button.size;
    return Rect.fromCenter(
      center: left.center,
      width: size.width * scale,
      height: size.height * scale,
    );
  }

  /// The pill under the finger, on the screen.
  Rect pillAt(double scrolled) {
    final Rect rows = rowsAt;
    final double x = rows.width / layout.rect.width;
    final double y = rows.height / layout.rect.height;
    // Stretched out between two rows, it is thinner, as a drop would be.
    final double thin = plate.stretch.clamp(0, 24) * 0.35;
    final double grown = 3 * jelly.press + 4 * (plate.pop - 1);
    return Rect.fromLTRB(
      rows.left + (_MenuLayout.plateInset + thin - grown) * x,
      rows.top + (plate.top - scrolled - grown * 0.6) * y,
      rows.right - (_MenuLayout.plateInset + thin - grown) * x,
      rows.top + (plate.bottom - scrolled + grown * 0.6) * y,
    ).translate(jelly.lean * 5, 0);
  }

  _Writing? get words => _words;
  _Writing? _words;
  set words(_Writing? writing) {
    _words?.dispose();
    _words = writing;
  }

  _Writing? get rows => _rows;
  _Writing? _rows;
  set rows(_Writing? writing) {
    _rows?.dispose();
    _rows = writing;
  }

  /// How far the rows are scrolled.
  double Function() scrolled = () => 0;

  bool get isSettled => jelly.isSettled && plate.isSettled;

  void advance(double seconds) {
    jelly.advance(seconds);
    plate.advance(seconds);
    _choosePicture();
    notifyListeners();
  }

  @override
  void dispose() {
    words = null;
    rows = null;
    pictured.dispose();
    super.dispose();
  }
}

/// The pill of glass over the row under the finger. The end that leads is
/// quicker than the one that follows, so it stretches like a drop on its way to
/// another row, and wobbles as it gets there.
class _Plate {
  final MenuSpring _top = MenuSpring(0);
  final MenuSpring _bottom = MenuSpring(0);
  final MenuSpring _light = MenuSpring.fine(0);
  final MenuSpring _pop = MenuSpring.fine(0);
  bool _shown = false;
  double _height = 0;

  static final MenuSpringSpec _leads = MenuSpringSpec(0.68, 0.22);
  static final MenuSpringSpec _follows = MenuSpringSpec(0.68, 0.36);
  static final MenuSpringSpec _fade = MenuSpringSpec(1, 0.2);
  static final MenuSpringSpec _bounce = MenuSpringSpec(0.5, 0.46);

  double get top => _top.value;
  double get bottom => math.max(_bottom.value, _top.value);
  double get light => _light.value.clamp(0, 1);

  /// 0 as it appears, 1 once it has bounced into place.
  double get pop => _pop.value;

  /// How much taller it is than the row it is going to.
  double get stretch => bottom - top - _height;

  bool get isSettled =>
      _top.isSettled && _bottom.isSettled && _light.isSettled && _pop.isSettled;

  void show(double top, double bottom) {
    _height = bottom - top;
    if (_shown) {
      final bool down = top > _top.target;
      _top.go(top, down ? _follows : _leads);
      _bottom.go(bottom, down ? _leads : _follows);
    } else {
      _top.jumpTo(top);
      _bottom.jumpTo(bottom);
      _pop.jumpTo(0);
    }
    _shown = true;
    _light.go(1, _fade);
    _pop.go(1, _bounce);
  }

  void hide() {
    _shown = false;
    _light.go(0, _fade);
  }

  void advance(double seconds) {
    _top.advance(seconds);
    _bottom.advance(seconds);
    _light.advance(seconds);
    _pop.advance(seconds);
  }
}

/// Keeps its child laid out and painted, so there can be a picture of it, and
/// shows nothing.
@visibleForTesting
class GlassMenuButtonVisibility extends SingleChildRenderObjectWidget {
  const GlassMenuButtonVisibility({
    super.key,
    required this.hidden,
    required super.child,
  });

  final bool hidden;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderHidden(hidden);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderHidden).hidden = hidden;
}

class _RenderHidden extends RenderProxyBox {
  _RenderHidden(this._hidden);

  static const Rect _everywhere = Rect.fromLTRB(-1e5, -1e5, 1e5, 1e5);

  bool _hidden;
  set hidden(bool value) {
    if (value == _hidden) return;
    _hidden = value;
    markNeedsPaint();
  }

  final LayerHandle<ClipRectLayer> _clip = LayerHandle();

  // Always a layer of its own, so that a picture of the page can do without it
  // and nothing has to be painted again.
  @override
  bool get alwaysNeedsCompositing => true;

  @override
  void paint(PaintingContext context, Offset offset) {
    _clip.layer = context.pushClipRect(
      true,
      Offset.zero,
      _hidden ? Rect.zero : _everywhere,
      (context, _) => super.paint(context, offset),
      oldLayer: _clip.layer,
    );
  }

  /// Leaves it out of the next picture taken, or puts it back.
  void _cover(bool covered) =>
      _clip.layer?.clipRect = covered || _hidden ? Rect.zero : _everywhere;

  @override
  void dispose() {
    _clip.layer = null;
    super.dispose();
  }
}

double _mix(double a, double b, double t) => a + (b - a) * t;

/// The menu, its glass and all, in one go. See `menu_glass.frag`.
class _GlassPainter extends CustomPainter {
  _GlassPainter(
    this.scene, {
    required this.shader,
    required this.dark,
    required this.pixel,
    required this.clarity,
  }) : super(repaint: scene);

  final _Scene scene;
  final ui.FragmentShader shader;
  final bool dark;

  /// The size of a pixel, in points.
  final double pixel;

  /// See [GlassMenuPicker.clarity].
  final double clarity;

  /// How many numbers the shader takes.
  static const int uniforms = 61;

  /// How soft a blur looks, from the sharp picture to the blurred one.
  static double _softness(double a, double b) {
    final double sigma = math.sqrt(a * a + b * b) * 0.57735;
    final double left = 1 - (sigma / _Writing.sigma).clamp(0, 1);
    return 1 - left * left;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final _PagePicture? page = scene.page;
    final _Writing? rows = scene.rows;
    if (scene.isEmpty || page == null || rows == null) return;
    final GlassMenuMotion motion = scene.motion;
    final _Writing words = scene.words ?? rows;
    final Rect drop = scene.drop;
    final Rect button = scene.morphing ? motion.button : Rect.zero;
    final Rect all = scene.morphing ? drop.expandToInclude(button) : drop;
    final double t = motion.progress;
    final double solid = scene.morphing ? 1 - motion.plainButton : 1;
    _paintGlass(canvas, page, rows, words, drop, button, all, t, solid);
    if (solid >= 1) return;
    _paintButton(canvas, scene, dark ? Brightness.dark : Brightness.light);
    // Written once, and not faded over: that would dim it half way.
    if (scene.words case final _Writing words) {
      _paintWriting(canvas, words, scene.wordsAt, motion.wordsOpacity);
    }
  }

  void _paintGlass(
    Canvas canvas,
    _PagePicture page,
    _Writing rows,
    _Writing words,
    Rect drop,
    Rect button,
    Rect all,
    double t,
    double solid,
  ) {
    if (solid <= 0) return;
    final GlassMenuMotion motion = scene.motion;
    // How far the shadow falls.
    final double soft = _mix(10, _mix(24, 18, clarity), t);
    final double fall = _mix(4, 8, t);
    final double extent = all.size.shortestSide;
    final double clear = clarity;
    final double depth = scene.morphing
        ? motion.lensDepth * _mix(1, 0.5, clear)
        : 0;
    final bool pictured = scene.pictured.value;

    // The button's own glass, as the navbar mixes it.
    final Color from = Color.alphaBlend(
      GlassNavTheme.actionTint(dark ? Brightness.dark : Brightness.light),
      Color.from(alpha: dark ? 0.16 : 0.05, red: 0, green: 0, blue: 0),
    );
    // The menu's. Its rows have to be read over whatever the page has there.
    final Color to = dark
        ? Color.lerp(const Color(0x75383A41), const Color(0xE01D1E23), clear)!
        : Color.lerp(const Color(0x73FBFBFD), const Color(0xDBFCFCFF), clear)!;
    final Color tint = Color.lerp(from, to, math.min(t * 3, 1))!;

    var i = 0;
    void put(double a, [double? b, double? c, double? d]) {
      shader.setFloat(i++, a);
      if (b != null) shader.setFloat(i++, b);
      if (c != null) shader.setFloat(i++, c);
      if (d != null) shader.setFloat(i++, d);
    }

    void middle(Rect r) =>
        put(r.center.dx, r.center.dy, r.width / 2, r.height / 2);
    void corner(Rect r) => put(r.left, r.top, r.width, r.height);

    middle(drop);
    middle(button);
    put(
      motion.dropRadius,
      button.shortestSide / 2,
      scene.morphing ? motion.neck : 0,
    );
    put(pixel);
    corner(page.rect);
    corner(scene.rowsAt);
    corner(scene.wordsAt);
    put(
      pictured ? motion.rowsOpacity : 0,
      scene.morphing
          ? _softness(motion.rowsBlur, motion.haze) * (1 - clear)
          : 0,
      scene.morphing && solid >= 1 && scene.words != null
          ? motion.wordsOpacity
          : 0,
      _softness(motion.wordsBlur, motion.haze) * (1 - clear),
    );
    put(
      math.max(depth, math.min(extent * 0.25, 24)),
      -math.max(
        depth * _mix(1, 0.7, clear),
        math.min(extent * 0.5, _mix(66, 40, clear)),
      ),
      math.min(1.0, t * t * 1.7),
      depth,
    );
    dark
        ? put(
            _mix(1.3, 1.25, clear),
            _mix(0.125, 0.02, clear),
            _mix(1.125, 1, clear),
            _mix(0.4, 0.65, t) * (1 - clear),
          )
        : put(
            _mix(1.2, 1.15, clear),
            _mix(0.4, 0.12, clear),
            _mix(1.03, 1, clear),
            0,
          );
    put(tint.r, tint.g, tint.b, tint.a);
    put(dark ? 0 : 0.2 * (1 - clear), dark ? 0.2588 : -0.2756, dark ? 1 : 0.55);
    put(soft, dark ? 0.26 * t : _mix(0.11, 0.2, t), fall, solid);
    middle(scene.pillAt(scene.scrolled()));
    put(
      scene.plate.light * motion.rowsOpacity,
      dark ? 0.92 : 0.24,
      dark ? 0.17 : 0.13,
      1,
    );
    put(
      scene.jelly.light.dx,
      scene.jelly.light.dy,
      80,
      scene.jelly.glow * t * (dark ? _mix(1, 0.55, clear) : 0.25),
    );
    put(clear, dark ? 1 : 0);
    assert(i == uniforms);

    void show(int at, ui.Image image) =>
        shader.setImageSampler(at, image, filterQuality: FilterQuality.low);
    show(0, page.sharp);
    show(1, page.soft);
    show(2, rows.sharp);
    show(3, rows.soft ?? rows.sharp);
    show(4, words.sharp);
    show(5, words.soft ?? words.sharp);
    canvas.drawRect(all.inflate(soft * 2 + fall), Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(_GlassPainter old) =>
      dark != old.dark || pixel != old.pixel || clarity != old.clarity;
}

/// The button's glass as it is on the page, for the ends of the movement: the
/// first moment of the menu opening, and the last of it closing.
void _paintButton(Canvas canvas, _Scene scene, Brightness brightness) {
  final double shown = scene.morphing ? scene.motion.plainButton : 0;
  if (shown <= 0.001) return;
  final Rect rect = scene.motion.button;
  final RRect shape = RRect.fromRectAndRadius(
    rect,
    Radius.circular(rect.shortestSide / 2),
  );
  canvas
    ..saveLayer(
      rect.inflate(32),
      Paint()..color = Color.fromRGBO(0, 0, 0, shown),
    )
    ..save()
    ..translate(rect.left, rect.top);
  GlassButtons.shadow(brightness)?.paint(canvas, rect.size);
  canvas
    ..restore()
    ..drawRRect(shape, Paint()..color = GlassButtons.fill(brightness))
    ..drawRRect(
      shape.deflate(0.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..color = GlassButtons.edge(brightness),
    )
    ..restore();
}

void _paintWriting(Canvas canvas, _Writing writing, Rect to, double opacity) {
  if (opacity <= 0.002) return;
  canvas.drawImageRect(
    writing.sharp,
    Rect.fromLTWH(
      0,
      0,
      writing.sharp.width.toDouble(),
      writing.sharp.height.toDouble(),
    ),
    to,
    Paint()
      ..filterQuality = FilterQuality.low
      ..color = Color.fromRGBO(0, 0, 0, opacity),
  );
}

/// The same shapes in one flat colour, for phones without `ClearGlass`.
class _PlainGlassPainter extends CustomPainter {
  _PlainGlassPainter(this.scene, this.brightness) : super(repaint: scene);

  final _Scene scene;
  final Brightness brightness;

  static Path _outline(_Scene scene) {
    RRect capsule(Rect rect, double radius) => RRect.fromRectAndRadius(
      rect,
      Radius.circular(math.min(radius, rect.shortestSide / 2)),
    );
    final Path menu = Path()
      ..addRRect(capsule(scene.drop, scene.motion.dropRadius));
    return scene.morphing
        ? Path.combine(
            PathOperation.union,
            menu,
            Path()..addRRect(capsule(scene.motion.button, double.infinity)),
          )
        : menu;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (scene.isEmpty) return;
    final bool dark = brightness == Brightness.dark;
    final GlassMenuMotion motion = scene.motion;
    final double t = motion.progress;
    final double solid = scene.morphing ? 1 - motion.plainButton : 1;
    final Path path = _outline(scene);
    if (solid < 1) {
      canvas.saveLayer(null, Paint()..color = Color.fromRGBO(0, 0, 0, solid));
    }
    canvas
      ..drawShadow(
        path,
        Colors.black.withValues(alpha: (dark ? 0.6 : 0.35) * t),
        10,
        false,
      )
      ..drawPath(
        path,
        Paint()
          ..color = Color.lerp(
            GlassButtons.fill(brightness),
            dark ? const Color(0xFF2B2C31) : const Color(0xFFFBFBFD),
            math.min(t * 3, 1),
          )!,
      )
      ..drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = GlassButtons.edge(brightness),
      );
    if (solid < 1) canvas.restore();
    _paintButton(canvas, scene, brightness);
    canvas
      ..save()
      ..clipPath(path);
    final double light = scene.plate.light * motion.rowsOpacity;
    if (light > 0.001) {
      final Rect pill = scene.pillAt(scene.scrolled());
      canvas.drawRRect(
        RRect.fromRectAndRadius(pill, Radius.circular(pill.shortestSide / 2)),
        Paint()
          ..color = dark
              ? Color.fromRGBO(235, 235, 245, 0.17 * light)
              : Color.fromRGBO(60, 60, 67, 0.09 * light),
      );
    }
    if (scene.morphing && scene.words != null) {
      _paintWriting(canvas, scene.words!, scene.wordsAt, motion.wordsOpacity);
    }
    if (scene.pictured.value) {
      _paintWriting(canvas, scene.rows!, scene.rowsAt, motion.rowsOpacity);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PlainGlassPainter old) => brightness != old.brightness;
}
