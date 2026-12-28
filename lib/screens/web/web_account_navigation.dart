import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../router/web_routes.dart';
import '../../services/web_account_session.dart';
import 'web_ui.dart';

class WebAccountButton extends StatelessWidget {
  const WebAccountButton({super.key});

  FirebaseAuth? get _auth {
    try {
      return FirebaseAuth.instance;
    } on FirebaseException {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<FirebaseAuth?>(
    future: kIsWeb ? WebAccountSession.afterStartup : null,
    builder: (context, session) =>
        _buildButton(context, kIsWeb ? session.data : _auth),
  );

  Widget _buildButton(BuildContext context, FirebaseAuth? auth) {
    final p = WebPalette.of(context);
    return StreamBuilder<User?>(
      initialData: auth?.currentUser,
      stream: auth?.authStateChanges(),
      builder: (context, snapshot) {
        final signedIn = snapshot.data != null;
        final label = signedIn ? 'Web app' : 'Log in';
        Future<void> openAccount() async {
          final session = kIsWeb ? await WebAccountSession.ready : auth;
          if (!context.mounted) return;
          if (kIsWeb && session == null) {
            showWebToast(
              context,
              'Could not connect to sign in. Reload and try again.',
            );
            return;
          }
          context.go(
            session?.currentUser == null
                ? '/login'
                : WebRoutes.accountDashboard,
          );
        }

        if (MediaQuery.textScalerOf(context).scale(14) > 18) {
          return AppTooltipIconButton(
            glass: true,
            tooltip: label,
            icon: Icon(
              signedIn ? Icons.account_circle_outlined : Icons.login_rounded,
            ),
            onPressed: openAccount,
          );
        }
        return GlassPress(
          child: TextButton(
            style: TextButton.styleFrom(
              foregroundColor: p.ink,
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              textStyle: sans(14, p.ink, weight: FontWeight.w600),
            ),
            onPressed: openAccount,
            child: Text(label),
          ),
        );
      },
    );
  }
}

class WebsiteButton extends StatelessWidget {
  const WebsiteButton({super.key, this.compact = false, this.enabled = true});

  final bool compact;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    void openWebsite() => context.go(WebRoutes.start);

    if (compact) {
      return AppTooltipIconButton(
        glass: true,
        icon: const Icon(Icons.language_rounded),
        tooltip: 'Back to website',
        onPressed: enabled ? openWebsite : null,
      );
    }
    return TextButton(
      onPressed: enabled ? openWebsite : null,
      child: const Text('Back to website'),
    );
  }
}
