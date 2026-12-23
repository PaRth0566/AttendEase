import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import '../../database/db_helper.dart';
import '../../router/app_router.dart';
import '../../router/web_routes.dart';
import '../../services/auth_service.dart';
import '../../services/cloud_sync_service.dart';
import '../../services/haptics.dart';
import '../../theme/app_dimens.dart';
import '../../theme/container_transform.dart';
import '../../utils/db_utils.dart';
import '../../widgets/terms_notice.dart';
import 'package:go_router/go_router.dart';
import '../../widgets/app_tooltip.dart';
import '../setup/restore_failed_screen.dart';
import '../web/web_account_navigation.dart';

/// Which sign-in path is currently in flight. Used to scope the loading
/// spinner to the button the user actually pressed, and to disable the other
/// buttons for the duration without showing them a spinner.
enum _LoadingAction { email, google, guest }

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final AuthService _authService = AuthService();
  final CloudSyncService _syncService = CloudSyncService();

  // Track which sign-in action is currently loading (if any).
  // Prevents the spinner from appearing on the wrong button when Guest is
  // tapped but the Log In button shows the indicator.
  _LoadingAction? _loadingAction;
  bool _obscurePassword = true;

  /// True while any sign-in path is in flight — used to disable every button
  /// and raise the modal barrier, regardless of which action is loading.
  bool get _isLoading => _loadingAction != null;

  // ── Login throttling ──────────────────────────────────────
  static const int _maxAttempts = 5;
  static const int _lockoutSeconds = 60;
  int _failedAttempts = 0;
  DateTime? _lockoutUntil;
  Timer? _lockoutTimer;
  int _lockoutRemaining = 0;

  bool get _isLockedOut =>
      _lockoutUntil != null && DateTime.now().isBefore(_lockoutUntil!);

  void _startLockout() {
    _lockoutUntil = DateTime.now().add(
      const Duration(seconds: _lockoutSeconds),
    );
    _lockoutRemaining = _lockoutSeconds;
    _lockoutTimer?.cancel();
    _lockoutTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() {
        _lockoutRemaining--;
        if (_lockoutRemaining <= 0) {
          _lockoutUntil = null;
          _failedAttempts = 0;
          timer.cancel();
        }
      });
    });
  }

  void _recordFailedAttempt() {
    _failedAttempts++;
    if (_failedAttempts >= _maxAttempts) {
      _startLockout();
    }
  }

  @override
  void dispose() {
    _lockoutTimer?.cancel();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _handlePostLogin(User? user) async {
    if (user == null) {
      if (mounted) setState(() => _loadingAction = null);
      return;
    }

    // A new UID just signed in. Any "has setup data?" answer the router cached
    // for a previous session (or for the pre-login empty state) is now stale —
    // clear it so the router re-checks this user's data instead of bouncing
    // them on the old answer.
    AppRouter.invalidateDataCache();

    try {
      await AuthService.prepareLocalAccount(
        user.uid,
        adoptLegacy: false,
        isCurrent: () => FirebaseAuth.instance.currentUser?.uid == user.uid,
      );
    } catch (_) {
      if (mounted) context.go(AppRouter.accountStoragePath);
      return;
    }
    if (FirebaseAuth.instance.currentUser?.uid != user.uid) return;

    final creationTime = user.metadata.creationTime;
    final lastSignIn = user.metadata.lastSignInTime;
    bool isBrandNewUser = false;

    if (user.isAnonymous && creationTime != null) {
      final daysSinceCreation = DateTime.now().difference(creationTime).inDays;
      if (daysSinceCreation >= 30) {
        try {
          await _authService.deleteAccount();
        } catch (_) {}

        if (!mounted) return;
        setState(() => _loadingAction = null);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Guest session expired (>30 days). Your guest app data was deleted.',
              ),
              duration: Duration(seconds: 4),
            ),
          );
        }
        return;
      }
    }

    if (kIsWeb) {
      if (!mounted) return;
      Router.neglect(context, () => context.go(WebRoutes.accountDashboard));
      return;
    }

    if (creationTime != null && lastSignIn != null) {
      final difference = lastSignIn.difference(creationTime).inSeconds.abs();
      isBrandNewUser = difference < 5;
    }

    if (isBrandNewUser) {
      if (!mounted) return;
      setState(() => _loadingAction = null);
      context.go('/setup');
      return;
    }

    final outcome = await _syncService.restoreDataFromCloud();
    bool hasRestored = outcome == RestoreOutcome.restored;

    // Check for pending email transfer data (from "Change Email" flow)
    if (outcome == RestoreOutcome.noData && user.email != null) {
      try {
        final transferId = user.uid; // Secured: lookup by UID
        final transferDoc = await FirebaseFirestore.instance
            .collection('data_transfers')
            .doc(transferId)
            .get();

        if (transferDoc.exists && transferDoc.data() != null) {
          final data = transferDoc.data()!;
          final db = kIsWeb ? null : await DBHelper.instance.database;
          final prefs = await SharedPreferences.getInstance();

          // Restore SharedPreferences
          final Map<String, dynamic> prefsData = data['preferences'] ?? {};
          for (var entry in prefsData.entries) {
            if (!CloudSyncService.isPrefKeyAllowed(entry.key)) continue;
            final value = entry.value;
            if (value is String) {
              await prefs.setString(entry.key, value);
            } else if (value is bool) {
              await prefs.setBool(entry.key, value);
            } else if (value is int) {
              await prefs.setInt(entry.key, value);
            } else if (value is double) {
              await prefs.setDouble(entry.key, value);
            } else if (value is num) {
              if (value == value.toInt()) {
                await prefs.setInt(entry.key, value.toInt());
              } else {
                await prefs.setDouble(entry.key, value.toDouble());
              }
            }
          }

          // Restore SQLite data (sanitize Firestore num types)
          if (!kIsWeb && db != null) {
            await db.delete('subjects');
            await db.delete('timetable');
            await db.delete('attendance_records');

            for (var row in (data['subjects'] as List<dynamic>? ?? [])) {
              await db.insert(
                'subjects',
                DbUtils.sanitizeRow(Map<String, dynamic>.from(row)),
                conflictAlgorithm: ConflictAlgorithm.replace,
              );
            }
            for (var row in (data['timetable'] as List<dynamic>? ?? [])) {
              await db.insert(
                'timetable',
                DbUtils.sanitizeRow(Map<String, dynamic>.from(row)),
                conflictAlgorithm: ConflictAlgorithm.replace,
              );
            }
            for (var row
                in (data['attendance_records'] as List<dynamic>? ?? [])) {
              await db.insert(
                'attendance_records',
                DbUtils.sanitizeRow(Map<String, dynamic>.from(row)),
                conflictAlgorithm: ConflictAlgorithm.replace,
              );
            }
          }

          // Also backup to the new user's Firestore doc so future logins work
          await _syncService.backupDataToCloud();

          // Delete the transfer document — it's been consumed
          await FirebaseFirestore.instance
              .collection('data_transfers')
              .doc(transferId)
              .delete();

          hasRestored = true;
        }
      } catch (e) {
        debugPrint('Transfer restore error: $e');
      }
    }

    // Also check if local data already exists on this device
    bool hasLocalData = false;
    if (!hasRestored && !kIsWeb) {
      try {
        final db = await DBHelper.instance.database;
        final subjects = await db.query('subjects', limit: 1);
        hasLocalData = subjects.isNotEmpty;
      } catch (_) {}
    }

    if (!mounted) return;
    setState(() => _loadingAction = null);

    if (hasRestored || hasLocalData) {
      context.go('/app/dashboard');
    } else if (outcome == RestoreOutcome.failed) {
      context.go(RestoreFailedScreen.routePath);
    } else {
      context.go('/setup');
    }
  }

  Future<void> _loginWithEmail() async {
    if (_emailController.text.trim().isEmpty ||
        _passwordController.text.isEmpty) {
      Haptics.error();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter both your email and password.'),
        ),
      );
      return;
    }

    if (!kIsWeb) {
      final List<ConnectivityResult> connectivityResult = await (Connectivity()
          .checkConnectivity());
      if (connectivityResult.contains(ConnectivityResult.none)) {
        if (mounted) {
          Haptics.error();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'No internet connection. Please connect to log in.',
              ),
            ),
          );
        }
        return;
      }
    }

    setState(() => _loadingAction = _LoadingAction.email);
    try {
      User? user = await _authService.signInWithEmail(
        _emailController.text.trim(),
        _passwordController.text,
      );
      _failedAttempts = 0; // Reset on success
      await _handlePostLogin(user);
    } on FirebaseAuthException catch (e) {
      if (mounted) setState(() => _loadingAction = null);
      // An unverified email is a state, not a bad credential — it must not
      // count toward the lockout or the user gets locked out of the very
      // screen that tells them to check their inbox.
      if (e.code != 'email-not-verified') {
        _recordFailedAttempt();
      }

      String errorMessage = 'An error occurred. Please try again.';

      if (e.code == 'user-not-found' ||
          e.code == 'wrong-password' ||
          e.code == 'invalid-credential') {
        errorMessage = 'Email or password incorrect please verify.';
      } else if (e.code == 'invalid-email') {
        errorMessage = 'The email address is not formatted correctly.';
      } else if (e.code == 'user-disabled') {
        errorMessage = 'This account has been disabled.';
      } else if (e.code == 'too-many-requests') {
        errorMessage =
            'Too many attempts. Please wait a few minutes and try again.';
      } else if (e.code == 'network-request-failed') {
        errorMessage = 'Network error. Check your connection and try again.';
      } else {
        errorMessage = e.message ?? errorMessage;
      }

      if (mounted) {
        Haptics.error();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(errorMessage),
            duration: const Duration(seconds: 5),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loadingAction = null);
        Haptics.error();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Login failed. Please try again.')),
        );
      }
    }
  }

  Future<void> _loginWithGoogle() async {
    if (_isLoading) return;
    if (!kIsWeb) {
      final List<ConnectivityResult> connectivityResult = await (Connectivity()
          .checkConnectivity());
      if (connectivityResult.contains(ConnectivityResult.none)) {
        if (mounted) {
          Haptics.error();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'No internet connection. Please connect to log in.',
              ),
            ),
          );
        }
        return;
      }
    }

    setState(() => _loadingAction = _LoadingAction.google);
    try {
      User? user = await _authService.signInWithGoogle();
      await _handlePostLogin(user);
    } on AuthFailure catch (e) {
      if (mounted) setState(() => _loadingAction = null);
      // Dismissing the account chooser is not a failure — say nothing.
      if (e.code == AuthService.cancelledCode ||
          e.code == 'sign_in_canceled' ||
          e.code == 'sign_in_cancelled') {
        return;
      }
      if (mounted) {
        Haptics.error();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.message),
            duration: const Duration(seconds: 6),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loadingAction = null);
        Haptics.error();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Google Sign-In failed. Please try again.'),
            duration: Duration(seconds: 4),
          ),
        );
      }
    }
  }

  // ✅ NEW: Guest Login Logic
  Future<void> _loginAsGuest() async {
    if (_isLoading) return;
    if (!kIsWeb) {
      final List<ConnectivityResult> connectivityResult = await (Connectivity()
          .checkConnectivity());
      if (connectivityResult.contains(ConnectivityResult.none)) {
        if (mounted) {
          Haptics.error();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'No internet connection. Please connect to log in.',
              ),
            ),
          );
        }
        return;
      }
    }

    setState(() => _loadingAction = _LoadingAction.guest);
    try {
      User? user = await _authService.signInGuest();
      if (user == null) {
        if (mounted) {
          setState(() => _loadingAction = null);
          Haptics.error();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Guest Login failed. Please try again.'),
            ),
          );
        }
        return;
      }
      await _handlePostLogin(user); // Routes them properly!
    } catch (e) {
      if (mounted) {
        setState(() => _loadingAction = null);
        Haptics.error();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Guest Login failed. Please try again.'),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: kIsWeb
          ? AppBar(actions: [WebsiteButton(enabled: !_isLoading)])
          : null,
      body: SafeArea(
        child: Stack(
          children: [
            Align(
              alignment: Alignment.topCenter,
              child: SingleChildScrollView(
                padding: EdgeInsets.symmetric(
                  horizontal: MediaQuery.of(context).size.width > 600 ? 40 : 24,
                  vertical:
                      32, // Add top padding to prevent hugging the top edge
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Image.asset(
                          'assets/icon/app_icon2.png',
                          height: 88,
                          width: 88,
                          fit: BoxFit.contain,
                          cacheWidth:
                              (88 * MediaQuery.devicePixelRatioOf(context))
                                  .ceil(),
                        ),
                      ),
                      const SizedBox(height: 20),

                      Text(
                        'Welcome to AttendEase',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.bold,
                          color: theme.textTheme.bodyLarge?.color,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Log in to sync and manage your attendance',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: theme.textTheme.bodyMedium?.color,
                          fontSize: 16,
                        ),
                      ),
                      const SizedBox(height: 48),

                      TextField(
                        controller: _emailController,
                        keyboardType: TextInputType.emailAddress,
                        style: theme.textTheme.bodyLarge,
                        decoration: const InputDecoration(
                          labelText: 'Email',
                          prefixIcon: Icon(Icons.email_outlined),
                        ),
                      ),
                      const SizedBox(height: 16),

                      TextField(
                        controller: _passwordController,
                        obscureText: _obscurePassword,
                        style: theme.textTheme.bodyLarge,
                        decoration: InputDecoration(
                          labelText: 'Password',
                          prefixIcon: const Icon(Icons.lock_outline),
                          suffixIcon: AppTooltipIconButton(
                            icon: Icon(
                              _obscurePassword
                                  ? Icons.visibility_off
                                  : Icons.visibility,
                            ),
                            tooltip: _obscurePassword
                                ? 'Show password'
                                : 'Hide password',
                            onPressed: () => setState(
                              () => _obscurePassword = !_obscurePassword,
                            ),
                          ),
                        ),
                      ),

                      Align(
                        alignment: Alignment.centerRight,
                        child: ContainerTransformAnchor(
                          borderRadius: AppDimens.radiusSm,
                          child: TextButton(
                            onPressed: () {
                              context.push('/forgot-password');
                            },
                            child: const Text(
                              // No style: textButtonTheme already paints this
                              // `colorScheme.primary` at 14/w600. The raw
                              // TextStyle it replaces only restated that colour.
                              'Forgot Password?',
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),

                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          onPressed: (_isLockedOut || _isLoading)
                              ? null
                              : _loginWithEmail,
                          child: _loadingAction == _LoadingAction.email
                              ? const SizedBox(
                                  height: 20,
                                  width: 20,
                                  child: CircularProgressIndicator(
                                    color: Colors.white,
                                    strokeWidth: 2,
                                  ),
                                )
                              : _isLockedOut
                              ? Text('Try again in ${_lockoutRemaining}s')
                              : const Text('Log In'),
                        ),
                      ),
                      const SizedBox(height: 24),

                      Row(
                        children: [
                          const Expanded(child: Divider()),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Text(
                              'OR',
                              style: TextStyle(
                                color: theme.textTheme.bodyMedium?.color,
                              ),
                            ),
                          ),
                          const Expanded(child: Divider()),
                        ],
                      ),
                      const SizedBox(height: 24),

                      OutlinedButton.icon(
                        onPressed: _isLoading ? null : _loginWithGoogle,
                        icon: _loadingAction == _LoadingAction.google
                            ? SizedBox(
                                height: 24,
                                width: 24,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: theme.colorScheme.primary,
                                ),
                              )
                            : Image.asset(
                                'assets/icon/google_logo.png',
                                height: 24,
                                cacheHeight:
                                    (24 *
                                            MediaQuery.devicePixelRatioOf(
                                              context,
                                            ))
                                        .ceil(),
                              ),
                        label: Text(
                          'Continue with Google',
                          style: TextStyle(
                            color: theme.textTheme.bodyLarge?.color,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          side: BorderSide(color: theme.dividerColor),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),

                      const SizedBox(height: 16),

                      // 🔥 NEW: Continue as Guest Button 🔥
                      OutlinedButton.icon(
                        onPressed: _isLoading ? null : _loginAsGuest,
                        icon: _loadingAction == _LoadingAction.guest
                            ? SizedBox(
                                height: 24,
                                width: 24,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: theme.colorScheme.primary,
                                ),
                              )
                            : Icon(
                                Icons.person_outline_rounded,
                                color: theme.colorScheme.primary,
                                size: 24,
                              ),
                        label: Text(
                          'Continue as Guest',
                          style: TextStyle(
                            color: theme.colorScheme.primary,
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          side: BorderSide(
                            color: theme.colorScheme.primary.withAlpha(100),
                            width: 1.5,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),

                      const SizedBox(height: 32),

                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            "Don't have an account?",
                            style: TextStyle(
                              color: theme.textTheme.bodyMedium?.color,
                            ),
                          ),
                          ContainerTransformAnchor(
                            borderRadius: AppDimens.radiusSm,
                            child: TextButton(
                              onPressed: () => context.push('/signup'),
                              child: Text(
                                'Sign up',
                                style: TextStyle(
                                  color: theme.colorScheme.primary,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),

                      const SizedBox(height: 28),
                      const TermsNotice(),
                    ],
                  ),
                ),
              ),
            ),
            // The barrier stays — it is what stops a second tap while the
            // request is in flight — but it no longer carries a spinner of its
            // own. There were two: this one and the button's. Centred in the
            // stack, this one landed on top of the Log In button and drew a
            // theme-coloured indicator over a primary-coloured fill, which is
            // the smear in the middle of the button. The button's own white
            // spinner already says the same thing, in the place you just
            // pressed.
            if (_isLoading)
              const ModalBarrier(dismissible: false, color: Colors.transparent),
          ],
        ),
      ),
    );
  }
}
