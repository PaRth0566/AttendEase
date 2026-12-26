import 'package:flutter/widgets.dart' show Widget;

/// Builds the developer page. The page is never committed, so nothing tracked
/// may import it: `lib/main_developer.dart`, which is not committed either, sets
/// this before the app starts. See "The developer page" in RELEASING.md.
Widget Function()? developerPage;

/// Whether this build has the developer page, and the row on Profile that opens
/// it. App bundles for the Play Store never do.
bool get hasDeveloperPage => developerPage != null;

/// The screens of the signed-in app, by name. Kept apart from the screens
/// themselves so naming one does not pull its code into the first download.
enum AccountPage {
  root,
  dashboard,
  forecast,
  subject,
  calendar,
  profile,
  editBasic,
  editSubjects,
  editTimetable,
  editCriteria,
  report,
  refreshPdf,
  account,
  bugReport,
  developer,
  faq,
  autoRefresh,
  login,
  signup,
  forgotPassword,
  sapPending,
  setup,
  setupUpload,
  setupFetch,
  setupBasic,
  setupCriteria,
  setupSubjects,
  setupTimetable,
}
