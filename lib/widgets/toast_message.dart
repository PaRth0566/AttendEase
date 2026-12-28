import 'package:flutter/material.dart';

/// What a message is about, which its icon says.
enum ToastKind {
  success(Icons.check_circle_rounded),
  error(Icons.error_rounded),

  /// Marked absent: not a fault, but red like every absence in the app.
  absent(Icons.cancel_rounded),
  warning(Icons.warning_rounded),
  info(Icons.info_rounded);

  const ToastKind(this.icon);

  final IconData icon;
}

/// A message, split into what happened and what to know about it.
///
/// The app writes its messages as sentences, the first of which says what
/// happened: "Incorrect password. Please try again." The toast shows that one
/// in bold and the rest under it, so no screen has to write them apart.
@immutable
class ToastMessage {
  const ToastMessage(this.title, {this.detail, this.kind});

  factory ToastMessage.of(String text, {ToastKind? kind}) {
    final String message = text.trim();
    final ToastKind? meant = kind ?? kindOf(message);
    final Match? sentences = _sentences.firstMatch(message);
    if (sentences != null) {
      return ToastMessage(
        _bare(sentences[1]!),
        detail: sentences[2],
        kind: meant,
      );
    }
    final Match? aside =
        _aside.firstMatch(message) ?? _updated.firstMatch(message);
    if (aside != null) {
      final String rest = aside[2]!;
      return ToastMessage(
        aside[1]!,
        detail: rest[0].toUpperCase() + rest.substring(1),
        kind: meant,
      );
    }
    return ToastMessage(_bare(message), kind: meant);
  }

  final String title;
  final String? detail;

  /// Null for a message that needs no icon.
  final ToastKind? kind;

  /// "One. Two." and "One! Two."
  static final RegExp _sentences = RegExp(
    r'^(.+?[.!?])\s+([A-Z(].*)$',
    dotAll: true,
  );

  /// "Already up to date — no new lectures on the portal."
  static final RegExp _aside = RegExp(r'^(.+?) — (.+)$', dotAll: true);

  /// "Attendance updated from the SAP portal (Semester 6)."
  static final RegExp _updated = RegExp(
    r'^(Attendance updated) (from .+)$',
    dotAll: true,
  );

  /// A title takes no full stop.
  static String _bare(String text) => text.endsWith('.') && !text.endsWith('..')
      ? text.substring(0, text.length - 1)
      : text;

  static final RegExp _failed = RegExp(
    r'could not|couldn.t|can.t|failed|incorrect|went wrong|network error|'
    r'no internet|not configured|did not return|took too long|expired',
    caseSensitive: false,
  );
  static final RegExp _needsDoing = RegExp(
    r'^(please|pick|choose)\b|must be|cannot be|do not match|is too long|'
    r'no longer|^no |^security|but notifications are off',
    caseSensitive: false,
  );
  static final RegExp _fact = RegExp(
    r'already|is off\b|paused|now runs|moved to|disconnected',
    caseSensitive: false,
  );
  static final RegExp _worked = RegExp(
    r'success|saved|updated|deleted|submitted|linked|\bsent\b|is on\b|resumed|'
    r'replaced|^thanks|^marked|password set|restored|imported',
    caseSensitive: false,
  );

  /// What [message] is about, going by the app's own wording. Null if that does
  /// not say; a screen that knows better passes its own icon.
  static ToastKind? kindOf(String message) => switch (message) {
    _ when _failed.hasMatch(message) => ToastKind.error,
    _ when _needsDoing.hasMatch(message) => ToastKind.warning,
    _ when _fact.hasMatch(message) => ToastKind.info,
    _ when _worked.hasMatch(message) => ToastKind.success,
    _ => null,
  };

  /// What an icon that a screen put beside its message says.
  static ToastKind? kindOfIcon(IconData? icon) => switch (icon) {
    Icons.check_circle_outline_rounded => ToastKind.success,
    Icons.error_outline_rounded => ToastKind.error,
    Icons.cancel_outlined => ToastKind.absent,
    Icons.info_outline_rounded => ToastKind.info,
    _ => null,
  };
}
