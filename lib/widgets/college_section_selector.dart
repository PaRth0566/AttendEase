import 'package:flutter/material.dart';

import 'glass_switch_bar.dart';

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
        GlassSwitchBar(
          items: const [
            (label: 'Degree College', name: null, icon: null),
            (label: 'Junior College', name: null, icon: null),
          ],
          selectedIndex: isJunior ? 1 : 0,
          onChanged: (index) => onChanged(index == 1),
        ),
      ],
    );
  }
}
