import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import '../models/subject.dart';
import '../screens/auth/forgot_password_screen.dart';
import '../screens/auth/login_screen.dart';
import '../screens/auth/signup_screen.dart';
import '../screens/calendar/calender_screen.dart';
import '../screens/dashboard/attendance_forecast_screen.dart';
import '../screens/dashboard/dashboard_screen.dart';
import '../screens/dashboard/refresh_pdf_screen.dart';
import '../screens/profile/account_settings_screen.dart';
import '../screens/profile/auto_refresh_settings_screen.dart';
import '../screens/profile/bug_report_screen.dart';
import '../screens/profile/faq_screen.dart';
import '../screens/profile/profile_screen.dart';
import '../screens/report/report_screen.dart';
import '../screens/report/subject_detail_screen.dart';
import '../screens/root/root_screen.dart';
import '../screens/setup/add_subjects_screen.dart';
import '../screens/setup/attendance_criteria_screen.dart';
import '../screens/setup/basic_info_screen.dart';
import '../screens/setup/fetch_sap_screen.dart';
import '../screens/setup/sap_pending_screen.dart';
import '../screens/setup/setup_choice_screen.dart';
import '../screens/setup/timetable_setup_screen.dart';
import '../screens/setup/upload_pdf_screen.dart';
import 'account_page.dart';

/// Builds a screen of the signed-in app. Every such screen is created here and
/// nowhere else in the router, so the public website can leave them all out of
/// its first download (see account_page_loader_web.dart).
Widget buildAccountPage(AccountPage page, [Object? arg]) => switch (page) {
  AccountPage.root => RootScreen(
    navigationShell: arg as StatefulNavigationShell,
  ),
  AccountPage.dashboard => const DashboardScreen(),
  AccountPage.forecast => const AttendanceForecastScreen(),
  AccountPage.subject => switch (arg) {
    final SubjectReportArgs report => SubjectDetailScreen(
      subject: report.subject,
      reportRange: report.range,
      reportLabel: report.label,
      collegeType: report.collegeType,
      juniorOverallSafe: report.juniorOverallSafe,
    ),
    _ => SubjectDetailScreen(subject: arg as Subject),
  },
  AccountPage.calendar => const CalendarScreen(),
  AccountPage.profile => const ProfileScreen(),
  AccountPage.editBasic => const BasicInfoScreen(isEditMode: true),
  AccountPage.editSubjects => const AddSubjectsScreen(isEditMode: true),
  AccountPage.editTimetable => const TimetableSetupScreen(isEditMode: true),
  AccountPage.editCriteria => const AttendanceCriteriaScreen(isEditMode: true),
  AccountPage.report => const ReportScreen(),
  AccountPage.refreshPdf => const RefreshPdfScreen(),
  AccountPage.account => const AccountSettingsScreen(),
  AccountPage.bugReport => const BugReportScreen(),
  AccountPage.developer => developerPage?.call() ?? const SizedBox.shrink(),
  AccountPage.faq => const FaqScreen(),
  AccountPage.autoRefresh => AutoRefreshSettingsScreen(
    suggestNewTime: arg == true,
  ),
  AccountPage.login => const LoginScreen(),
  AccountPage.signup => const SignupScreen(),
  AccountPage.forgotPassword => const ForgotPasswordScreen(),
  AccountPage.sapPending => const SapPendingScreen(),
  AccountPage.setup => const SetupChoiceScreen(),
  AccountPage.setupUpload => const UploadPdfScreen(),
  AccountPage.setupFetch => const FetchSapScreen(),
  AccountPage.setupBasic => BasicInfoScreen(
    isEditMode: false,
    prefilledData: arg as Map<String, dynamic>?,
  ),
  AccountPage.setupCriteria => const AttendanceCriteriaScreen(
    isEditMode: false,
  ),
  AccountPage.setupSubjects => const AddSubjectsScreen(isEditMode: false),
  AccountPage.setupTimetable => const TimetableSetupScreen(isEditMode: false),
};
