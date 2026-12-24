<div align="center">
  <h1>AttendEase</h1>
  <img src="assets/icon/app_icon2.png" alt="Attend Ease Logo" width="120" height="120" /><br /><br />
<a href="https://play.google.com/store/apps/details?id=com.parthm.attendease"><img src="https://img.shields.io/badge/Get_it_on-Google_Play-2D80EC?style=flat&labelColor=333333&logo=googleplay&logoColor=white" alt="Get it on Google Play" width="315" height="40" hspace="8" vspace="4" /></a><a href="https://attendease-cbc6f.web.app/web/home"><img src="https://img.shields.io/badge/Open_the-Website-ff9a00?style=flat&labelColor=333333&logo=firebase&logoColor=FFCA28" alt="Open the AttendEase website" width="298" height="40" hspace="8" vspace="4" /></a><br><br>
<a href="https://play.google.com/store/apps/details?id=com.parthm.attendease"><img src="https://img.shields.io/badge/version-1.1.4-22C55E?labelColor=333333&logo=googleplay&logoColor=white" alt="version 1.1.4" height="24" hspace="6" vspace="3" /></a><img src="https://img.shields.io/badge/platforms-Android%20%7C%20Web-A855F7?labelColor=333333" alt="platforms: Android and Web" height="24" hspace="6" vspace="3" /><a href="https://docs.flutter.dev/release/archive"><img src="https://img.shields.io/badge/Dart-3.10.7%2B-40C4FF?labelColor=333333&logo=dart&logoColor=40C4FF" alt="Dart 3.10.7+" height="24" hspace="6" vspace="3" /></a><a href="./LICENSE"><img src="https://img.shields.io/badge/license-MIT-D97706?labelColor=333333&logo=opensourceinitiative&logoColor=white" alt="MIT license" height="24" hspace="6" vspace="3" /></a>
</div>

---
### 📖 Description

<img src="assets/All%209%20Screens/feature%20banner.png" alt="AttendEase dashboard and overnight attendance sync" width="100%" />

**AttendEase** helps SVKM students answer *can I skip this lecture and still meet my attendance targets?* Import a detailed SAP attendance PDF to see your overall and subject attendance, look back at individual lectures, and plan what to attend next. AttendEase supports Degree College and Junior College (FYJC and SYJC).

### Where to use AttendEase

- **Android app** offers manual attendance tracking, SAP PDF import, and direct SAP fetching with optional auto-refresh. [Get AttendEase on Google Play](https://play.google.com/store/apps/details?id=com.parthm.attendease)
- **Public website** opens without an account. Try the sample dashboard or import a detailed SAP PDF to use the browser planner. [Open the website](https://attendease-cbc6f.web.app/web/home)
- **Signed-in web app** opens from **Log in** or **Web app** in the website header. It includes the account dashboard, calendar, profile, and cloud backup and restore. Download PDFs manually using the SAP Portal link and import them into the app.

> [!IMPORTANT]
> Verify your attendance against official college records before acting on a projection. Forecasts use your report, attendance targets, and weekly timetable.

---

### 📸 Screenshots

<div align="center">
  <a href="assets/All%209%20Screens/all_screens.png"><img src="assets/All%209%20Screens/all_screens.png" alt="Nine AttendEase slides showing the dashboard, skip planner, PDF import, nightly sync, subject details, calendar, analytics, PDF export, and profile" width="100%" /></a>
  <p align="center">
  <sub>
    <i>Dashboard · Skip Planner · PDF Import · Nightly SAP Sync · Subject Details</i><br />
    <i>Monthly Calendar · Attendance Analytics · PDF Export &amp; Share · Profile &amp; Settings</i>
    <br /><br />
    Tap the strip to open it full size.
  </sub>
</p>
</div>

---

### ✨ Features

#### 📥 Getting your data in

- **Local PDF import** reads Degree and Junior College SAP reports, identifies the semester or term, and imports individual lecture dates, times, and statuses. On Android, you can also open or share a PDF directly to AttendEase.
- **Direct SAP fetch on Android** detects Degree College or Junior College from the periods listed in your SVKM account. It fetches your current Degree semester or your FYJC or SYJC attendance from 1 June to today. To fetch a past report, switch to it under **Profile → Active Semester** or **Active Term**, then use the fetch button on its empty dashboard if SAP still lists the report. Degree students can also fetch multiple missing semesters together.
- **Schedule your first SAP import on Android** when the portal is closed. Choose a one-time slot in the 6:00 PM to 6:59 AM IST download window. The setup screen shows the next attempt and lets you import a PDF while you wait. Recurring nightly updates use a separate schedule that you can manage in **Profile → Auto-Refresh from SAP**.
- **Optional Android auto-refresh** checks for a newer report for your current period when you open the app. Under **Profile → Auto-Refresh from SAP**, you can pause or resume automatic checks and manage your saved login. If you choose to save your SAP credentials, they stay in encrypted storage on your phone.
- **Nightly fetch on Android** can run with the app closed. Turn it on under **Profile → Auto-Refresh from SAP** and use the time assigned to your phone or choose a time between 6:00 PM and 6:59 AM. Failed fetches can retry up to twice, 15 minutes apart, while the portal download window is open. Notifications are silent from 10:00 PM to 7:00 AM. Set AttendEase’s Android battery usage to **Unrestricted** so battery saving is less likely to delay or stop the fetch.
- **Android re-import and manual setup** let you refresh an existing report, or add subjects and a timetable yourself. The app asks before replacing data when a report belongs to a different student or course.

#### 📊 Making sense of it

- **Degree and Junior College rules** handle configurable subject targets for Degree College and a fixed 75% overall target for FYJC and SYJC.
- **Skip and recovery estimates** show how many classes you can miss, how many you need to attend, and which days can be taken off together. See [Attendance Calculation & Skip Logic](docs/ATTENDANCE_CALCULATION_AND_SKIP_LOGIC.md).
- **Attendance Forecast on Android** opens from the Dashboard’s **Overall Attendance** card. Compare your running attendance with term-end projections for attending every lecture, keeping your recent pace, or missing selected lectures. The dotted projection lines draw from left to right together when you switch planning modes or apply an absence date selection. The forecast uses your saved timetable and recurring lecture times recognized in your SAP reports, recalculates when records change, and works offline.
- **Subject attendance line graphs on Android** show how your running percentage changed over time. The solid line draws from left to right when you open a subject from the Dashboard. Drag one finger to inspect a date or hold two fingers to compare dates. The graphs update when you change a record or import a new report, and the tooltips follow your light or dark theme. Both charts show their lines immediately when system animations are disabled.
- **A timetable that keeps up on Android.** Every import works the weekly timetable out again from all the lectures on record, so it settles as the college does and follows later changes. When the records point two ways, the app asks, one tap per question, each time you open it until you answer. You can also upload a photo or PDF of your timetable; it is read on the phone, matched to SAP’s subject names and shown for you to check. Days you edit yourself are kept unless later lectures disagree.
- **Calendar and subject reports** show lecture-by-lecture history, including scheduled lectures marked **Not Conducted** when the SAP report leaves them out. On Android you can mark attendance, edit records, and export or share PDF reports.
- **Interactive web landing page** previews the day-off planner, term-end graph, attendance grid, and lecture budget using a sample report.
- **Web day-off planner and lecture budget** let you try missing specific classes, save the plan to Calendar, and see how many lectures you need to attend. Choose the next 10 or 20 lectures or enter a custom count. The budget shows an overall minimum and includes subject minimums when subject targets apply.
- **Web projections and attendance grid** compare term-end scenarios and show how much of each day you attended. Edit the detected timetable or set the term end date to refine the forecast.

#### 🔐 Platform & privacy

- **Public website storage** keeps the parsed SAP report, saved attendance edits and simulations, targets, timetable, and term end date in the same browser. Returning visitors can reopen the saved dashboard. Replacing the report replaces its saved edits.
- **Optional web analysis** is available to signed-in users for other PDF formats. The browser sends the PDF to the analysis service only after consent. This returns subject totals. The calendar and timetable-based insights use detailed SAP reports.
- **Account features** include Firebase sign-in and optional attendance backup and restore across Android and the signed-in web app. On Android, verified accounts can also back up and restore the term-end dates they explicitly set for their forecasts. The public website’s saved report and simulations stay in the browser.
- **Android features** include an interactive feature tour and in-app updates for Google Play installs.

#### 🎨 Look and feel

- **Android** uses liquid glass navigation and keeps tabs mounted when you swipe between them. Expanding page transitions keep the scrollable area the same size as the animation settles, and scrolling stops at the edges without bouncing or stretching. You can turn vibrations on or off under **Profile → Haptic Feedback**.
- **Public website** uses a responsive layout with edge-to-edge bottom navigation on phones and a circular light/dark reveal that takes 450 ms in either direction.
- **Signed-in web app** uses the app’s original light and dark palettes and a 300 ms crossfade. During browser startup or graphics recovery, AttendEase keeps a loading screen visible while the page reopens.

---

### 🛠 Requirements

- **Flutter SDK** with Dart `^3.10.7`, as declared in [pubspec.yaml](pubspec.yaml).
- **Android SDK** for Android development or **Chrome** for the web preview.
- **Firebase project** for generated Android and web configuration. Enable Email/Password and Google sign-in and Cloud Firestore to use account features.
- **Node.js 22.13+** for the optional Gemini analysis backend.

---

### 🚀 Getting Started

Clone the repository and install dependencies.

```bash
git clone https://github.com/PaRth0566/AttendEase.git
cd AttendEase
flutter pub get
```

Generate your Firebase configuration for Android and Web. The generated `lib/firebase_options.dart` and `android/app/google-services.json` live outside version control.

```bash
dart pub global activate flutterfire_cli
flutterfire configure --platforms=android,web
```

For Android Google sign-in, register the SHA-1 fingerprints for the builds you use in your Firebase project. For cloud backup, deploy [firestore.rules](firestore.rules) to that project.

```bash
flutter run -d chrome
flutter run -d <android-device-id>
```

The local SAP PDF workflow runs without the analysis backend. See the [backend guide](backend/README.md) for the optional Gemini service and the [release guide](RELEASING.md) for Android and web builds.

---

### 🛠 Tech Stack

<p align="left"><a href="https://flutter.dev/"><img src="https://img.shields.io/badge/Flutter-00CCFF?labelColor=333333&logo=Flutter&logoColor=00CCFF" alt="Flutter" height="30" hspace="4" vspace="3" /></a><a href="https://dart.dev/"><img src="https://img.shields.io/badge/Dart-40C4FF?labelColor=333333&logo=Dart&logoColor=40C4FF" alt="Dart" height="30" hspace="4" vspace="3" /></a><a href="https://ai.google.dev/"><img src="https://img.shields.io/badge/Google_AI_Studio-8E75FF?labelColor=333333&logo=GoogleGemini&logoColor=8E75FF" alt="Google AI Studio" height="30" hspace="4" vspace="3" /></a><a href="https://firebase.google.com/"><img src="https://img.shields.io/badge/Firebase-FFCA28?labelColor=333333&logo=Firebase&logoColor=FFCA28" alt="Firebase" height="30" hspace="4" vspace="3" /></a><br /><a href="https://nodejs.org/"><img src="https://img.shields.io/badge/Node.js-339933?labelColor=333333&logo=nodedotjs&logoColor=339933" alt="Node.js" height="30" hspace="4" vspace="3" /></a><a href="https://www.sqlite.org/"><img src="https://img.shields.io/badge/SQLite-007FFF?labelColor=333333&logo=SQLite&logoColor=007FFF" alt="SQLite" height="30" hspace="4" vspace="3" /></a><a href="https://render.com/"><img src="https://img.shields.io/badge/Render-7B2BF9?labelColor=333333&logo=render&logoColor=7B2BF9" alt="Render" height="30" hspace="4" vspace="3" /></a></p>

**Key packages**

| Package | Role |
| :--- | :--- |
| `syncfusion_flutter_pdf` | On-device PDF parsing |
| `pdf` · `share_plus` | Report generation and sharing |
| `sqflite` · `..._ffi_web` | App database |
| `shared_preferences` | Browser report storage and app preferences |
| `firebase_auth` · `google_sign_in` | Authentication |
| `cloud_firestore` | Cloud backup and restore |
| `go_router` | Routing with redirect guards |
| `liquid_glass_widgets` | Glass nav surfaces (vendored) |
| `flutter_secure_storage` | On-device storage for saved SAP credentials |
| `flutter_local_notifications` | Android nightly fetch notifications |
| `in_app_update` · `in_app_review` | Play in-app updates and rating prompt |
| `package_info_plus` · `http` | Version display, backend upload |
| `file_picker` · `url_launcher` | Upload and external links |
| `connectivity_plus` | Network reachability |

**Backend**: Express 4, `firebase-admin` (ID-token verification), `express-rate-limit`, `multer` (in-memory), `file-type` (magic-byte PDF validation).

> [!NOTE]
> The project uses a vendored copy of `liquid_glass_widgets` 0.18.4 through `dependency_overrides`. Its patches cover the animated navigation indicator and clipping for the lightweight glass blur. [Vendored dependency notes](third_party/liquid_glass_widgets/README.attendease.md)
>
> The blur behind page titles is inspired by [expo-progressive-blur](https://github.com/rit3zh/expo-progressive-blur) by rit3zh. It is written from scratch and uses none of that project's code.

---

### 📂 Folder Structure
```text
AttendEase/
├── lib/
│   ├── screens/     # Feature UI (auth, dashboard, calendar, reports…)
│   ├── widgets/     # Shared dashboard actions, battery notices, overlays, nav icons
│   ├── theme/       # Tokens: colors, dimens, motion
│   ├── services/    # Auth, sync, SAP fetch and scheduling, PDF import/export, haptics
│   ├── database/    # SQLite helper + DAOs
│   ├── models/      # Subject, TimetableEntry
│   ├── utils/       # Skip projections, attendance math
│   └── router/      # GoRouter config + redirect guards
├── docs/            # Calculation logic & academic rules documentation
├── backend/         # Optional Gemini analysis and portal tooling
├── web/             # Browser shell and legal pages
├── test/            # Unit and widget tests
├── third_party/     # Vendored liquid_glass_widgets
├── firestore.rules  # Security rules
└── assets/          # Icons, images, static files
```
---

### 🧪 Tests

Run the analyzer and test suite before opening a pull request.

```bash
flutter analyze
flutter test
```

The suite covers PDF parsing and report routing, Degree and Junior College attendance rules, SAP college detection, nightly fetch scheduling and retries, lecture budgets, and report storage and restore. It also checks responsive web layouts, theme switching, haptic feedback, tab navigation, and scrolling during Android page transitions.

---

### 🤝 Contributing

Issues and pull requests are welcome. Please run `flutter analyze` and `flutter test` before opening a PR, and keep new colors, spacing, and motion routed through the tokens in `lib/theme/` rather than inlining literals.

Found a bug? The app has a built-in bug reporter under **Profile → Report a Bug**.

---
### 📄 License

Released under the <a href="./LICENSE"><img src="https://img.shields.io/badge/license-MIT-D97706?labelColor=333333&logo=opensourceinitiative&logoColor=white" alt="MIT license" height="24" align="center" /></a>
