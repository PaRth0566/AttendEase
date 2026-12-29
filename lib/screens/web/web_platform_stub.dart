import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';

/// No-op outside the browser. See `web_platform_web.dart`.
class WebDropBridge {
  void attach({
    required VoidCallback onEnter,
    required VoidCallback onLeave,
    required void Function(String name, Uint8List bytes) onDrop,
  }) {}

  void detach() {}
}

/// Never true outside the browser.
bool isAndroidBrowser() => false;

void reopenWebPage([String? path]) {}

void setWebDocumentMode(String mode) {}

VoidCallback watchWebDocumentMode(ValueChanged<String> onChanged) => () {};

VoidCallback watchWebViewRestored(VoidCallback onRestored) => () {};

/// Null outside the browser, where the theme just changes.
Future<void>? revealWebTheme(Rect? from, Future<void> Function() update) => null;

void markWebStartup(String phase) {}

void notifyWebBootFailed() {}

void notifyWebViewReady() {}

bool prefersLightweightWebEffects() => false;

VoidCallback watchWebEffects(VoidCallback onChanged) => () {};

/// No-op outside the browser. See `web_platform_web.dart`.
class WebModalHistory {
  WebModalHistory(VoidCallback closeModal);
  void dispose() {}
}
