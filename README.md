# AttendEase

Can you miss Friday's lectures and still meet your attendance targets? AttendEase helps SVKM students work that out from their SAP attendance report, subject by subject. It supports Degree College and Junior College (FYJC and SYJC).

[Open the web planner](https://attendease-cbc6f.web.app/web/home) · [Get the Android app](https://play.google.com/store/apps/details?id=com.parthm.attendease)

![Android dashboard, subject reports and attendance calendar](assets/All%208%20screens/all_screens.png)

## On the web

Open a detailed SAP attendance PDF to see your attendance and plan a day off. The lecture budget shows how many of the next 10 or 20 classes you need to attend, with a subject breakdown. Edit the detected timetable to account for schedule changes.

SAP reports are read and saved in your browser without an account. For other formats, signed-in users can opt into server analysis, which returns subject totals. Replacing the report also replaces your local edits.

## On Android

Mark lectures as you go, export a subject report, or fetch attendance directly from SAP. The app can refresh your current semester when you open it. From **Profile → Active Semester**, switch to an older semester to fetch its report, or fetch all missing past semesters together. Portal credentials stay on your phone.

## Run locally

Use Flutter with Dart 3.10.7 or a later 3.x release. On a fresh checkout, install the Firebase and FlutterFire CLIs and configure your own Firebase project for Android and Web. Enable Email/Password and Google sign-in and Cloud Firestore for account features.

```sh
flutter pub get
flutterfire configure
flutter run -d chrome
```

For Android, select your device with `flutter run -d <device-id>`. Run `flutter test` to check your changes.

[Attendance calculations](docs/ATTENDANCE_CALCULATION_AND_SKIP_LOGIC.md) · [Optional analysis backend](backend/README.md) · [Release guide](RELEASING.md) · [MIT license](LICENSE)
