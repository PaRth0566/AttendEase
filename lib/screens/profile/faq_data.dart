class FaqItem {
  const FaqItem(this.question, this.answer);
  final String question;
  final String answer;

  bool matches(String query) =>
      question.toLowerCase().contains(query) ||
      answer.toLowerCase().contains(query);
}

class FaqSection {
  const FaqSection(this.title, this.items);
  final String title;
  final List<FaqItem> items;
}

const faqSections = <FaqSection>[
  FaqSection('Getting started', [
    FaqItem(
      'Which version of AttendEase should I use?',
      'Use the public website to try the sample dashboard or plan with a report saved in your browser. The signed-in web app has an account dashboard, calendar, and cloud backup and restore. Android also supports manual tracking, direct SAP fetch, automatic refresh, and PDF export.',
    ),
    FaqItem(
      'Which colleges and reports are supported?',
      'AttendEase supports detailed SVKM SAP attendance PDFs for Degree College and Junior College (FYJC and SYJC). Degree students can configure subject targets. The Junior College planner uses a fixed 75% overall target.',
    ),
    FaqItem(
      'Is AttendEase an official college service?',
      'AttendEase is an independent student project. SVKM, Mithibai, NM College and their affiliated institutions do not operate or endorse it. Check your college’s official records and attendance rules before acting on a forecast.',
    ),
  ]),
  FaqSection('PDF imports and SAP fetch', [
    FaqItem(
      'How do I add a report on the website?',
      'Download a detailed attendance PDF from the SAP portal and choose it on AttendEase. A report with lecture dates and statuses enables the calendar, timetable and planner. Android can also open an attendance PDF shared from another app.',
    ),
    FaqItem(
      'What if my PDF cannot be read?',
      'Try exporting the detailed attendance report from SAP again. For other formats, the website may offer optional AI analysis after you sign in. With your approval it sends the PDF to the analysis service and Google Gemini and returns subject totals. Those totals cannot power the lecture calendar or timetable forecasts.',
    ),
    FaqItem(
      'What does direct SAP fetch do on Android?',
      'With your authorization, your phone signs in directly to SVKM and downloads your attendance report. It identifies Degree College or Junior College from the periods SAP lists. The fetch is read-only. The website uses manual PDF import for SAP reports.',
    ),
    FaqItem(
      'Can I fetch an earlier semester or term?',
      'On Android, switch to it in Profile → Active Semester or Active Term. Use the fetch button on its empty dashboard if SAP still lists that report. Degree students can also fetch multiple missing semesters together.',
    ),
    FaqItem(
      'When is SAP fetch available?',
      'Direct fetch follows the SAP attendance download window, 6 PM to 7 AM, and may enforce a cooldown after a successful fetch. If SAP is unavailable or you already have a PDF, use manual import.',
    ),
    FaqItem(
      'How do automatic checks and Nightly fetch work?',
      'Auto-refresh checks for a newer report when you open Android. In Profile → Auto-Refresh from SAP, enable Nightly fetch to schedule a check while the app is closed. Use the assigned time, between 6 PM and 10 PM, or choose one between 6:00 PM and 6:59 AM. A failed scheduled check can retry up to twice, 15 minutes apart, during the download window. If your phone has no internet, it checks again every 30 minutes until the window closes; if the whole night is missed, AttendEase tells you when you next open it and offers to change the time. Android battery restrictions can delay it, so set AttendEase’s battery usage to Unrestricted if needed. Fetch notifications are silent from 10 PM to 7 AM.',
    ),
    FaqItem(
      'Can I pause automatic checks or remove my SAP login?',
      'In Android Profile → Auto-Refresh from SAP, pause automatic checks to keep your login and schedule while stopping automatic fetches. You can still use Fetch Now. Disconnect SAP Portal removes the encrypted login stored on the phone. Your imported attendance stays available.',
    ),
  ]),
  FaqSection('Planning attendance', [
    FaqItem(
      'How do I plan a day off?',
      'On the public website, open Plan a day off, choose a date and mark the lectures you would miss. Unchecked lectures count as attended for the estimate. Save to Calendar to keep the plan in this browser. Your college’s attendance record is unchanged.',
    ),
    FaqItem(
      'How do I use the lecture budget and term projection?',
      'The lecture budget shows how many of the next 10, next 20, or a custom number of lectures you need to attend. It checks subject minimums when they apply. Update your timetable, targets and term end date to make the projection reflect your schedule.',
    ),
    FaqItem(
      'How does Android know my timetable?',
      'It works your timetable out from the lectures SAP records and updates it with every fetch or import. In the first weeks of a semester that is still a guess, so open Profile → Weekly timetable and upload a photo or PDF of your timetable to get it right straight away. The photo is read on your phone and isn’t uploaded anywhere. If SAP shows different lectures in the same slot, the app asks you which one is right.',
    ),
    FaqItem(
      'Why does my percentage differ from SAP?',
      'AttendEase uses your latest imported report and any edits you made. SAP might have newer attendance or apply rules that the planner cannot infer. Import a fresh report and verify the result against the official portal.',
    ),
  ]),
  FaqSection('Accounts, privacy and data deletion', [
    FaqItem(
      'Where does my attendance data go?',
      'A report imported on the public website, plus its settings and edits, stays in that browser profile. Android and the signed-in web app keep working data on the device or browser and can back up extracted academic records to Firebase for your account. SAP credentials and original SAP PDFs are excluded from cloud attendance backups.',
    ),
    FaqItem(
      'Can I use Android as a guest or offline?',
      'Android Guest mode uses a temporary Firebase session with local records and no cloud attendance backup. Link the guest to a permanent account before signing out or switching devices if you want to keep the records. Once set up, local tracking and calculations can work offline. Fetching and cloud features need internet.',
    ),
    FaqItem(
      'Does AttendEase use analytics or show ads?',
      'AttendEase does not show ads or sell your personal data. The Android app uses Firebase Analytics for app usage and device information, including the Android advertising ID when available. See the Privacy Policy for details.',
    ),
    FaqItem(
      'How do I delete my account or browser report?',
      'For an AttendEase account, open Profile → Account Settings → Delete Account in Android or the signed-in web app. You can also request deletion by email from the Delete Account & Data page. For a public website report, open Profile and use Delete saved report to clear it from that browser.',
    ),
    FaqItem(
      'How can I report a problem?',
      'Use Report a Bug in the app or email parthrathod05066@gmail.com. Include the screen, the steps you took and your device or browser version. Remove SAP credentials and personal attendance details before sharing screenshots.',
    ),
  ]),
];
