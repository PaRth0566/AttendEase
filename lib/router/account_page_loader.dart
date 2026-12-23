import 'package:flutter/widgets.dart';

import 'account_page.dart';
import 'account_pages.dart';

/// The Android app ships as one file, so its screens are always there.
/// See account_page_loader_web.dart for the browser.
Future<void> loadAccountPages() async {}

Widget accountPage(AccountPage page, [Object? arg]) =>
    buildAccountPage(page, arg);
