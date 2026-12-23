import 'package:attend_ease/services/auth_service.dart';
import 'package:attend_ease/services/haptics.dart';
import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/widgets/smooth_theme_switch.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const window = MethodChannel('com.parthm.attendease/haptics');
  late List<String?> played;
  late List<Object?> windowCalls;

  Future<void> start([Map<String, Object> saved = const {}]) async {
    SharedPreferences.setMockInitialValues(saved);
    Haptics.initialize(await SharedPreferences.getInstance());
  }

  setUp(() async {
    played = [];
    windowCalls = [];
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        played.add((call.arguments as String?)?.split('.').last ?? 'vibrate');
      }
      return null;
    });
    messenger.setMockMethodCallHandler(window, (call) async {
      if (call.method == 'play') {
        final args = call.arguments as Map;
        played.add('${args['kind']} ${args['strong'] ? 'strong' : 'light'}');
      } else {
        windowCalls.add(call.arguments);
      }
      return null;
    });
    await start();
  });

  Future<void> pump(WidgetTester tester, Widget child, {ThemeData? theme}) =>
      tester.pumpWidget(
        MaterialApp(
          theme: theme ?? AppTheme.lightTheme,
          home: Scaffold(body: Center(child: child)),
        ),
      );

  for (final (name, theme) in [
    ('light', AppTheme.lightTheme),
    ('dark', AppTheme.darkTheme),
  ]) {
    testWidgets('every kind of button taps once in the $name theme', (
      tester,
    ) async {
      final buttons = <Widget>[
        ElevatedButton(onPressed: () {}, child: const Text('b')),
        FilledButton(onPressed: () {}, child: const Text('b')),
        OutlinedButton(onPressed: () {}, child: const Text('b')),
        TextButton(onPressed: () {}, child: const Text('b')),
        IconButton(onPressed: () {}, icon: const Icon(Icons.add)),
        ListTile(onTap: () {}, title: const Text('b')),
        ChoiceChip(
          selected: false,
          onSelected: (_) {},
          label: const Text('b'),
        ),
      ];
      for (final button in buttons) {
        played.clear();
        await pump(tester, button, theme: theme);
        await tester.tap(find.byWidget(button));
        await tester.pumpAndSettle();
        expect(played, ['lightImpact'], reason: '${button.runtimeType}');
      }
    });
  }

  testWidgets('a disabled button and a scroll stay silent', (tester) async {
    await pump(
      tester,
      ListView(
        children: [
          const ElevatedButton(onPressed: null, child: Text('off')),
          for (var i = 0; i < 30; i++)
            ListTile(onTap: () {}, title: Text('row $i')),
        ],
      ),
    );
    await tester.tap(find.text('off'));
    await tester.drag(find.text('row 5'), const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(played, isEmpty);
  });

  testWidgets('a specific haptic replaces the tap instead of adding to it', (
    tester,
  ) async {
    await pump(
      tester,
      const TextButton(onPressed: Haptics.heavy, child: Text('Delete')),
    );
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(played, ['vibrate']);
  });

  testWidgets('a button that leaves the screen mid-splash is cleaned up', (
    tester,
  ) async {
    await pump(tester, TextButton(onPressed: () {}, child: const Text('b')));
    await tester.tap(find.text('b'));
    await tester.pump(const Duration(milliseconds: 20));
    await pump(tester, const SizedBox());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(played, ['lightImpact']);
  });

  testWidgets('the switch turns haptics off everywhere and back on', (
    tester,
  ) async {
    await pump(
      tester,
      StatefulBuilder(
        builder: (context, setState) => Column(
          children: [
            SmoothThemeSwitch(
              value: Haptics.enabled,
              crossfadeTheme: false,
              onChanged: (value) {
                Haptics.setEnabled(value);
                setState(() {});
              },
            ),
            TextButton(onPressed: () {}, child: const Text('b')),
          ],
        ),
      ),
    );
    final prefs = await SharedPreferences.getInstance();

    await tester.tap(find.byType(SmoothThemeSwitch));
    await tester.pumpAndSettle();
    expect(prefs.getBool(Haptics.preferenceKey), isFalse);
    expect(windowCalls, [false]);

    played.clear();
    await tester.tap(find.text('b'));
    Haptics.success();
    await tester.pumpAndSettle();
    expect(played, isEmpty);

    await tester.tap(find.byType(SmoothThemeSwitch));
    await tester.pumpAndSettle();
    expect(prefs.getBool(Haptics.preferenceKey), isTrue);
    expect(windowCalls, [false, true]);
    expect(played, ['selectionClick']);
  });

  testWidgets('off is restored at launch', (tester) async {
    await start({Haptics.preferenceKey: false});
    await tester.pump();
    expect(Haptics.enabled, isFalse);
    expect(windowCalls, [false]);
  });

  testWidgets('strength changes every vibration and is remembered', (
    tester,
  ) async {
    await pump(tester, TextButton(onPressed: () {}, child: const Text('b')));
    final prefs = await SharedPreferences.getInstance();
    for (final strength in [HapticStrength.strong, HapticStrength.light]) {
      played.clear();
      // Choosing one plays a sample of it.
      await Haptics.setStrength(strength);
      await tester.tap(find.text('b'));
      Haptics.error();
      await tester.pumpAndSettle();
      final name = strength.name;
      expect(played, ['impact $name', 'tap $name', 'error $name']);
      expect(prefs.getString(Haptics.strengthKey), name);
      Haptics.initialize(prefs);
      expect(Haptics.strength, strength);
    }

    // Normal is the phone's own feedback, and off is still off.
    played.clear();
    await Haptics.setStrength(HapticStrength.normal);
    await tester.pumpAndSettle();
    expect(played, ['mediumImpact']);
    await Haptics.setStrength(HapticStrength.strong);
    await Haptics.setEnabled(false);
    played.clear();
    await tester.tap(find.text('b'));
    Haptics.heavy();
    await tester.pumpAndSettle();
    expect(played, isEmpty);
  });

  testWidgets('a phone that cannot change strength still vibrates', (
    tester,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      window,
      (_) async => throw PlatformException(code: 'none'),
    );
    await Haptics.setStrength(HapticStrength.strong);
    await tester.pumpAndSettle();
    expect(played, ['mediumImpact']);
  });

  test('logging out keeps the choice', () async {
    await start({
      Haptics.preferenceKey: false,
      Haptics.strengthKey: 'strong',
      'full_name': 'x',
    });
    final prefs = await SharedPreferences.getInstance();
    await AuthService.clearAccountPreferences(prefs);
    expect(prefs.getKeys(), Haptics.preferenceKeys);
  });
}
