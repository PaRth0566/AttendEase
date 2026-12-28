import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:google_sign_in/google_sign_in.dart';
import 'package:go_router/go_router.dart';

import '../../services/auth_service.dart';
import '../../router/web_routes.dart';
import '../../services/cloud_sync_service.dart';
import '../../services/haptics.dart';
import '../../theme/app_breakpoints.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_dimens.dart';
import '../../widgets/app_overlays.dart';
import '../../widgets/glass_app_bar.dart';
import '../../widgets/pdf_source_widgets.dart';
import '../../theme/glass_surface.dart';
import '../../theme/glass_button.dart';
import '../../widgets/app_buttons.dart';

class AccountSettingsScreen extends StatefulWidget {
  const AccountSettingsScreen({super.key});

  @override
  State<AccountSettingsScreen> createState() => _AccountSettingsScreenState();
}

class _AccountSettingsScreenState extends State<AccountSettingsScreen> {
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final AuthService _authService = AuthService();
  final CloudSyncService _syncService = CloudSyncService();
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _refreshUser();
  }

  Future<void> _refreshUser() async {
    final user = _auth.currentUser;
    if (user != null) {
      try {
        await user.reload();
        if (mounted) setState(() {}); // refresh email UI
      } catch (e) {
        debugPrint('Silent reload failed: $e');
      }
    }
  }

  void _showSnackBar(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  /// Re-authenticates the current user before a sensitive operation.
  /// Returns true if re-auth succeeded, false if the user cancelled or it failed.
  Future<bool> _reAuthenticate() async {
    final user = _auth.currentUser;
    if (user == null) return false;

    // A guest has no Google account or password to confirm with — asking for
    // one showed "password for null" and then crashed on the missing email,
    // so a guest could never delete their account. Deleting an anonymous
    // account needs no recent sign-in anyway.
    if (user.isAnonymous) return true;

    final bool isGoogleUser = user.providerData.any(
      (p) => p.providerId == 'google.com',
    );
    final bool hasPassword = user.providerData.any(
      (p) => p.providerId == 'password',
    );

    if (isGoogleUser && !hasPassword) {
      // Re-auth via Google
      try {
        if (kIsWeb) {
          final provider = GoogleAuthProvider()
            ..setCustomParameters({'prompt': 'select_account'});
          await user.reauthenticateWithPopup(provider);
          return true;
        }
        final googleSignIn = GoogleSignIn(
          serverClientId: AuthService.googleServerClientId,
        );
        await googleSignIn.signOut(); // Force prompt for recent login
        final GoogleSignInAccount? googleUser = await googleSignIn.signIn();
        if (googleUser == null) return false;
        final googleAuth = await googleUser.authentication;
        final credential = GoogleAuthProvider.credential(
          accessToken: googleAuth.accessToken,
          idToken: googleAuth.idToken,
        );
        await user.reauthenticateWithCredential(credential);
        return true;
      } catch (_) {
        Haptics.error();
        _showSnackBar('Re-authentication failed. Please try again.');
        return false;
      }
    }

    // Re-auth via email + password
    final passCtrl = TextEditingController();
    bool success = false;
    bool checking = false;
    await showAppDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Confirm Your Identity'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Please enter your current password for ${user.email} to continue.',
                style: const TextStyle(fontSize: 13, height: 1.5),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: passCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Current Password',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: dialogActions([
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () async {
              // One check at a time: two that both passed would close this
              // dialog and then the page under it.
              if (checking || success) return;
              if (passCtrl.text.isEmpty) {
                Haptics.error();
                _showSnackBar('Please enter your password.');
                return;
              }
              checking = true;
              try {
                final credential = EmailAuthProvider.credential(
                  email: user.email!,
                  password: passCtrl.text,
                );
                await user.reauthenticateWithCredential(credential);
                // Cancelled while it was being checked: the answer stands.
                if (!ctx.mounted || !(ModalRoute.of(ctx)?.isCurrent ?? false)) {
                  return;
                }
                success = true;
                Navigator.pop(ctx);
              } on FirebaseAuthException catch (e) {
                Haptics.error();
                _showSnackBar(switch (e.code) {
                  'network-request-failed' =>
                    'Network error. Check your connection and try again.',
                  'too-many-requests' =>
                    'Too many attempts. Please wait a few minutes and try again.',
                  _ => 'Incorrect password. Please try again.',
                });
              } catch (e) {
                debugPrint('Re-authentication failed: ${e.runtimeType}');
                Haptics.error();
                _showSnackBar('Something went wrong. Please try again.');
              } finally {
                checking = false;
              }
            },
            child: const Text('Confirm'),
          ),
        ]),
      ),
    );
    return success;
  }

  Future<void> _changePassword() async {
    final user = _auth.currentUser;
    if (user == null || user.email == null || user.isAnonymous) {
      Haptics.error();
      _showSnackBar('No verified email available to trigger a password reset.');
      return;
    }

    // Backup data to cloud first so it survives any re-login. Shown as busy
    // from here, so more taps can't send more emails or open more dialogs.
    if (_isLoading) return;
    setState(() => _isLoading = true);
    await _syncService.backupDataToCloud();
    if (!mounted) return;

    final bool hasPasswordProvider = user.providerData.any(
      (p) => p.providerId == 'password',
    );

    if (hasPasswordProvider) {
      // User already has email/password provider — send reset email
      try {
        await _auth.sendPasswordResetEmail(email: user.email!);
        Haptics.success();
        _showSnackBar(
          'Password reset link sent to ${user.email}. Check your inbox.',
        );
      } on FirebaseAuthException {
        Haptics.error();
        _showSnackBar('Could not send reset email. Please try again.');
      } catch (e) {
        Haptics.error();
        _showSnackBar('Something went wrong. Please try again.');
      } finally {
        if (mounted) setState(() => _isLoading = false);
      }
    } else {
      // Google-only user — needs to SET a password to enable email/password login
      setState(() => _isLoading = false);
      final TextEditingController newPassCtrl = TextEditingController();
      final TextEditingController confirmPassCtrl = TextEditingController();
      await showAppDialog(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('Set a Password'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Your account was created with Google and has no password yet. '
                  'Set one now to enable email & password login.',
                  style: TextStyle(fontSize: 13, height: 1.5),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: newPassCtrl,
                  decoration: const InputDecoration(
                    labelText: 'New Password',
                    border: OutlineInputBorder(),
                  ),
                  obscureText: true,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: confirmPassCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Confirm Password',
                    border: OutlineInputBorder(),
                  ),
                  obscureText: true,
                ),
              ],
            ),
          ),
          actions: dialogActions([
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () async {
                final newPass = newPassCtrl.text;
                final confirmPass = confirmPassCtrl.text;
                if (newPass.isEmpty || newPass.length < 6) {
                  Haptics.error();
                  _showSnackBar('Password must be at least 6 characters.');
                  return;
                }
                if (newPass != confirmPass) {
                  Haptics.error();
                  _showSnackBar('Passwords do not match.');
                  return;
                }
                Navigator.pop(ctx);
                setState(() => _isLoading = true);
                try {
                  final credential = EmailAuthProvider.credential(
                    email: user.email!,
                    password: newPass,
                  );
                  try {
                    await user.linkWithCredential(credential);
                  } on FirebaseAuthException catch (e) {
                    // Signed in too long ago for Firebase to allow this.
                    if (e.code != 'requires-recent-login') rethrow;
                    if (!mounted || !await _reAuthenticate()) return;
                    await user.linkWithCredential(credential);
                  }
                  Haptics.success();
                  _showSnackBar(
                    'Password set! You can now sign in with email & password.',
                  );
                } on FirebaseAuthException catch (e) {
                  if (e.code == 'provider-already-linked') {
                    try {
                      await user.updatePassword(newPass);
                      Haptics.success();
                      _showSnackBar('Password updated successfully!');
                    } catch (updateErr) {
                      Haptics.error();
                      _showSnackBar(
                        'Could not update password. Please try again.',
                      );
                    }
                  } else {
                    Haptics.error();
                    _showSnackBar('Could not set password. Please try again.');
                  }
                } catch (e) {
                  Haptics.error();
                  _showSnackBar('Something went wrong. Please try again.');
                } finally {
                  if (mounted) setState(() => _isLoading = false);
                }
              },
              child: const Text('Set Password'),
            ),
          ]),
        ),
      );
    }
  }

  Future<void> _linkWithGoogle() async {
    if (_isLoading) return;
    setState(() => _isLoading = true);
    try {
      // Reuse AuthService's Google flow so the credential handling and the
      // error-to-message mapping live in exactly one place. It signs the
      // Google SDK out first, so the account chooser always appears.
      final GoogleSignIn googleSignIn = GoogleSignIn(
        serverClientId: AuthService.googleServerClientId,
      );
      try {
        await googleSignIn.signOut();
      } catch (_) {}

      final GoogleSignInAccount? googleUser = await googleSignIn.signIn();
      if (googleUser == null) {
        if (mounted) setState(() => _isLoading = false);
        return; // aborted
      }
      final GoogleSignInAuthentication googleAuth =
          await googleUser.authentication;
      if (googleAuth.idToken == null) {
        Haptics.error();
        _showSnackBar(
          'Google did not return a sign-in token. '
          'The app\'s Google configuration is incomplete.',
        );
        if (mounted) setState(() => _isLoading = false);
        return;
      }
      final AuthCredential credential = GoogleAuthProvider.credential(
        accessToken: googleAuth.accessToken,
        idToken: googleAuth.idToken,
      );

      final user = _auth.currentUser;
      if (user == null) {
        Haptics.error();
        _showSnackBar('You are no longer signed in. Please log in again.');
        if (mounted) setState(() => _isLoading = false);
        return;
      }

      await user.linkWithCredential(credential);
      // The anonymous account has been upgraded in place, so the UID is
      // unchanged and the local data is still this user's. Reload so the
      // screen reflects the new provider/email before we report success.
      await user.reload();

      // Successfully linked! Sync local data to the newly upgraded Cloud
      // account. Report the sync result honestly rather than claiming a
      // sync that did not happen.
      final bool synced = await _syncService.backupDataToCloud();

      if (!mounted) return;
      setState(() {});
      Haptics.success();
      _showSnackBar(
        synced
            ? 'Successfully linked to Google and synced your data!'
            : 'Linked to Google. Your data will sync on the next backup.',
      );
    } on PlatformException catch (e) {
      debugPrint('Link Google PlatformException: ${e.code} ${e.message}');
      if (e.code == '10' ||
          e.message?.contains('10:') == true ||
          e.message?.contains('DEVELOPER_ERROR') == true) {
        Haptics.error();
        _showSnackBar(
          'Google Sign-In is not configured for this build '
          '(certificate not registered).',
        );
      } else if (e.code == 'network_error') {
        Haptics.error();
        _showSnackBar('Network error. Check your connection and try again.');
      } else {
        Haptics.error();
        _showSnackBar('Could not link your Google account. Please try again.');
      }
    } on FirebaseAuthException catch (e) {
      if (e.code == 'credential-already-in-use') {
        Haptics.error();
        _showSnackBar(
          'This Google account is already linked to another AttendEase account. Please choose a different Google account.',
        );
      } else if (e.code == 'provider-already-linked') {
        Haptics.error();
        _showSnackBar('This account is already linked to Google.');
      } else if (e.code == 'network-request-failed') {
        Haptics.error();
        _showSnackBar('Network error. Check your connection and try again.');
      } else {
        Haptics.error();
        _showSnackBar('Could not link your Google account. Please try again.');
      }
    } catch (e) {
      debugPrint('Link Google error: ${e.runtimeType} $e');
      Haptics.error();
      _showSnackBar('Something went wrong. Please try again.');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _deleteAccount() async {
    final TextEditingController deleteController = TextEditingController();
    await showAppDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Account?'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'This action is irreversible. All your data will be permanently deleted.',
                style: TextStyle(
                  color: Colors.red,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 16),
              const Text('Type "DELETE" below to confirm:'),
              const SizedBox(height: 8),
              TextField(
                controller: deleteController,
                decoration: const InputDecoration(border: OutlineInputBorder()),
              ),
            ],
          ),
        ),
        actions: dialogActions([
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: GlassButtons.destructive(ctx),
            onPressed: () async {
              if (deleteController.text == 'DELETE') {
                Haptics.heavy();
                Navigator.pop(ctx);
                final bool reAuthed = await _reAuthenticate();
                if (!reAuthed || !mounted) return;
                await _performDeletion();
              } else {
                Haptics.error();
                ScaffoldMessenger.of(ctx).showSnackBar(
                  const SnackBar(
                    content: Text('Verification failed. Account not deleted.'),
                  ),
                );
              }
            },
            child: const Text('Delete Permanently'),
          ),
        ]),
      ),
    );
  }

  Future<void> _performDeletion() async {
    setState(() => _isLoading = true);
    try {
      await _authService.deleteAccount();

      if (mounted) {
        context.go(kIsWeb ? WebRoutes.start : '/login');
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) setState(() => _isLoading = false);
      if (e.code == 'requires-recent-login') {
        Haptics.error();
        _showSnackBar(
          'Security requirement: Please log out, log back in, and try deleting your account again.',
        );
      } else {
        Haptics.error();
        _showSnackBar('Could not delete account. Please try again.');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      if (_auth.currentUser == null) {
        _showSnackBar(
          'Account deleted. Local cleanup will retry before the next sign-in.',
        );
        context.go(kIsWeb ? WebRoutes.start : '/login');
      } else {
        Haptics.error();
        _showSnackBar('Could not delete your account. Please try again.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.appColors;
    final user = _auth.currentUser;
    final isGuest = user?.isAnonymous ?? true;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      extendBodyBehindAppBar: true,
      appBar: GlassAppBar(
        title: const Text('Account Settings'),
        backgroundColor: Colors.transparent,
        flexibleSpace: const GlassTopBar(),
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: AppDimens.maxContentMedium,
                  ),
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                      AppBreakpoints.isMobile(context)
                          ? AppDimens.space16
                          : AppDimens.space32,
                      GlassTopBar.inset(context) + AppDimens.headerContentGap,
                      AppBreakpoints.isMobile(context)
                          ? AppDimens.space16
                          : AppDimens.space32,
                      AppDimens.space24 +
                          MediaQuery.viewPaddingOf(context).bottom,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Same hero card as the Sync / Bug-report screens so
                        // this screen reads as part of the same set.
                        PdfSourceHeroCard(
                          icon: isGuest
                              ? Icons.account_circle_outlined
                              : Icons.verified_user_outlined,
                          title: 'Your Account',
                          subtitle: isGuest
                              ? 'Link a Google account to keep your data safe.'
                              : 'Manage your sign-in and account security.',
                        ),
                        const SizedBox(height: AppDimens.space24),

                        _sectionHeader('PROFILE INFORMATION', theme),
                        const SizedBox(height: AppDimens.space10),
                        _infoTile(
                          icon: isGuest ? Icons.person_outline : Icons.email,
                          title: isGuest
                              ? 'Guest Account'
                              : (user?.email ?? 'Unknown Email'),
                          subtitle: isGuest
                              ? 'Temporary session'
                              : (user?.emailVerified ?? false)
                              ? 'Verified user'
                              : 'Email not verified yet. Check your inbox.',
                          theme: theme,
                        ),

                        const SizedBox(height: AppDimens.space24),
                        _sectionHeader('SETTINGS', theme),
                        const SizedBox(height: AppDimens.space10),
                        if (isGuest)
                          _actionTile(
                            icon: Icons.link,
                            title: 'Link with Google Account',
                            subtitle:
                                'Save your guest data permanently to a secure Google account.',
                            onTap: _linkWithGoogle,
                            theme: theme,
                          )
                        else
                          _actionTile(
                            icon: Icons.password,
                            title: 'Change Password',
                            subtitle: 'Set or reset your account password.',
                            onTap: _changePassword,
                            theme: theme,
                          ),

                        const SizedBox(height: AppDimens.space24),
                        _sectionHeader('DANGER ZONE', theme, color: c.danger),
                        const SizedBox(height: AppDimens.space10),
                        _actionTile(
                          icon: Icons.delete_forever,
                          title: 'Delete Account',
                          subtitle:
                              'Permanently remove your account and all data.',
                          onTap: _deleteAccount,
                          theme: theme,
                          isDestructive: true,
                        ),

                        const SizedBox(height: AppDimens.space24),
                        const ReassuranceCard(
                          title: 'Your data stays private.',
                          subtitle:
                              'Account changes only affect this device and your '
                              'secure cloud backup.',
                        ),
                      ],
                    ),
                  ),
                ),
              ),
      ),
    );
  }

  /// A quiet, letter-spaced section label — the app's grouping style rather
  /// than a loud coloured heading. The danger group tints it red.
  Widget _sectionHeader(String text, ThemeData theme, {Color? color}) {
    return Padding(
      padding: const EdgeInsets.only(left: AppDimens.space4),
      child: Text(
        text,
        style: theme.textTheme.labelMedium?.copyWith(
          color: color ?? theme.textTheme.bodySmall?.color,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.8,
        ),
      ),
    );
  }

  /// A non-tappable info row in the same card shell as [_actionTile], so the
  /// profile row and the action rows read as one set.
  Widget _infoTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required ThemeData theme,
  }) {
    return Container(
      decoration: Glass.card(context),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppDimens.space16,
          vertical: AppDimens.space4,
        ),
        leading: _iconChip(icon, theme.colorScheme.primary),
        title: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          subtitle,
          style: TextStyle(
            fontSize: 12,
            color: theme.textTheme.bodySmall?.color,
          ),
        ),
      ),
    );
  }

  /// A tinted rounded-square behind the leading icon — the same treatment the
  /// dashboard/profile chips use, so the rows don't read as a bare list.
  Widget _iconChip(IconData icon, Color color) {
    return Container(
      width: 40,
      height: 40,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: AppDimens.brSm,
      ),
      child: Icon(icon, color: color, size: 20),
    );
  }

  Widget _actionTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    required ThemeData theme,
    bool isDestructive = false,
  }) {
    final c = theme.extension<AppColors>()!;
    // Destructive rows carry status through the icon chip, title and a hairline
    // red border — not a filled red panel, which fought the app's flat cards.
    final Color accent = isDestructive ? c.danger : theme.colorScheme.primary;
    final Color titleColor = isDestructive
        ? c.danger
        : theme.textTheme.bodyLarge?.color ?? accent;

    return Container(
      decoration: isDestructive
          ? Glass.tinted(c.danger, fill: theme.cardColor)
          : Glass.card(context),
      child: Material(
        type: MaterialType.transparency,
        child: ListTile(
          onTap: onTap,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: AppDimens.space16,
            vertical: AppDimens.space4,
          ),
          shape: RoundedRectangleBorder(borderRadius: AppDimens.brLg),
          leading: _iconChip(icon, accent),
          title: Text(
            title,
            style: TextStyle(fontWeight: FontWeight.w600, color: titleColor),
          ),
          subtitle: Text(
            subtitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              color: isDestructive
                  ? c.danger.withValues(alpha: 0.8)
                  : theme.textTheme.bodySmall?.color,
            ),
          ),
          trailing: Icon(
            Icons.chevron_right_rounded,
            size: 20,
            color: theme.dividerColor,
          ),
        ),
      ),
    );
  }
}
