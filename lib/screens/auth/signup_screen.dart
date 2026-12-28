import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'auth_footer.dart';
import '../../theme/app_dimens.dart';

import 'package:go_router/go_router.dart';
import '../../services/auth_service.dart';
import '../../services/haptics.dart';
import '../../widgets/app_overlays.dart';
import '../../widgets/app_tooltip.dart';
import '../../theme/glass_surface.dart';
import '../../widgets/glass_app_bar.dart';
import '../../widgets/app_buttons.dart';

class SignupScreen extends StatefulWidget {
  const SignupScreen({super.key});

  @override
  State<SignupScreen> createState() => _SignupScreenState();
}

class _SignupScreenState extends State<SignupScreen> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  final AuthService _authService = AuthService();

  bool _isLoading = false;
  bool _obscurePassword = true;
  bool _obscureConfirmPassword = true;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  void _backToLogin() {
    // Opened from a link there is no login page underneath to go back to.
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/login');
    }
  }

  Future<void> _signUp() async {
    if (_isLoading) return;
    if (_emailController.text.trim().isEmpty ||
        _passwordController.text.isEmpty) {
      Haptics.error();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Please fill all fields')));
      return;
    }

    if (_passwordController.text != _confirmPasswordController.text) {
      Haptics.error();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Passwords do not match')));
      return;
    }

    // Before anything is awaited, so a second tap can't sign up twice.
    setState(() => _isLoading = true);
    final List<ConnectivityResult> connectivityResult = await (Connectivity()
        .checkConnectivity());
    if (!mounted) return;
    if (connectivityResult.contains(ConnectivityResult.none)) {
      setState(() => _isLoading = false);
      Haptics.error();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No internet connection. Please connect to sign up.'),
        ),
      );
      return;
    }

    try {
      final (:user, :verificationSent) = await _authService.signUpWithEmail(
        _emailController.text.trim(),
        _passwordController.text,
      );

      if (user != null) {
        if (!mounted) return;
        setState(() => _isLoading = false);

        showAppDialog(
          context: context,
          barrierDismissible: false,
          builder: (_) => AlertDialog(
            title: Text(
              'Verify Your Email',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: Theme.of(context).textTheme.bodyLarge?.color,
              ),
            ),
            content: Text(
              '${verificationSent ? 'Account created! We have sent a verification link to your email.' : 'Account created! The verification email could not be sent just now. We will send it again the next time you log in.'}\n\n'
              'Please click the link in your inbox to verify your account. If you do not verify your email, your password will be disabled if you use "Continue with Google" later.',
              style: TextStyle(
                color: Theme.of(context).textTheme.bodyMedium?.color,
              ),
            ),
            actions: dialogActions([
              ElevatedButton(
                onPressed: () {
                  context.pop(); // Close dialog
                  if (kIsWeb) {
                    Router.neglect(context, () => context.go('/setup'));
                  } else {
                    context.go('/setup');
                  }
                },
                child: const Text('I Understand'),
              ),
            ]),
          ),
        );
      }
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);

      String errorMessage = 'Sign up failed. Please try again.';

      if (e.code == 'email-already-in-use') {
        errorMessage = 'An account with this email already exists. Please log in.';
      } else if (e.code == 'weak-password') {
        errorMessage = 'Password is too weak. Please use a stronger password.';
      } else if (e.code == 'invalid-email') {
        errorMessage = 'The email address is not formatted correctly.';
      } else if (e.code == 'too-many-requests') {
        errorMessage =
            'Too many attempts. Please wait a few minutes and try again.';
      } else if (e.code == 'network-request-failed') {
        errorMessage = 'Network error. Check your connection and try again.';
      } else {
        errorMessage = e.message ?? errorMessage;
      }

      Haptics.error();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(errorMessage),
          duration: const Duration(seconds: 4),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      Haptics.error();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sign up failed. Please try again.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor, // ✅ Dynamic background
      appBar: GlassAppBar(
        backgroundColor: Colors.transparent, // ✅ Adheres to theme naturally
        elevation: 0,
      ),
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
                      Text(
                        'Create Account',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.bold,
                          color: theme
                              .textTheme
                              .bodyLarge
                              ?.color, // ✅ Dynamic Text
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Sign up to keep your attendance data safe',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: theme.textTheme.bodyMedium?.color,
                          fontSize: 16,
                        ), // ✅ Dynamic Subtitle
                      ),
                      const SizedBox(height: 48),

                      TextField(
                        controller: _emailController,
                        keyboardType: TextInputType.emailAddress,
                        textInputAction: TextInputAction.next,
                        autofillHints: const [AutofillHints.email],
                        autocorrect: false,
                        style: theme.textTheme.bodyLarge,
                        decoration: InputDecoration(
                          fillColor: theme.cardColor,
                          labelText: 'Email',
                          prefixIcon: Icon(Icons.email_outlined),
                        ),
                      ),
                      const SizedBox(height: 16),

                      TextField(
                        controller: _passwordController,
                        obscureText: _obscurePassword,
                        textInputAction: TextInputAction.next,
                        autofillHints: const [AutofillHints.newPassword],
                        style: theme.textTheme.bodyLarge,
                        decoration: InputDecoration(
                          fillColor: theme.cardColor,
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
                      const SizedBox(height: 16),

                      TextField(
                        controller: _confirmPasswordController,
                        obscureText: _obscureConfirmPassword,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _signUp(),
                        autofillHints: const [AutofillHints.newPassword],
                        style: theme.textTheme.bodyLarge,
                        decoration: InputDecoration(
                          fillColor: theme.cardColor,
                          labelText: 'Confirm Password',
                          prefixIcon: const Icon(Icons.lock_outline),
                          suffixIcon: AppTooltipIconButton(
                            icon: Icon(
                              _obscureConfirmPassword
                                  ? Icons.visibility_off
                                  : Icons.visibility,
                            ),
                            tooltip: _obscureConfirmPassword
                                ? 'Show password'
                                : 'Hide password',
                            onPressed: () => setState(
                              () => _obscureConfirmPassword =
                                  !_obscureConfirmPassword,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),

                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        decoration: Glass.tinted(
                          Colors.orange,
                          radius: AppDimens.radiusMd,
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.warning_amber_rounded,
                              color: theme.brightness == Brightness.dark
                                  ? Colors.orange.shade300
                                  : Colors.orange.shade700,
                              size: 20,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                "Important: You must verify your email address after sign up. If you don't, you won't be able to sign in using 'Continue with Google' later.",
                                style: TextStyle(
                                  fontSize: 13,
                                  height: 1.4,
                                  color: theme.brightness == Brightness.dark
                                      ? Colors.orange.shade100
                                      : Colors.orange.shade900,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 32),

                      ElevatedButton(
                        onPressed: _signUp,
                        style: ElevatedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                        ),
                        child: const Text(
                          'Sign Up',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const SizedBox(height: 24),

                      AuthFooter(
                        prompt: "Already have an account?",
                        action: TextButton(
                          onPressed: _backToLogin,
                          child: Text(
                            'Log In',
                            style: TextStyle(
                              color: theme.colorScheme.primary,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (_isLoading)
              const ModalBarrier(dismissible: false, color: Colors.transparent),
            if (_isLoading) const Center(child: CircularProgressIndicator()),
          ],
        ),
      ),
    );
  }
}
