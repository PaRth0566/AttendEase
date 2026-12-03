import 'package:flutter/material.dart';

/// The Degree College / Junior College choice, shared by the setup wizard and
/// the screens that sign in to the SVKM portal.
class CollegeSectionSelector extends StatelessWidget {
  const CollegeSectionSelector({
    super.key,
    required this.isJunior,
    required this.onChanged,
  });

  final bool isJunior;

  /// Called with the new choice, only when it actually changes.
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'College Section',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: theme.textTheme.bodyMedium?.color?.withValues(alpha: 0.8),
          ),
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: theme.dividerColor),
            color: isDark
                ? Colors.white.withValues(alpha: 0.04)
                : Colors.black.withValues(alpha: 0.02),
          ),
          child: Row(
            children: [
              Expanded(child: _pill(theme, 'Degree College', junior: false)),
              const SizedBox(width: 4),
              Expanded(child: _pill(theme, 'Junior College', junior: true)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _pill(ThemeData theme, String label, {required bool junior}) {
    final primary = theme.colorScheme.primary;
    final isDark = theme.brightness == Brightness.dark;
    final isSelected = isJunior == junior;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          if (!isSelected) onChanged(junior);
        },
        borderRadius: BorderRadius.circular(9),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeInOut,
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9),
            color: isSelected
                ? primary.withValues(alpha: isDark ? 0.25 : 0.15)
                : Colors.transparent,
            border: Border.all(
              color: isSelected ? primary : Colors.transparent,
              width: 1.5,
            ),
          ),
          // Shrinks instead of overflowing inside the narrower settings card.
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isSelected
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  size: 16,
                  color: isSelected
                      ? primary
                      : theme.textTheme.bodyMedium?.color?.withValues(alpha: 0.5),
                ),
                const SizedBox(width: 8),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                    color: isSelected
                        ? (isDark ? Colors.white : primary)
                        : theme.textTheme.bodyMedium?.color,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
