import 'package:url_launcher/url_launcher.dart';

const kWebUrl = 'https://attendease-cbc6f.web.app/web/home';
const kPlayUrl =
    'https://play.google.com/store/apps/details?id=com.parthm.attendease';
const kSapUrl = 'https://sdc-sppap1.svkm.ac.in:50001/irj/portal';

Future<void> openExternal(String url) =>
    launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
