# Store listing text

Source of truth for the Play Store listing copy, one folder per Play locale.
Filenames and the folder layout match what `fastlane supply` expects under
`fastlane/metadata/android/`, so this can be wired into a release script later
without rewriting anything.

```
store_listing/<locale>/title.txt              -> App name          (max 30 chars)
store_listing/<locale>/short_description.txt  -> Short description (max 80 chars)
store_listing/<locale>/full_description.txt   -> Full description  (max 4000 chars)
```

Locales present: `en-US` (source), `hi-IN`, `mr-IN`.

## Android phone screenshots

Upload the eight 1080 × 1920 PNGs in [phoneScreenshots](en-US/images/phoneScreenshots/) in order from **01 Dashboard** to **08 Profile**. A single glass curve runs through the set. Keep the original edges so the colours and curve line up as you swipe.

The README uses two lossless previews, [screens 1–4](../docs/readme/screens-01-04.png) and [screens 5–8](../docs/readme/screens-05-08.png). The [full panorama](../docs/readme/panorama.png) shows all eight together.

Use the [1024 × 500 feature graphic](en-US/images/featureGraphic.png) in Google Play’s feature graphic field.

The slides show AttendEase in dark mode with fictional records inside an Obsidian [Google Pixel 11 Pro XL](https://store.google.com/us/product/pixel_11_pro_specs?hl=en-US) mockup. The frame uses the phone’s 1344 × 2992 display proportions. The app views come from Android emulator and Flutter widget captures.

| File | Suggested alt text |
| --- | --- |
| [01](en-US/images/phoneScreenshots/01-dashboard.png) | Dashboard with overall attendance and a weekly planner. Green dates are days you can miss. Red dates are days to attend. |
| [02](en-US/images/phoneScreenshots/02-forecast.png) | Attendance Forecast compares attending all lectures, keeping your recent pace and following a custom plan. |
| [03](en-US/images/phoneScreenshots/03-calendar.png) | December 23 is selected in Calendar. Two lectures are marked present and one absent, with Add record below. |
| [04](en-US/images/phoneScreenshots/04-subject.png) | Computer Networks attendance with upcoming dates you can miss and a graph of past attendance. |
| [05](en-US/images/phoneScreenshots/05-nightly.png) | SAP auto-refresh settings with Nightly fetch enabled for 10:15 PM. |
| [06](en-US/images/phoneScreenshots/06-import.png) | PDF import with options to select a saved report or download one from SAP. |
| [07](en-US/images/phoneScreenshots/07-timetable.png) | Weekly timetable editor with a weekday selected and lectures listed in order. |
| [08](en-US/images/phoneScreenshots/08-profile.png) | Profile with the current semester, attendance summary and personal settings. |

## Foldable screenshots

The [alternate glass designs](en-US/alternate/foldableScreenshots/) pair the same screens with the phone gallery’s gradient and captions.

Use the eight PNGs in [foldableScreenshots](en-US/images/foldableScreenshots/) for the **Foldable Screenshots** section. The first three files cover all three required shapes. They show the app in dark mode with sample records on Android emulators configured for the [Google Play capture dimensions](https://developer.android.com/google/play/requirements/screenshots-android-cli).

| Display | Dimensions | Screens |
| --- | --- | --- |
| Square inner display | 2106 × 2106 | [01 Dashboard](en-US/images/foldableScreenshots/01-dashboard-square.png), [04 Calendar](en-US/images/foldableScreenshots/04-calendar-square.png), [08 Profile](en-US/images/foldableScreenshots/08-profile-square.png) |
| Wide inner display | 2688 × 2016 | [02 Forecast](en-US/images/foldableScreenshots/02-forecast-wide.png), [05 Subject history](en-US/images/foldableScreenshots/05-subject-wide.png), [07 Timetable](en-US/images/foldableScreenshots/07-timetable-wide.png) |
| Portrait outer display | 1260 × 2016 | [03 PDF import](en-US/images/foldableScreenshots/03-import-cover.png), [06 Nightly fetch](en-US/images/foldableScreenshots/06-nightly-cover.png) |

## Getting this into Play Console

There is **no file import for store listing text** in Play Console. Three routes:

1. **Manual (what to do now).** Main store listing for `en-US`. For the others:
   Main store listing -> Manage translations -> Select languages -> add Hindi
   and Marathi -> paste from the files here.
2. **AI / machine translation.** Grow users -> Translations -> Store listings and
   products -> Create order. This translates the English listing itself; it takes
   no input file. Results land under "Review and apply". If you use this instead
   of the `hi-IN` / `mr-IN` files above, paste whatever Play produced back into
   those files so this folder stays the source of truth.
3. **Scripted.** `fastlane supply` reading this tree, or the Play Developer
   Publishing API (`edits.listings.update`, one call per language).

## House rules for edits

- `title.txt` stays `AttendEase` in every locale — it is the brand, not a phrase
  to translate.
- Every claim must be true of the **Android** build. In particular the privacy
  line ("the PDF is never uploaded") holds because Android parses reports with
  `LocalPdfParser`; the Gemini backend upload is web-only. If that ever ships on
  Android, this copy and the Data safety form both have to change.
- No "best", "#1", "download now", no emoji, no testimonials, no third-party
  trademarks — Play's Metadata policy rejects all of these.
- Keep the feature list in sync with the app. Removing a feature means editing
  every locale here, not just `en-US`.
