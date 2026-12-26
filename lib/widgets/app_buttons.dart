import 'package:flutter/material.dart';

import '../theme/app_dimens.dart';
import '../theme/app_theme.dart';
import '../theme/glass_button.dart';
import 'glass_group.dart';

/// Full-width primary action button with an inline loading state.
///
/// Kills the repeated `SizedBox(width: double.infinity, child: ElevatedButton(...))`
/// + inline spinner pattern that appeared in report, auth, setup and bug-report.
class PrimaryButton extends StatelessWidget {
  const PrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.loading = false,
    this.expanded = true,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool loading;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final child = loading
        ? SizedBox(
            height: 20,
            width: 20,
            child: CircularProgressIndicator(
              color: GlassButtons.spinner(context),
              strokeWidth: 2,
            ),
          )
        : (icon != null
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 18),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              )
            : Text(label, maxLines: 1, overflow: TextOverflow.ellipsis));

    final button = ElevatedButton(
      onPressed: loading ? null : onPressed,
      child: child,
    );

    return expanded ? SizedBox(width: double.infinity, child: button) : button;
  }
}

/// The Back + Next button pair used across the setup wizard screens.
/// Replaces four near-identical inline `Row(OutlinedButton, ElevatedButton)`.
class SetupNavButtons extends StatelessWidget {
  const SetupNavButtons({
    super.key,
    this.onBack,
    required this.onNext,
    this.nextLabel = 'Next',
    this.backLabel = 'Back',
    this.nextLoading = false,
  });

  final VoidCallback? onBack;
  final VoidCallback? onNext;
  final String nextLabel;
  final String backLabel;
  final bool nextLoading;

  @override
  Widget build(BuildContext context) {
    return GlassGroup(child: Row(
      children: [
        if (onBack != null) ...[
          Expanded(
            child: OutlinedButton(
              onPressed: onBack,
              child: Text(backLabel, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
          const SizedBox(width: 12),
        ],
        Expanded(
          flex: onBack != null ? 1 : 2,
          child: PrimaryButton(
            label: nextLabel,
            loading: nextLoading,
            onPressed: onNext,
          ),
        ),
      ],
    ));
  }
}

/// The buttons under a dialog, for `AlertDialog.actions`.
///
/// They are all glass, a [TextButton] too, so that they run together when one
/// is pressed. Ones that do not fit side by side stack, the main one on top.
List<Widget> dialogActions(List<Widget> buttons) => [
  _DialogActions(buttons: buttons),
];

class _DialogActions extends StatelessWidget {
  const _DialogActions({required this.buttons});

  final List<Widget> buttons;

  @override
  Widget build(BuildContext context) {
    final Widget bar = GlassGroup(
      child: OverflowBar(
        alignment: MainAxisAlignment.end,
        spacing: AppDimens.space8,
        overflowAlignment: OverflowBarAlignment.end,
        overflowDirection: VerticalDirection.up,
        overflowSpacing: AppDimens.space10,
        children: buttons,
      ),
    );
    if (!GlassButtons.enabled) return bar;
    final ThemeData theme = Theme.of(context);
    ButtonStyle fitted(ButtonStyle? style) =>
        (style ?? const ButtonStyle()).copyWith(
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      ),
      textStyle: const WidgetStatePropertyAll(
        TextStyle(
          fontFamily: AppTheme.fontFamily,
          fontSize: 15,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
    final ButtonStyle plain = fitted(theme.outlinedButtonTheme.style);
    return Theme(
      data: theme.copyWith(
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: fitted(theme.elevatedButtonTheme.style),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: fitted(theme.filledButtonTheme.style),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(style: plain),
        textButtonTheme: TextButtonThemeData(style: plain),
      ),
      child: bar,
    );
  }
}
