<p align="center">
  <a href="https://attendease-cbc6f.web.app/web/home"><img src="assets/icon/app_icon2.png" width="144" alt="AttendEase logo"></a>
</p>

<p align="center">
  <strong>AttendEase is an open-source attendance planner for college students.</strong><br>
  See which lectures you can miss and how many you need to attend to catch up.
</p>

<p align="center">
  <a href="https://attendease-cbc6f.web.app/web/home"><img src="docs/readme/web-planner.svg" alt="Try the web planner" width="156"></a>
  <a href="https://play.google.com/store/apps/details?id=com.parthm.attendease"><img src="docs/readme/google-play.svg" alt="Get it on Google Play" width="156"></a>
</p>

<p align="center">
  <a href="#get-started">Get&nbsp;started</a> &nbsp;·&nbsp;
  <a href="#screenshots">Screenshots</a> &nbsp;·&nbsp;
  <a href="#privacy">Privacy</a> &nbsp;·&nbsp;
  <a href="#run-locally">Run&nbsp;locally</a> &nbsp;·&nbsp;
  <a href="#contributing">Contributing</a>
</p>

<p align="center">
  <a href="docs/readme/attendease.png"><img src="docs/readme/attendease.png" width="100%" alt="Can you take Friday off? The Android dashboard shows which days you can miss, and the forecast shows how that changes your final percentage."></a>
</p>

## The cost of one absence

In the [web demo](https://attendease-cbc6f.web.app/web/home), you’ve attended **15 of 20** Computer Networks lectures. You’re exactly at the 75% subject target. You have three classes on Monday.

| Monday’s plan | Overall | Computer Networks |
| :--- | ---: | ---: |
| Attend all three | 84.7% | 16/21 · **76.2%** |
| Miss Data Structures | 83.1% | 16/21 · **76.2%** |
| Miss Computer Networks | 83.1% | 15/21 · **71.4%** |

Either absence leaves you at **83.1% overall**. If you miss Computer Networks, you’ll need to attend the next **three** lectures in that subject to reach 75% again.

## Get started

- **[Web planner](https://attendease-cbc6f.web.app/web/home)** · Try the sample without an account, or download your **detailed attendance PDF** from the SVKM SAP portal and choose **Import attendance PDF**. Check the detected timetable and set your term end date.
- **[Android](https://play.google.com/store/apps/details?id=com.parthm.attendease)** · Open a PDF in AttendEase, fetch it directly from SVKM, or enter your own subjects and weekly timetable. Manual tracking works at any college. Once set up, you can mark lectures, check forecasts offline and share a PDF summary.
- **[Account dashboard](https://attendease-cbc6f.web.app/login)** · Sign in to review your calendar and back up or restore attendance between Android and the web app. The public planner keeps a separate copy in your browser.

**Degree College** checks your overall target and subject minimums. **Junior College** (FYJC and SYJC) uses a fixed 75% overall target. You can still review each subject’s history. Lectures marked **Not Conducted** don’t count toward either percentage.

> [!NOTE]
> AttendEase is an independent student project. Check your college’s official records and rules before relying on a forecast.

## Screenshots

On the **Dashboard**, you can miss all the green days together if you attend the rest of the week. Tap a red day to see which target you’d fall below. In **Calendar**, select a date to review each lecture. In the example below, December 23 is amber because the student attended two of three classes.

[![Dashboard and weekly planner, term-end forecast, monthly calendar and subject history](docs/readme/screens-01-04.png)](docs/readme/screens-01-04.png)

[![Nightly SAP updates, PDF import, weekly timetable and profile](docs/readme/screens-05-08.png)](docs/readme/screens-05-08.png)

<p align="center">
  <a href="docs/readme/panorama.png">Full panorama</a> &nbsp;·&nbsp;
  <a href="store_listing/en-US/images/phoneScreenshots/">Individual screenshots</a>
</p>

<details>
<summary><strong>Explore the eight screens</strong></summary>

1. [Dashboard](store_listing/en-US/images/phoneScreenshots/01-dashboard.png) · Check your overall and subject percentages, then tap a day to see how many lectures you’d miss or which target is at risk.
2. [Attendance forecast](store_listing/en-US/images/phoneScreenshots/02-forecast.png) · Compare attending every lecture, continuing at your current pace and taking time off.
3. [Calendar](store_listing/en-US/images/phoneScreenshots/03-calendar.png) · As you switch dates, the heading rolls to the selected day. Use **All P** or **All A** to mark the whole day, or change a single lecture.
4. [Subject history](store_listing/en-US/images/phoneScreenshots/04-subject.png) · Drag on the graph to inspect a date or use two fingers to compare dates.
5. [Nightly fetch](store_listing/en-US/images/phoneScreenshots/05-nightly.png) · Schedule updates while the app is closed.
6. [PDF import](store_listing/en-US/images/phoneScreenshots/06-import.png) · Start midway through a term with your lecture history in place.
7. [Weekly timetable](store_listing/en-US/images/phoneScreenshots/07-timetable.png) · Review the schedule learned from your reports and correct individual days.
8. [Profile](store_listing/en-US/images/phoneScreenshots/08-profile.png) · Switch semesters and manage attendance targets, refresh settings and your timetable.

</details>

<details>
<summary><strong>How do I plan a day off?</strong></summary>

On the web, open **Plan a day off**, choose a date and tick the lectures you would miss. The planner counts the rest as attended. **Save to Calendar** keeps the plan in this browser. It never changes your college record.

Use the **lecture budget** to see how many of the next 10, 20 or a custom number of lectures you need to attend. On Android, open **Dashboard → Overall Attendance → Attendance Forecast** to see how a planned absence changes your term-end percentage. [See a day-off example](docs/readme/day-off.png).

[How the planner checks your targets](docs/ATTENDANCE_CALCULATION_AND_SKIP_LOGIC.md)

</details>

<details>
<summary><strong>How do I keep SAP reports up to date?</strong></summary>

Android can check for a newer report when you open the app. For automatic downloads while it’s closed, go to **Profile → Auto-Refresh from SAP → Nightly fetch**. AttendEase assigns an evening slot between **6 PM and 10 PM IST**. You can choose a different time anywhere in the **6:00 PM to 6:59 AM IST** download window.

- **First import** — If the portal is closed, schedule a one-time fetch or import a PDF while you wait.
- **Earlier reports** — Switch semester or term in **Profile** and fetch from the empty dashboard if SAP still lists the report. Degree students can fetch several missing semesters together.
- **Delayed updates** — Check Android’s battery restrictions. A failed fetch can retry twice, 15 minutes apart, within the download window. Notifications are silent from 10 PM to 7 AM.

On the web, download a fresh PDF from SAP and import it manually. Replacing a saved report also replaces its edits.

</details>

## Privacy

| Feature | Where your data goes |
| :--- | :--- |
| Detailed SAP PDFs | Android and the web planner read supported PDFs locally. The public planner keeps records, edits and plans in your browser. Clear them under **Profile → Delete saved report**. |
| Direct SAP fetch | Your phone signs in directly to SVKM. Saved credentials are encrypted on the phone. Disconnecting SAP removes them and keeps your imported records. |
| Cloud backup | An account can back up extracted records to Firebase. Backups exclude SAP passwords and original PDFs. Android guest records have no cloud backup. |
| Other PDF formats | With your consent, the signed-in web flow can send an unsupported PDF to the analysis service and Google Gemini. It returns subject totals only. The calendar and forecast need lecture dates and marks. |

[Privacy policy](https://attendease-cbc6f.web.app/privacy-policy) · [Delete account and data](https://attendease-cbc6f.web.app/delete-account) · [FAQ](https://attendease-cbc6f.web.app/web/faq)

## Run locally

Use Flutter with [Dart `^3.10.7`](pubspec.yaml), Chrome or the Android SDK, and the Firebase CLI. You’ll need your own Firebase project. SAP reports work without the optional Node.js service.

```sh
git clone https://github.com/PaRth0566/AttendEase.git
cd AttendEase
flutter pub get
firebase login
dart pub global activate flutterfire_cli
```

Replace `YOUR_PROJECT_ID` with your Firebase project ID. The checked-in [Firebase alias](.firebaserc) points to the hosted app, so specify your project explicitly.

```sh
flutterfire configure --project=YOUR_PROJECT_ID --platforms=android,web
flutter run -d chrome
```

Keep the generated `lib/firebase_options.dart` and `android/app/google-services.json` out of Git. For Android, enable **Anonymous** sign-in for guest mode, run `flutter devices`, then `flutter run -d DEVICE_ID` with the listed ID.

<details>
<summary><strong>Accounts, backup and optional PDF analysis</strong></summary>

- Enable **Email/Password** and **Google** in Firebase Authentication. For Android Google sign-in, register the SHA-1 fingerprint of the build you’re using.
- For cloud backup, create a Cloud Firestore database in your project and deploy the [rules](firestore.rules) with `firebase deploy --only firestore:rules --project YOUR_PROJECT_ID`.
- For other PDF formats, the [Express backend](backend/README.md) uses Node.js 22.13+, Firebase Admin credentials and a server-side `GEMINI_API_KEY`. The [web importer](lib/services/web_report_importer.dart) points to the hosted endpoint. Change it to your own service when testing a local backend.

</details>

### Find your way around the code

| Area | Start here |
| :--- | :--- |
| Attendance rules | [Skip calculations](lib/utils/calculation_utils.dart) · [Projections](lib/utils/attendance_projection.dart) · [Lecture budget](lib/screens/web/web_lecture_budget.dart) |
| Reports and schedules | [PDF parser](lib/services/local_pdf_parser.dart) · [Timetable learning](lib/services/timetable_learner.dart) · [PDF export](lib/services/attendance_report_pdf.dart) |
| Android updates | [SAP portal](lib/services/portal/) · [Refresh scheduling](lib/services/scheduled_fetch_service.dart) · [Android alarms](android/app/src/main/kotlin/com/parthm/attendease/NightlyFetch.kt) |
| Storage | [SQLite](lib/database/) · [Browser reports](lib/services/web_report_store.dart) · [Cloud backup](lib/services/cloud_sync_service.dart) |
| Flutter UI | [Screens](lib/screens/) · [Widgets](lib/widgets/) · [Theme](lib/theme/) · [Shaders](shaders/) |

## Contributing

[Open an issue](https://github.com/PaRth0566/AttendEase/issues) or use **Profile → Report a Bug**. Include the screen, steps to reproduce and device or browser version. Remove names, student IDs, login details and attendance records from examples.

For a pull request, add a regression test for changed behaviour and reuse the [theme tokens](lib/theme/) for colours, spacing and motion. Run the Flutter checks and, for website changes, the Node.js tests.

```sh
flutter analyze
flutter test
node --test test/site_static.test.cjs test/web_startup.test.cjs
```

<details>
<summary><strong>Dependencies and credits</strong></summary>

Read the local patch notes before upgrading [liquid_glass_widgets](third_party/liquid_glass_widgets/README.attendease.md) or [liquid_glass_easy](third_party/liquid_glass_easy/README.attendease.md). The page-title blur was independently implemented, inspired by [expo-progressive-blur](https://github.com/rit3zh/expo-progressive-blur) by rit3zh. The [interface sounds](third_party/beui_sounds/README.attendease.md) come from beUI.

</details>

---

<p align="center">
  <a href="LICENSE">MIT license</a> &nbsp;·&nbsp;
  <a href="RELEASING.md">Release guide</a> &nbsp;·&nbsp;
  <a href="store_listing/">Play Store listing</a>
</p>
