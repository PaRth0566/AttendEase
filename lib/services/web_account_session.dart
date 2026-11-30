import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import '../firebase_options.dart';

/// Restores Firebase in parallel with the browser's local-report workspace.
class WebAccountSession {
  WebAccountSession._();

  static final Future<FirebaseAuth?> ready = _restore();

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
