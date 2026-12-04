// Static content for the Questions / FAQ screen. Answers reflect how the app
// actually works (on-device SAP fetch, keystore credentials, local parsing,
// per-account cloud backup) — keep them honest and in sync with the code.

class FaqItem {
  const FaqItem(this.question, this.answer);
  final String question;
  final String answer;
  bool matches(String q) =>
      question.toLowerCase().contains(q) || answer.toLowerCase().contains(q);
}

class FaqSection {
  const FaqSection(this.title, this.items);
  final String title;
  final List<FaqItem> items;
}

const List<FaqSection> faqSections = [
  FaqSection('Safety & Trust', [
    FaqItem(
      '''Is AttendEase safe to use?''',
      '''Yes. Your SAP password stays on your device, your attendance report is read and then discarded (never uploaded), and your data is private to your own account. There are no ads and we don't sell your data.''',
    ),
    FaqItem(
      '''Is this an official SVKM, Mithibai or NM College app?''',
      '''No. AttendEase is an independent, student-made tool. It is not affiliated with or endorsed by SVKM or any college or university. Always treat your college's official records as the final word.''',
    ),
    FaqItem(
      '''Who made this and how do I report a problem?''',
      '''It's a student project. Use "Report a Bug" in settings to send feedback or report any issue.''',
    ),
  ]),
  FaqSection('How AttendEase fetches your attendance from SAP', [
    FaqItem(
      '''How does the app actually get my attendance from SAP?''',
      '''When you tap fetch, the app signs in to the SVKM portal with your ID and password from your phone, opens your attendance section, requests your attendance report for the current term, and downloads it — all in the background. It then reads your subjects and attendance counts out of that report on your device.''',
    ),
    FaqItem(
      '''Does it open a browser? Can I see it happening?''',
      '''There's no visible browser. The app talks to the portal directly over the network — the same requests a browser would send — and just shows you a loading spinner, then the result.''',
    ),
    FaqItem(
      '''Does the fetch go through AttendEase's servers?''',
      '''No. Your phone talks straight to the SVKM portal. Your login and your report never pass through our servers — it's a direct, private connection between your device and SVKM.''',
    ),
    FaqItem(
      '''Is this hacking or scraping? Is it allowed?''',
      '''It's neither cracking nor bypassing anything. It logs in as you, with your password, and downloads your own report — exactly like you would by hand. It only automates the steps.''',
    ),
    FaqItem(
      '''How does it log in without a captcha?''',
      '''It uses the portal's mobile login, which doesn't present a captcha. It still uses your real ID and password — nothing is skipped, faked, or cracked.''',
    ),
    FaqItem(
      '''Does fetching change anything on my SAP account?''',
      '''No. It is strictly read-only — it only downloads your report. It never edits, submits, or marks anything on the portal.''',
    ),
    FaqItem(
      '''What exactly does it read from SAP?''',
      '''Only your attendance report (your subjects and present/total counts) for your term. It does not read your marks, fees, personal details, or anything else.''',
    ),
    FaqItem(
      '''What date range does it fetch?''',
      '''Your current semester, from its start up to today. Dates follow the SVKM calendar: odd semesters run June–October, even semesters November–March. AttendEase picks the semester in the portal for you, so there are no dates to set. For Junior College it fetches your whole FYJC or SYJC year, from 1 June up to today.''',
    ),
    FaqItem(
      '''Does it work for 11th and 12th (Junior College)?''',
      '''Yes. Sign in with your SVKM ID as usual. AttendEase finds out from the portal whether you are in Junior College (FYJC or SYJC) or Degree College, so there is nothing to choose.''',
    ),
    FaqItem(
      '''Can I get my previous semesters' attendance?''',
      '''Yes. Switch to that semester in Profile → Active Semester, then tap "Fetch Semester N from SAP" on its empty dashboard. It downloads that semester's full report from the portal (between 6 PM and 7 AM, like every fetch). If several past semesters are empty, "Fetch all missing semesters" downloads them all in one go, with a single sign-in.''',
    ),
    FaqItem(
      '''Can it fetch automatically every night?''',
      '''Yes. In Profile → Auto-Refresh from SAP, turn on "Nightly fetch". AttendEase gives your phone its own time, so that everyone doesn't load the college's server at once, and you can change it to any time between 6:00 PM and 6:59 AM. It fetches your attendance then — even with the app closed — and sends a notification with your latest percentage. The notification is silent from 10 PM to 7 AM. The fetch runs right at its time — even if you swiped the app away — and tries again up to twice, 15 minutes apart, if the portal can't be reached. Set the app's battery use to "Unrestricted" (AttendEase asks the first time you open it): without that, Android may run it up to 10 minutes late or stop it.''',
    ),
    FaqItem(
      '''Does it stay logged in to SAP all the time?''',
      '''No. It logs in only for that one fetch and the session ends right after. It doesn't keep a standing connection to the portal.''',
    ),
    FaqItem(
      '''Is my login pooled or shared with other users?''',
      '''No. Every student signs in from their own phone and connection — there is no central server logging in for everyone. That's part of what keeps it gentle on the portal.''',
    ),
    FaqItem(
      '''Could AttendEase's servers be hacked and leak my SAP password?''',
      '''Your SAP password is never on our servers — it lives only in your phone's encrypted keystore — so there is nothing on our side to leak.''',
    ),
    FaqItem(
      '''What happens if login fails or the portal is down?''',
      '''You get a clear message (wrong password, outside the download window, or portal unreachable). It retries once gently, and nothing incorrect is saved.''',
    ),
    FaqItem(
      '''Why does the first fetch take a few seconds?''',
      '''It does several steps in order — sign in, open the report page, select your term, download the report — over SVKM's servers, which can be slow in the evening.''',
    ),
    FaqItem(
      '''Why can I only fetch between 6 PM and 7 AM?''',
      '''That's SVKM's own download window for attendance reports — the app simply respects it. Outside those hours, fetch is unavailable, so upload a PDF instead.''',
    ),
    FaqItem(
      '''Why can't I fetch again right away?''',
      '''A short cooldown (a few hours) keeps the app gentle on the portal and your account instead of re-downloading constantly.''',
    ),
  ]),
  FaqSection('Your SAP ID & password', [
    FaqItem(
      '''Can AttendEase or its developers see my SAP password?''',
      '''No. Your SAP ID and password are used only on your phone to sign in to the SVKM portal. If you choose "keep me signed in," they are saved only in your phone's encrypted system keystore — never sent to our servers or anyone else.''',
    ),
    FaqItem(
      '''Do I have to give my SAP password?''',
      '''No, it's optional. You can instead download the report from SAP yourself and upload it, or enter subjects manually. The SAP login just automates the download.''',
    ),
    FaqItem(
      '''Is my password stored in plain text?''',
      '''No — it's kept in the device's encrypted keystore (Android Keystore), not in a readable file.''',
    ),
    FaqItem(
      '''What's the difference between pausing auto-refresh and disconnecting SAP Portal?''',
      '''Pausing stops automatic checks until you resume. Your login and nightly schedule stay saved, and you can still use Fetch Now. Disconnecting removes the saved login from this device. Your existing attendance stays in the app, and you can still upload PDFs manually.''',
    ),
    FaqItem(
      '''Will using this app get my SAP account banned?''',
      '''It's built to behave exactly like you logging in yourself: from your own phone and connection, only during SVKM's official 6 PM–7 AM window, and at most once every few hours — never rapid or bulk automated requests. So it doesn't do anything the portal would see as unusual. That said, we're an independent tool and can't speak for SVKM's policies, so we can't give an absolute guarantee. If you'd rather not store your login, use manual upload.''',
    ),
  ]),
  FaqSection('The attendance PDF', [
    FaqItem(
      '''Where is the PDF saved when I fetch from SAP?''',
      '''Nowhere. It's downloaded into the app's memory, read to pull out your subjects and attendance counts, and then discarded. The file itself is never written to your storage or uploaded. Only the extracted numbers are kept.''',
    ),
    FaqItem(
      '''Then what about the "Export / Share report" button?''',
      '''That's a separate feature — it creates a PDF of your own data only when you tap share, so you can save or send it. It has nothing to do with the SAP fetch.''',
    ),
  ]),
  FaqSection('Your data & privacy', [
    FaqItem(
      '''Where is my data stored and who can see it?''',
      '''Two places: locally on your device, and a private cloud backup tied to your account (Google Firebase) so you can restore it on a new phone. It's protected by security rules so other users can't read it, it's linked only to your login, and it's never sold or shared.''',
    ),
    FaqItem(
      '''What actually leaves my phone?''',
      '''Only two things: your SAP login goes to the SVKM portal (to download your report, like a normal login), and your extracted attendance data goes to your own private cloud backup. Your PDF and your SAP password never go to AttendEase's servers.''',
    ),
    FaqItem(
      '''Does my data get sent to my college or SVKM?''',
      '''No. The app only reads your report from SAP. It never sends your AttendEase data, notes, or calculations back to SVKM or anyone.''',
    ),
    FaqItem(
      '''Can I use the app on more than one device?''',
      '''Yes — sign in with the same account and your data restores from your cloud backup.''',
    ),
    FaqItem(
      '''Can I delete my data?''',
      '''Yes — you can remove your data from Account Settings. On the website, clearing site data or the Delete option in Profile wipes it instantly.''',
    ),
    FaqItem(
      '''Does the app track me or show ads?''',
      '''No ads, and AttendEase does not sell your personal data.''',
    ),
  ]),
  FaqSection('App vs website', [
    FaqItem(
      '''What is the difference between the app and the website?''',
      '''The app can auto-fetch from SAP and syncs through your account. The website is local-first: you upload a report and it's processed in your browser, with no account needed.''',
    ),
    FaqItem(
      '''Does the website upload my PDF to a server?''',
      '''No — it's parsed inside your browser. The only exception: if the format can't be read locally, you're asked for explicit permission to send it once for automated AI parsing; the result comes back to your browser and the file isn't kept or published.''',
    ),
  ]),
  FaqSection('Guest mode & account', [
    FaqItem(
      '''What is Guest mode?''',
      '''It lets you use the app without creating an account; your data stays on your device with a backup under a temporary anonymous account. Guest sessions are cleaned up after 30 days of inactivity — link a Google account to keep your data long-term.''',
    ),
    FaqItem(
      '''Does it work offline?''',
      '''Viewing and all attendance calculations work offline. Fetching a new report from SAP needs internet (and the 6 PM–7 AM window); backup and sync happen when you're online.''',
    ),
  ]),
  FaqSection('Accuracy & responsibility', [
    FaqItem(
      '''How accurate are the percentages and "safe to skip" numbers?''',
      '''They're calculated from the report you import, but they're planning aids only. Always confirm with your official college records before deciding to miss any lecture — we're not responsible for shortages or academic consequences.''',
    ),
    FaqItem(
      '''My app number doesn't match the SAP portal — why?''',
      '''The app reflects the last report you imported. Fetch or upload a fresh report to update it, and treat the official portal as the source of truth.''',
    ),
  ]),
  FaqSection('More', [
    FaqItem(
      '''Does the app need special permissions?''',
      '''No unusual permissions — just internet access. It doesn't read your files, contacts, location, or messages.''',
    ),
    FaqItem(
      '''What does the "Updated …" line on the dashboard mean?''',
      '''It shows when your attendance was last imported (by SAP fetch or PDF upload), so you know how fresh the numbers are.''',
    ),
  ]),
];
