import 'package:connectivity_plus/connectivity_plus.dart'; // ✅ NEW IMPORT
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../services/auth_service.dart';
import '../../services/haptics.dart';
import '../../widgets/glass_app_bar.dart';

class ForgotPasswordScreen extends StatefulWidget {
  const ForgotPasswordScreen({super.key});

  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  final _emailController = TextEditingController();
  final AuthService _authService = AuthService();
  bool _isLoading = false;

  @override
  void dispose() {
    _emailController.dispose();
    super.dispose();
  }

  Future<void> _resetPassword() async {
    if (_isLoading) return;
    if (_emailController.text.trim().isEmpty) {
      Haptics.error();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Please enter your email')));
      return;
    }

    // ✅ NETWORK CHECK BEFORE STARTING
    setState(() => _isLoading = true);
    final List<ConnectivityResult> connectivityResult = await (Connectivity()
        .checkConnectivity());
    if (!mounted) return;
    if (connectivityResult.contains(ConnectivityResult.none)) {
      setState(() => _isLoading = false);
      Haptics.error();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No internet connection. Please connect to reset your password.',
          ),
        ),
      );
      return;
    }

    try {
      await _authService.sendPasswordResetEmail(_emailController.text);

      if (!mounted) return;
      setState(() => _isLoading = false);

      Haptics.success();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Password reset email sent! Check your inbox.'),
        ),
      );
      // Go back to the login screen. Opened from a link there is none below.
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/login');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      String errorMessage =
          'Could not send reset link. Please check your email and try again.';
      if (e is FirebaseAuthException) {
        errorMessage = switch (e.code) {
          'user-not-found' => 'No account uses this email.',
          'invalid-email' => 'The email address is not formatted correctly.',
          'too-many-requests' =>
            'Too many attempts. Please wait a few minutes and try again.',
          'network-request-failed' =>
            'Network error. Check your connection and try again.',
          _ => errorMessage,
        };
      }

      Haptics.error();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(errorMessage)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: GlassAppBar(backgroundColor: Colors.transparent, elevation: 0),
      body: Stack(
        children: [
          Align(
            alignment: Alignment.topCenter,
            child: SingleChildScrollView(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: MediaQuery.of(context).size.width > 600
                        ? 40
                        : 24,
                    vertical: 32,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Reset Password',
                        style: TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.bold,
                          color: theme.textTheme.bodyLarge?.color,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Enter the email associated with your account and we\'ll send you a link to reset your password.',
                        style: TextStyle(
                          color: theme.textTheme.bodyMedium?.color,
                          fontSize: 16,
                        ),
                      ),
                      const SizedBox(height: 32),

                      TextField(
                        controller: _emailController,
                        keyboardType: TextInputType.emailAddress,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _resetPassword(),
                        autofillHints: const [AutofillHints.email],
                        autocorrect: false,
                        style: theme.textTheme.bodyLarge,
                        decoration: InputDecoration(
                          fillColor: theme.cardColor,
                          labelText: 'Email Address',
                          prefixIcon: Icon(Icons.email_outlined),
                        ),
                      ),
                      const SizedBox(height: 24),

                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          onPressed: _resetPassword,
                          child: const Text('Send Reset Link'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (_isLoading)
            Container(
              color: theme.scaffoldBackgroundColor.withAlpha(204),
              child: Center(
                child: CircularProgressIndicator(
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
