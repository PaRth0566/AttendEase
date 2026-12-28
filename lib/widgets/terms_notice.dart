import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/haptics.dart';

/// A quiet "by using the app you accept our Terms" line, shown on the login
/// screen and in Profile settings.
///
/// Only the "Terms & Conditions" words are tappable, and they open the web
/// Terms page in the browser. Styled to the app — a muted caption with a
/// brand-coloured, non-underlined link, matching the "Sign up" / "Forgot
/// Password?" links — rather than a raw blue hyperlink.
class TermsNotice extends StatefulWidget {
  const TermsNotice({super.key});

  /// The published web Terms page. The app's web build uses path-based URLs
  /// (`usePathUrlStrategy`), so this resolves directly to [WebTermsPage].
  static final Uri termsUrl = Uri.parse(
    'https://attendease-cbc6f.web.app/web/terms',
  );

  @override
  State<TermsNotice> createState() => _TermsNoticeState();
}

class _TermsNoticeState extends State<TermsNotice> {
  late final TapGestureRecognizer _recognizer = TapGestureRecognizer()
    ..onTap = _open;

  @override
  void dispose() {
    _recognizer.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    Haptics.tap();
    // Throws instead of returning false on a phone with no browser.
    final opened = await launchUrl(
      TermsNotice.termsUrl,
      mode: LaunchMode.externalApplication,
    ).catchError((Object _) => false);
    if (opened || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Could not open the Terms page.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final base = theme.textTheme.bodySmall;
    final muted = base?.color?.withValues(alpha: 0.6);
    return Text.rich(
      TextSpan(
        text: 'By using AttendEase, you agree to our ',
        style: base?.copyWith(color: muted, height: 1.4),
        children: [
          TextSpan(
            text: 'Terms & Conditions',
            recognizer: _recognizer,
            style: base?.copyWith(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
          const TextSpan(text: '.'),
        ],
      ),
      textAlign: TextAlign.center,
    );
  }
}
