import 'dart:math' as math;

import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/theme/glass_button.dart';
import 'package:attend_ease/theme/glass_surface.dart';
import 'package:attend_ease/widgets/glass_group.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

double _contrast(Color a, Color b) {
  final double x = a.computeLuminance(), y = b.computeLuminance();
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

void main() {
  for (final theme in [AppTheme.lightTheme, AppTheme.darkTheme]) {
    final Brightness brightness = theme.brightness;
    final bool dark = brightness == Brightness.dark;

    testWidgets('${brightness.name} buttons are glass with readable words', (
      tester,
    ) async {
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Builder(
            builder: (c) {
              context = c;
              return Column(
                children: [
                  ElevatedButton(onPressed: () {}, child: const Text('Main')),
                  FilledButton(onPressed: () {}, child: const Text('Filled')),
                  OutlinedButton(onPressed: () {}, child: const Text('Plain')),
                  ElevatedButton(
                    style: GlassButtons.destructive(c),
                    onPressed: () {},
                    child: const Text('Delete'),
                  ),
                ],
              );
            },
          ),
        ),
      );
      expect(context.mounted, isTrue);

      for (final (label, ink) in [
        ('Main', GlassButtons.main(brightness)),
        ('Filled', GlassButtons.main(brightness)),
        ('Plain', GlassButtons.plain(brightness)),
        ('Delete', GlassButtons.danger(brightness)),
      ]) {
        final Finder text = find.text(label);
        expect(DefaultTextStyle.of(tester.element(text)).style.color, ink);

        // The colour is in the words, never in the button.
        final glass = tester
            .widget<GlassPane>(
              find.descendant(
                of: find.ancestor(
                  of: text,
                  matching: find.byWidgetPredicate(
                    (widget) => widget is ButtonStyleButton,
                  ),
                ),
                matching: find.byType(GlassPane),
              ),
            )
            .look;
        expect(HSVColor.fromColor(glass.fill).saturation, lessThan(0.05));

        for (final Color under in [
          dark ? Glass.pageDark : Glass.pageLight,
          dark ? Glass.cardDark : Glass.cardLight,
          dark ? Glass.floatDark : Glass.floatLight,
        ]) {
          expect(
            _contrast(ink, Color.alphaBlend(glass.fill, under)),
            greaterThanOrEqualTo(4.5),
            reason: '$label on $under',
          );
        }
      }
    });

    test('the chosen one of several stays readable in ${brightness.name}', () {
      final Color fill = Color.alphaBlend(
        GlassButtons.choiceFill(brightness, selected: true),
        dark ? Glass.cardDark : Glass.cardLight,
      );
      expect(
        _contrast(GlassButtons.accent(brightness), fill),
        greaterThanOrEqualTo(4.5),
      );
      // Present, absent and not updated, pressed in or not.
      for (final Color ink in [
        GlassButtons.good(brightness),
        GlassButtons.danger(brightness),
        GlassButtons.caution(brightness),
      ]) {
        for (final bool chosen in [true, false]) {
          expect(
            _contrast(
              ink,
              Color.alphaBlend(
                GlassButtons.look(brightness, chosen: chosen).fill,
                dark ? Glass.cardDark : Glass.cardLight,
              ),
            ),
            greaterThanOrEqualTo(4.5),
          );
        }
      }
    });
  }
}
