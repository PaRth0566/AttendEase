import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import '../firebase_options.dart';

/// Restores Firebase in parallel with the browser's local-report workspace.
class WebAccountSession {
  WebAccountSession._();

  static final Future<FirebaseAuth?> ready = _restore();

  static final _firstPaint = Completer<void>();

  /// The public header can paint immediately. An explicit sign-in can still
  /// request [ready] as soon as the user presses the button.
  static final Future<FirebaseAuth?> afterStartup =
      _firstPaint.future.then((_) => ready);

  static void finishStartup() => _firstPaint.complete();

  static Future<FirebaseAuth?> _restore() async {
    try {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
      final auth = FirebaseAuth.instance;
      await auth.authStateChanges().first;
      return auth;
    } catch (error) {
      debugPrint('Web account restore skipped: $error');
      return null;
    }
  }
}
