import 'dart:io' show File, Platform;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:flutter/foundation.dart' show kIsWeb, debugPrint;
import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../database/db_helper.dart';
import '../router/app_router.dart';
import 'auto_refresh_service.dart';
import 'haptics.dart';
import 'sounds.dart';
import 'cloud_sync_service.dart';
import 'notification_service.dart';
import 'local_data_reset_service.dart';
import 'incoming_pdf_service.dart';
import 'portal/portal_credentials_store.dart';
import 'scheduled_fetch_service.dart';
import 'web_report_store.dart';

/// A sign-in failure with a message that is safe to show to the user directly.
///
/// Google Sign-In on Android fails for a handful of genuinely different
/// reasons, and the platform reports most of them as an opaque
/// `PlatformException`. Collapsing them all into "Google Sign-In failed"
/// makes a misconfigured SHA-1 (which needs a Firebase Console change)
/// indistinguishable from flaky wifi (which needs nothing). [code] is
/// retained for logging; [message] is what the UI shows.
class AuthFailure implements Exception {
  final String message;
  final String code;
  const AuthFailure(this.code, this.message);
  @override
  String toString() => '$code: $message';
}

class AuthService {
  // The OAuth 2.0 *web* client ID is the audience Firebase expects in the
  // Google ID token. It is public configuration, and passing it explicitly
  // keeps Android sign-in working even when the generated
  // `default_web_client_id` resource is unavailable in a build variant.
  static const String googleServerClientId =
      '645842511929-jr72m5715907vmh716ja48eer2k4dgto.apps.googleusercontent.com';

  final FirebaseAuth _auth = FirebaseAuth.instance;
  final GoogleSignIn _googleSignIn = GoogleSignIn(
    serverClientId: googleServerClientId,
  );

  User? get currentUser => _auth.currentUser;

  // ✅ NEW: Get current user ID easily
  String? get currentUserId => _auth.currentUser?.uid;

  Future<void> _signOutGoogleProvider() async {
    // Web Google login uses FirebaseAuth.signInWithPopup(), not this plugin.
    if (kIsWeb) return;
    await _googleSignIn.signOut();
  }

  /// Sentinel used to signal "the user backed out of the Google chooser".
  /// This is not an error and must not surface a message.
  static const cancelledCode = 'cancelled';

  static Future<void>? _activeSignOut;

  static bool get isSigningOut => _activeSignOut != null;

  static Future<void> waitForSignOut() async {
    try {
      await _activeSignOut;
    } catch (_) {
      // The caller that initiated sign-out handles provider errors.
    }
  }

  // 1. SIGN IN WITH GOOGLE
  Future<User?> signInWithGoogle() async {
    try {
      if (kIsWeb) {
        // Use Firebase native web popup flow
        final GoogleAuthProvider googleProvider = GoogleAuthProvider();
        // Force account selection every time
        googleProvider.setCustomParameters({'prompt': 'select_account'});
        final UserCredential userCredential = await _auth.signInWithPopup(
          googleProvider,
        );
        return userCredential.user;
      }

      // ── Mobile flow ───────────────────────────────────────────────
      // Sign out of the Google SDK first so the account chooser always
      // appears rather than silently reusing the last account.
      try {
        await _googleSignIn.signOut();
      } catch (_) {
        // A failed pre-emptive sign-out must not block a fresh sign-in.
      }

      final GoogleSignInAccount? googleUser = await _googleSignIn.signIn();
      // Null means the user dismissed the account picker.
      if (googleUser == null) {
        throw const AuthFailure(cancelledCode, 'Sign-in cancelled.');
      }

      final GoogleSignInAuthentication googleAuth =
          await googleUser.authentication;

      // Firebase requires the idToken. If Google returns an account but no
      // idToken, the OAuth client is misconfigured — surface that plainly
      // instead of letting Firebase reject a null credential later.
      if (googleAuth.idToken == null) {
        throw const AuthFailure(
          'missing-id-token',
          'Google did not return a sign-in token. '
              'The app\'s Google configuration is incomplete.',
        );
      }

      final AuthCredential credential = GoogleAuthProvider.credential(
        accessToken: googleAuth.accessToken,
        idToken: googleAuth.idToken,
      );

      final UserCredential userCredential = await _auth.signInWithCredential(
        credential,
      );
      return userCredential.user;
    } on AuthFailure {
      rethrow;
    } on PlatformException catch (e) {
      debugPrint('Google Auth PlatformException: ${e.code} ${e.message}');
      throw AuthFailure(e.code, _googleErrorMessage(e));
    } on FirebaseAuthException catch (e) {
      debugPrint('Google Auth FirebaseAuthException: ${e.code}');
      throw AuthFailure(e.code, _firebaseGoogleMessage(e));
    } catch (e) {
      debugPrint('Google Auth Error: ${e.runtimeType} $e');
      throw const AuthFailure(
        'unknown',
        'Google Sign-In failed. Please try again.',
      );
    }
  }

  /// Maps a `google_sign_in` platform error to an actionable message.
  ///
  /// Code `10` is DEVELOPER_ERROR: the SHA-1 of the certificate signing this
  /// build is not registered against this package name in the Firebase
  /// project, so Play Services refuses the request. It is by far the most
  /// common cause and no amount of retrying fixes it, so the message says so
  /// rather than inviting the user to try again forever.
  static String _googleErrorMessage(PlatformException e) {
    switch (e.code) {
      case 'sign_in_canceled':
      case 'sign_in_cancelled':
        return 'Sign-in cancelled.';
      case 'network_error':
        return 'Network error during Google Sign-In. Check your connection.';
      case 'sign_in_required':
        return 'No Google account available. Add one in device settings.';
      case '10':
      case 'sign_in_failed':
        // The raw message usually embeds the ApiException status code.
        if (e.message?.contains('10:') == true ||
            e.message?.contains('DEVELOPER_ERROR') == true ||
            e.code == '10') {
          return 'Google Sign-In is not configured for this build '
              '(certificate not registered). Please use email sign-in, '
              'or reinstall the official release.';
        }
        if (e.message?.contains('12500') == true) {
          return 'Google Play Services needs an update on this device.';
        }
        if (e.message?.contains('7:') == true) {
          return 'Network error during Google Sign-In. Check your connection.';
        }
        return 'Google Sign-In failed. Please try again.';
      default:
        return 'Google Sign-In failed. Please try again.';
    }
  }

  static String _firebaseGoogleMessage(FirebaseAuthException e) {
    switch (e.code) {
      case 'account-exists-with-different-credential':
        return 'An account already exists with this email. '
            'Sign in with your email and password instead.';
      case 'invalid-credential':
        return 'Google rejected the sign-in token. Please try again.';
      case 'user-disabled':
        return 'This account has been disabled.';
      case 'network-request-failed':
        return 'Network error. Check your connection and try again.';
      case 'operation-not-allowed':
        return 'Google Sign-In is not enabled for this app.';
      default:
        return e.message ?? 'Google Sign-In failed. Please try again.';
    }
  }

  // 2. SIGN IN WITH EMAIL & PASSWORD
  Future<User?> signInWithEmail(String email, String password) async {
    try {
      final UserCredential userCredential = await _auth
          .signInWithEmailAndPassword(email: email.trim(), password: password);
      final user = userCredential.user;
      if (user != null && !user.emailVerified) {
        // Re-check against the server before rejecting: `emailVerified` on a
        // cached user object can be stale if they verified on another device
        // since the token was minted.
        try {
          await user.reload();
        } catch (_) {
          // If the refresh fails, fall through to the cached value.
        }
        final refreshed = _auth.currentUser;
        if (refreshed != null && !refreshed.emailVerified) {
          // Send a fresh verification link before signing out, so the user has
          // something actionable rather than a dead end. Best-effort: a
          // throttled send must not mask the real reason for the rejection.
          try {
            await refreshed.sendEmailVerification();
          } catch (_) {}
          await _auth.signOut();
          throw FirebaseAuthException(
            code: 'email-not-verified',
            message:
                'Please verify your email before logging in. '
                'We just sent a new verification link to ${email.trim()}.',
          );
        }
        return refreshed;
      }
      return user;
    } catch (e) {
      debugPrint("Email Login Error: ${e.runtimeType}");
      rethrow;
    }
  }

  // 3. SIGN UP WITH NEW EMAIL & PASSWORD
  //
  /// [verificationSent] is false when the account was made but its email could
  /// not go out. That is not a failed sign-up: reporting it as one sent people
  /// back to a form that then said their account already existed.
  Future<({User? user, bool verificationSent})> signUpWithEmail(
    String email,
    String password,
  ) async {
    try {
      final UserCredential userCredential = await _auth
          .createUserWithEmailAndPassword(
            email: email.trim(),
            password: password,
          );

      // Automatically send a verification email
      var verificationSent = false;
      try {
        await userCredential.user?.sendEmailVerification();
        verificationSent = true;
      } catch (e) {
        debugPrint('Verification email failed: ${e.runtimeType}');
      }

      return (user: userCredential.user, verificationSent: verificationSent);
    } catch (e) {
      debugPrint("Email Signup Error: ${e.runtimeType}");
      rethrow;
    }
  }

  // 4. FORGOT PASSWORD
  Future<void> sendPasswordResetEmail(String email) async {
    try {
      await _auth.sendPasswordResetEmail(email: email.trim());
    } catch (e) {
      debugPrint("Password Reset Error: ${e.runtimeType}");
      rethrow;
    }
  }

  // 5. SIGN OUT
  //
  /// Local data is wiped so one account's attendance cannot leak into the next
  /// account signed in on this device. That wipe is destructive, so the caller
  /// is expected to have flushed anything unsynced to the cloud first — see
  /// the backup step in the profile screen's sign-out handler. Guests have no
  /// cloud copy by definition, so their data is genuinely gone; the UI warns
  /// them before calling this.
  ///
  /// Everything this device holds for the account goes: the SQLite database
  /// (rows and the freed pages they leave behind), account preferences, the SVKM
  /// portal id + password in the keystore, the nightly fetch job, posted
  /// notifications and any PDF copies in the cache. A guest's anonymous
  /// Firebase account is deleted as well, since nothing can sign back into it.
  Future<void> signOut({bool allowUnsyncedForecast = false}) => _finishAccountSession(
    deleteAccount: false, allowUnsyncedForecast: allowUnsyncedForecast,
  );

  /// Firebase validates recent authentication before deleting the account.
  /// The Auth deletion trigger removes the server data after it succeeds.
  Future<void> deleteAccount() => _finishAccountSession(deleteAccount: true);

  static const _accountStorageKey = 'local_account_storage';
  static const _cleanupRequired = 'cleanup-required';
  static const _storageEmpty = 'empty';
  static Future<void> _storageWork = Future.value();
  static const _localInstall = MethodChannel(
    'com.parthm.attendease/local_install',
  );
  static Future<void>? _installCheck;

  /// A guest restored by Android backup belongs to another installation.
  /// Verify the install before routing can adopt or read its local records.
  static Future<void> checkAndroidGuestInstall(FirebaseAuth auth) async {
    if (kIsWeb || !Platform.isAndroid) return;
    final check = _installCheck ??= _checkAndroidGuestInstall(auth);
    try {
      await check;
    } catch (_) {
      if (identical(_installCheck, check)) _installCheck = null;
      rethrow;
    }
  }

  static Future<void> _checkAndroidGuestInstall(FirebaseAuth auth) async {
    final firstLaunch =
        await _localInstall.invokeMethod<bool>('isFirstInstallLaunch') ?? false;
    if (firstLaunch) {
      final restoredUser = await auth.authStateChanges().first;
      if (restoredUser == null || restoredUser.isAnonymous) {
        await _withAccountStorage((prefs) async {
          final current = auth.currentUser;
          if (current?.uid != restoredUser?.uid ||
              current?.isAnonymous == false) {
            return;
          }
          await _setStorageState(prefs, _cleanupRequired);
          if (current != null) await auth.signOut();
          AppRouter.invalidateDataCache();
        });
      }
    }
    await _localInstall.invokeMethod<void>('markInstallChecked');
  }

  // Coordinate redirects, login and logout that share a database in this app.
  static Future<void> _withAccountStorage(
    Future<void> Function(SharedPreferences) action,
  ) {
    final operation = _storageWork.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      await action(prefs);
    });
    _storageWork = operation.then<void>((_) {}, onError: (Object _) {});
    return operation;
  }

  static Future<void> _setStorageState(
    SharedPreferences prefs,
    String state,
  ) async {
    if (!await prefs.setString(_accountStorageKey, state)) {
      throw StateError('Could not record the local account owner.');
    }
  }

  /// A signed-out launch must never adopt an earlier account's unmarked data.
  static Future<void> markSignedOutStorage() =>
      _withAccountStorage((prefs) async {
        if (!prefs.containsKey(_accountStorageKey)) {
          await _setStorageState(prefs, _cleanupRequired);
        }
      });

  /// Before any signed-in page or restore can read or write the shared store,
  /// verify its owner. An active session at upgrade can adopt its legacy data.
  static Future<void> prepareLocalAccount(
    String uid, {
    bool adoptLegacy = true,
    bool Function()? isCurrent,
  }) => _withAccountStorage((prefs) async {
    if (isCurrent?.call() == false) return;
    final owner = 'owner:$uid';
    final state = prefs.getString(_accountStorageKey);
    if (state == owner) return;
    if (state != _storageEmpty && (state != null || !adoptLegacy)) {
      await _setStorageState(prefs, _cleanupRequired);
      await _clearLocalAccountData(prefs);
    }
    if (isCurrent?.call() == false) return;
    await _setStorageState(prefs, owner);
    AppRouter.invalidateDataCache();
  });

  /// Whether someone was signed in here last time. Lets the website's front
  /// door skip waiting for Firebase when nobody was.
  static Future<bool> hasLocalAccount() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_accountStorageKey)?.startsWith('owner:') ?? false;
  }

  static Future<bool> matchesLocalAccount(String uid) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return prefs.getString(_accountStorageKey) == 'owner:$uid';
  }

  Future<void> _finishAccountSession({required bool deleteAccount, bool allowUnsyncedForecast = false}) async {
    final pending = _activeSignOut;
    if (pending != null) {
      if (deleteAccount) {
        throw StateError('Account cleanup is already in progress.');
      }
      return pending;
    }

    final user = _auth.currentUser;
    final operation = _withAccountStorage((prefs) async {
      if (_auth.currentUser?.uid != user?.uid) {
        throw StateError('The signed-in account changed.');
      }
      if (!deleteAccount && !allowUnsyncedForecast &&
          user?.emailVerified == true &&
          !await CloudSyncService().flushForecastDates()) {
        throw const AuthFailure('forecast_sync', 'Your tentative end date could not sync. Try again before logging out.');
      }
      final previousState = prefs.getString(_accountStorageKey);
      await _setStorageState(prefs, _cleanupRequired);
      try {
        if (deleteAccount && user != null) {
          await user.delete();
        } else if (user?.isAnonymous == true) {
          try {
            await user!.delete().timeout(const Duration(seconds: 10));
          } catch (error) {
            debugPrint('Guest account deletion failed: ${error.runtimeType}');
          }
        }
        try {
          await _signOutGoogleProvider().timeout(const Duration(seconds: 5));
        } catch (error) {
          debugPrint('Google sign-out failed: ${error.runtimeType}');
        }
        final current = _auth.currentUser;
        if (current == null || current.uid == user?.uid) await _auth.signOut();
      } catch (_) {
        if (user != null && _auth.currentUser?.uid == user.uid) {
          await _setStorageState(prefs, previousState ?? 'owner:${user.uid}');
        }
        rethrow;
      }

      AppRouter.invalidateDataCache();
      IncomingPdfService.instance.takeHeld();
      IncomingPdfService.instance.onPdfReceived.value = null;
      await _clearLocalAccountData(prefs);
      await _setStorageState(prefs, _storageEmpty);
    });
    _activeSignOut = operation;
    try {
      await operation;
    } finally {
      _activeSignOut = null;
    }
  }

  static Future<void> _clearLocalAccountData(SharedPreferences prefs) async {
    if (!kIsWeb) {
      await AutoRefreshService.abandonRuns();
      await ScheduledFetchService.disable();
      await const PortalCredentialsStore().wipe();
      await NotificationService.cancelAll();
      await _deleteCachedPdfs();
    }
    final db = await DBHelper.instance.database;
    await db.transaction((txn) async {
      await LocalDataResetService.clearAcademicRows(txn);
      await txn.delete('sqlite_sequence');
    });
    await db.execute('VACUUM');
    await clearAccountPreferences(prefs);
  }

  static Future<void> clearAccountPreferences(
    SharedPreferences prefs, {
    bool preserveBrowserPreferences = kIsWeb,
  }) async {
    await prefs.reload();
    final protectedKeys = {
      _accountStorageKey,
      // How this phone should feel, not whose account is on it.
      ...Haptics.preferenceKeys,
      Sounds.preferenceKey,
      if (preserveBrowserPreferences) ...WebReportStore.browserPreferenceKeys,
    };
    final accountKeys = prefs.getKeys().difference(protectedKeys);
    final results = await Future.wait(accountKeys.map(prefs.remove));
    if (results.contains(false)) {
      throw StateError('Could not clear the local account preferences.');
    }
  }

  /// Deletes attendance PDFs left in the app's cache: copies made for the
  /// share sheet, files the picker copied in, and shared-in reports. Only
  /// `.pdf` files, so caches other plugins rely on are left alone. Reports the
  /// user saved to Downloads are theirs and are not touched.
  static Future<void> _deleteCachedPdfs() async {
    if (kIsWeb) return;
    try {
      final dir = await getTemporaryDirectory();
      await for (final entity in dir.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is File && entity.path.toLowerCase().endsWith('.pdf')) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    } catch (e) {
      debugPrint('Failed to clear cached PDFs on logout: ${e.runtimeType}');
    }
  }

  Future<User?> signInGuest() async {
    try {
      if (_auth.currentUser != null) return null;

      // Firebase can persist the guest before the login screen finishes. Stage
      // the ownership check first so a restart cannot adopt unclaimed records.
      await markSignedOutStorage();
      if (_auth.currentUser != null) return null;
      final result = await _auth.signInAnonymously();
      return result.user;
    } catch (e) {
      debugPrint("Error signing in anonymously: ${e.runtimeType}");
      return null;
    }
  }
}
