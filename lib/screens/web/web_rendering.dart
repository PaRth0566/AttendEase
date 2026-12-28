import 'package:flutter/widgets.dart';

import 'web_platform.dart';

/// Shares the browser's rendering preference with both web experiences.
class WebRendering extends StatefulWidget {
  const WebRendering({super.key, required this.child, this.lightweight});

  @visibleForTesting
  final bool? lightweight;
  final Widget child;

  static bool lightweightOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_WebEffects>()?.lightweight ??
      false;

  static Duration duration(BuildContext context, Duration normal) {
    if (MediaQuery.disableAnimationsOf(context)) return Duration.zero;
    return normal;
  }

  @override
  State<WebRendering> createState() => _WebRenderingState();
}

class _WebRenderingState extends State<WebRendering> {
  late bool _lightweight = prefersLightweightWebEffects();
  late final VoidCallback _unsubscribe;

  @override
  void initState() {
    super.initState();
    _unsubscribe = watchWebEffects(() {
      final next = prefersLightweightWebEffects();
      if (_lightweight != next) setState(() => _lightweight = next);
    });
  }

  @override
  void dispose() {
    _unsubscribe();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lightweight = widget.lightweight ?? _lightweight;
    final media = MediaQuery.of(context);
    // Account routes and shared controls already honor Flutter's motion flag.
    return _WebEffects(
      lightweight: lightweight,
      child: MediaQuery(
        data: lightweight ? media.copyWith(disableAnimations: true) : media,
        child: widget.child,
      ),
    );
  }
}

class _WebEffects extends InheritedWidget {
  const _WebEffects({required this.lightweight, required super.child});

  final bool lightweight;

  @override
  bool updateShouldNotify(_WebEffects oldWidget) =>
      lightweight != oldWidget.lightweight;
}
