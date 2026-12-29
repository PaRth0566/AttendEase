import 'dart:convert';
import 'dart:js_interop';
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;

// Globals written by the drop handler in web/index.html. It runs outside
// Flutter's view so a file dropped anywhere on the page is caught.
@JS('_flutterDropFileName')
external String? get _dropFileName;

@JS('_flutterDropFileBase64')
external String? get _dropFileBase64;

/// Listens for the page-level drag events index.html re-broadcasts.
class WebDropBridge {
  web.EventListener? _enter;
  web.EventListener? _leave;
  web.EventListener? _drop;

  void attach({
    required VoidCallback onEnter,
    required VoidCallback onLeave,
    required void Function(String name, Uint8List bytes) onDrop,
  }) {
    detach();
    _enter = ((web.Event _) => onEnter()).toJS;
    _leave = ((web.Event _) => onLeave()).toJS;
    _drop = ((web.Event _) {
      final name = _dropFileName;
      final data = _dropFileBase64;
      if (name == null || data == null || data.isEmpty) return;
      try {
        onDrop(name, base64Decode(data));
      } catch (e) {
        debugPrint('Dropped file unreadable: $e');
      }
    }).toJS;
    web.window.addEventListener('flutter_drag_enter', _enter!);
    web.window.addEventListener('flutter_drag_leave', _leave!);
    web.window.addEventListener('flutter_file_dropped', _drop!);
  }

  void detach() {
    if (_enter != null) {
      web.window.removeEventListener('flutter_drag_enter', _enter!);
    }
    if (_leave != null) {
      web.window.removeEventListener('flutter_drag_leave', _leave!);
    }
    if (_drop != null) {
      web.window.removeEventListener('flutter_file_dropped', _drop!);
    }
    _enter = _leave = _drop = null;
  }
}

/// True when this page is open in a browser on an Android device.
bool isAndroidBrowser() =>
    web.window.navigator.userAgent.toLowerCase().contains('android');

void reopenWebPage([String? path]) {
  if (path == null) {
    web.window.location.reload();
  } else {
    web.window.location.assign(path);
  }
}

/// Keep the HTML background and browser chrome aligned with Flutter.
void setWebDocumentMode(String mode) {
  web.window.dispatchEvent(
    web.CustomEvent('attendease-mode', web.CustomEventInit(detail: mode.toJS)),
  );
}

/// A static page or another tab can change the same saved preference.
VoidCallback watchWebDocumentMode(ValueChanged<String> onChanged) {
  final listener = ((web.CustomEvent event) {
    final mode = event.detail;
    if (mode != null && mode.isA<JSString>()) {
      onChanged((mode as JSString).toDart);
    }
  }).toJS;
  web.window.addEventListener('attendease-external-mode', listener);
  return () =>
      web.window.removeEventListener('attendease-external-mode', listener);
}

/// A tab can become visible or be restored without receiving window focus.
VoidCallback watchWebViewRestored(VoidCallback onRestored) {
  final listener = ((web.Event _) => onRestored()).toJS;
  web.window.addEventListener('attendease-view-restored', listener);
  return () =>
      web.window.removeEventListener('attendease-view-restored', listener);
}

@JS('attendEaseRevealView')
external JSFunction? get _revealView;

/// Opens a new theme as a circle from [from], or fades it in without one, the
/// way the static pages do. The browser shows the old page until [update] has
/// drawn the new one. Null, with nothing done, where the browser or the device
/// should just switch.
Future<void>? revealWebTheme(Rect? from, Future<void> Function() update) {
  final reveal = _revealView;
  if (reveal == null) return null;
  final rect = from == null
      ? null
      : web.DOMRect(from.left, from.top, from.width, from.height);
  final shown = reveal.callAsFunction(null, rect, (() => update().toJS).toJS);
  return shown.isA<JSPromise>() ? (shown! as JSPromise).toDart : null;
}

// Only fixed phase names are recorded locally. Never include a route or data.
void markWebStartup(String phase) {
  try {
    web.window.performance.mark('attendease-$phase');
  } catch (_) {
    // Timing instrumentation is optional.
  }
}

void notifyWebBootFailed() {
  web.window.dispatchEvent(web.Event('attendease-boot-failed'));
}

void notifyWebViewReady() {
  web.window.dispatchEvent(web.Event('attendease-view-ready'));
}

bool prefersLightweightWebEffects() =>
    web.document.documentElement?.getAttribute('data-attendease-effects') ==
    'lightweight';

VoidCallback watchWebEffects(VoidCallback onChanged) {
  final listener = ((web.Event _) => onChanged()).toJS;
  web.window.addEventListener('attendease-effects-changed', listener);
  return () =>
      web.window.removeEventListener('attendease-effects-changed', listener);
}

/// Synchronizes a Flutter modal/bottom-sheet with the browser history stack.
///
/// On mobile browsers, the system back button or edge swipe triggers the
/// browser's native `history.back()`. Without this, the browser pops the
/// underlying page URL (e.g. from `/web/calendar` back to `/web/dashboard`),
/// causing the background page to navigate while leaving the sheet open.
///
/// By pushing a dummy history entry when a modal opens:
/// 1. A back press pops the dummy entry instead of the real page route.
/// 2. The `popstate` event is caught to dismiss the Flutter modal sheet.
/// 3. If dismissed by user interaction instead, the dummy entry is popped cleanly.
class WebModalHistory {
  final VoidCallback _closeModal;
  web.EventListener? _listener;
  bool _poppedByBrowser = false;
  bool _disposed = false;

  WebModalHistory(this._closeModal) {
    if (!kIsWeb) return;
    try {
      web.window.history.pushState(
        'attendease_modal'.toJS,
        '',
        web.window.location.href,
      );

      _listener = ((web.Event _) {
        if (_disposed) return;
        _poppedByBrowser = true;
        _closeModal();
      }).toJS;

      web.window.addEventListener('popstate', _listener!);
    } catch (e) {
      debugPrint('WebModalHistory error: $e');
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (!kIsWeb) return;
    try {
      if (_listener != null) {
        web.window.removeEventListener('popstate', _listener!);
        _listener = null;
      }
      if (!_poppedByBrowser) {
        web.window.history.back();
      }
    } catch (e) {
      debugPrint('WebModalHistory dispose error: $e');
    }
  }
}
