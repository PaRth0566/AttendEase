import 'package:attend_ease/widgets/toast_message.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Real messages of the app, and how each should read as a toast.
  const cases = <(String, String, String?, ToastKind?)>[
    (
      'Incorrect password. Please try again.',
      'Incorrect password',
      'Please try again.',
      ToastKind.error,
    ),
    (
      'Password reset email sent! Check your inbox.',
      'Password reset email sent!',
      'Check your inbox.',
      ToastKind.success,
    ),
    (
      'Already up to date — no new lectures on the portal.',
      'Already up to date',
      'No new lectures on the portal.',
      ToastKind.info,
    ),
    (
      'Attendance updated from the SAP portal (Semester 6).',
      'Attendance updated',
      'From the SAP portal (Semester 6).',
      ToastKind.success,
    ),
    (
      'Record deleted. Operating Systems · Present',
      'Record deleted',
      'Operating Systems · Present',
      ToastKind.success,
    ),
    (
      'Your nightly fetch now runs at 10:15 PM. That way everyone doesn\'t '
          'load the SVKM portal at once. Change it in Profile.',
      'Your nightly fetch now runs at 10:15 PM',
      'That way everyone doesn\'t load the SVKM portal at once. Change it in '
          'Profile.',
      ToastKind.info,
    ),
    (
      'Could not launch SAP Portal.',
      'Could not launch SAP Portal',
      null,
      ToastKind.error,
    ),
    ('Timetable updated!', 'Timetable updated!', null, ToastKind.success),
    ('Nightly fetch is off.', 'Nightly fetch is off', null, ToastKind.info),
    (
      'Passwords do not match.',
      'Passwords do not match',
      null,
      ToastKind.warning,
    ),
    (
      'Please enter your email',
      'Please enter your email',
      null,
      ToastKind.warning,
    ),
    (
      'This account is already linked to Google.',
      'This account is already linked to Google',
      null,
      ToastKind.info,
    ),
    (
      'Nightly fetch is on for 10:15 PM.',
      'Nightly fetch is on for 10:15 PM',
      null,
      ToastKind.success,
    ),
    ('Loading...', 'Loading...', null, null),
  ];
  for (final (text, title, detail, kind) in cases) {
    test(text, () {
      final message = ToastMessage.of(text);
      expect(
        (message.title, message.detail, message.kind),
        (title, detail, kind),
      );
    });
  }

  test('a kind given by the screen wins over the words', () {
    expect(
      ToastMessage.of('Marked 3 lectures absent.', kind: ToastKind.absent).kind,
      ToastKind.absent,
    );
    expect(ToastMessage.kindOfIcon(Icons.cancel_outlined), ToastKind.absent);
  });
}
