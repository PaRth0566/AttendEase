import 'dart:convert';
import 'dart:js_interop';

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
