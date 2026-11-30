import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:url_launcher/url_launcher.dart';

import 'web_links.dart';
import 'web_ui.dart';

Uri attendEaseWhatsAppLink(TargetPlatform platform) {
  const message =
      '*Can I bunk this lecture and still meet my attendance target?*\n'
      'Website: $kWebUrl\n'
      'Android app on Google Play: $kPlayUrl\n\n'
      'For SVKM junior and degree college students. Upload your SAP attendance '
      'PDF to try the Smart Bunk Planner and see which lectures you can skip. '
      'The Android app adds optional SAP auto-sync and detailed attendance '
      'breakdowns by subject and lecture.';
  final endpoint = _isMobile(platform)
      ? 'https://wa.me/'
      : 'https://web.whatsapp.com/send';
  return Uri.parse('$endpoint?text=${Uri.encodeComponent(message)}');
}

bool _isMobile(TargetPlatform platform) =>
    platform == TargetPlatform.android || platform == TargetPlatform.iOS;

// WhatsApp icon from Font Awesome Free 6.7.2, © Fonticons, Inc.
// CC BY 4.0. https://fontawesome.com/license/free
const _whatsAppLogo =
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 448 512">'
    '<path d="M380.9 97.1C339 55.1 283.2 32 223.9 32c-122.4 0-222 99.6-222 222 0 39.1 10.2 77.3 29.6 111'
    'L0 480l117.7-30.9c32.4 17.7 68.9 27 106.1 27h.1c122.3 0 224.1-99.6 224.1-222 0-59.3-25.2-115-67.1-157'
    'zm-157 341.6c-33.2 0-65.7-8.9-94-25.7l-6.7-4-69.8 18.3L72 359.2l-4.4-7c-18.5-29.4-28.2-63.3-28.2-98.2'
    ' 0-101.7 82.8-184.5 184.6-184.5 49.3 0 95.6 19.2 130.4 54.1 34.8 34.9 56.2 81.2 56.1 130.5 0 101.8-84.9 184.6-186.6 184.6'
    'zm101.2-138.2c-5.5-2.8-32.8-16.2-37.9-18-5.1-1.9-8.8-2.8-12.5 2.8-3.7 5.6-14.3 18-17.6 21.8'
    '-3.2 3.7-6.5 4.2-12 1.4-32.6-16.3-54-29.1-75.5-66-5.7-9.8 5.7-9.1 16.3-30.3 1.8-3.7.9-6.9-.5-9.7'
    '-1.4-2.8-12.5-30.1-17.1-41.2-4.5-10.8-9.1-9.3-12.5-9.5-3.2-.2-6.9-.2-10.6-.2-3.7 0-9.7 1.4-14.8 6.9'
    '-5.1 5.6-19.4 19-19.4 46.3 0 27.3 19.9 53.7 22.6 57.4 2.8 3.7 39.1 59.7 94.8 83.8'
    ' 35.2 15.2 49 16.5 66.6 13.9 10.7-1.6 32.8-13.4 37.4-26.4 4.6-13 4.6-24.1 3.2-26.4-1.3-2.5-5-3.9-10.5-6.6z"/></svg>';

class WebWhatsAppShareButton extends StatelessWidget {
  const WebWhatsAppShareButton({
    super.key,
    this.compact = false,
    this.outlined = false,
  });

  final bool compact;
  final bool outlined;

  Future<void> _share(BuildContext context) async {
    final platform = defaultTargetPlatform;
    final opened = await launchUrl(
      attendEaseWhatsAppLink(platform),
      mode: LaunchMode.externalApplication,
      webOnlyWindowName: _isMobile(platform) ? '_self' : '_blank',
    );
    if (!opened && context.mounted) {
      showWebToast(context, 'Could not open WhatsApp.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final ink = outlined
        ? (p.dark ? const Color(0xFF79E3AB) : const Color(0xFF17643C))
        : const Color(0xFF111B21);
    return TextButton.icon(
      onPressed: () => _share(context),
      style: TextButton.styleFrom(
        backgroundColor: outlined ? p.raised : const Color(0xFF25D366),
        foregroundColor: ink,
        overlayColor: ink,
        side: outlined ? BorderSide(color: p.ruleStrong) : null,
        minimumSize: const Size(0, 44),
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 12 : 16,
          vertical: 10,
        ),
        shape: outlined
            ? const StadiumBorder()
            : RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        textStyle: sans(13.5, ink, weight: FontWeight.w700),
      ),
      icon: SvgPicture.string(
        _whatsAppLogo,
        width: compact ? 17 : 19,
        height: compact ? 17 : 19,
        colorFilter: ColorFilter.mode(ink, BlendMode.srcIn),
        excludeFromSemantics: true,
      ),
      label: Text(
        compact ? 'Share' : 'Share on WhatsApp',
        semanticsLabel: 'Share on WhatsApp',
        textAlign: TextAlign.center,
      ),
    );
  }
}
