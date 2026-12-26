import 'dart:io';

import 'package:attend_ease/services/auth_service.dart';
import 'package:attend_ease/services/haptics.dart';
import 'package:attend_ease/services/sounds.dart';
import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/theme/glass_button.dart';
import 'package:attend_ease/widgets/lens_switch.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const channel = MethodChannel('com.parthm.attendease/sounds');
  const haptics = MethodChannel('com.parthm.attendease/haptics');
  late List<String> played;
  late int loads;

  Future<SharedPreferences> start([
    Map<String, Object> saved = const {},
  ]) async {
    SharedPreferences.setMockInitialValues(saved);
    final prefs = await SharedPreferences.getInstance();
    Haptics.initialize(prefs);
    Sounds.initialize(prefs);
    return prefs;
  }

  setUp(() async {
    played = [];
    loads = 0;
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(haptics, (_) async => null);
    messenger.setMockMethodCallHandler(channel, (call) async {
      call.method == 'load' ? loads++ : played.add(call.arguments as String);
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
    testWidgets('only main buttons are heard in the $name theme', (
      tester,
    ) async {
      Future<List<String>> tap(Widget button) async {
        played.clear();
        await pump(tester, button, theme: theme);
        await tester.tap(find.byWidget(button));
        await tester.pumpAndSettle();
        return [...played];
      }

      for (final main in [
        ElevatedButton(onPressed: () {}, child: const Text('b')),
        FilledButton(onPressed: () {}, child: const Text('b')),
        FilledButton.tonal(onPressed: () {}, child: const Text('b')),
        // A style of its own must not lose the sound.
        FilledButton(
          style: GlassButtons.style(theme.brightness, ink: Colors.red),
          onPressed: () {},
          child: const Text('b'),
        ),
      ]) {
        expect(await tap(main), ['tap'], reason: '${main.runtimeType}');
      }
      for (final other in [
        OutlinedButton(onPressed: () {}, child: const Text('b')),
        TextButton(onPressed: () {}, child: const Text('b')),
        IconButton(onPressed: () {}, icon: const Icon(Icons.add)),
        ListTile(onTap: () {}, title: const Text('b')),
      ]) {
        expect(await tap(other), isEmpty, reason: '${other.runtimeType}');
      }
    });
  }

  testWidgets('how it turned out replaces the tap', (tester) async {
    await pump(
      tester,
      const FilledButton(onPressed: Haptics.error, child: Text('b')),
    );
    await tester.tap(find.text('b'));
    await tester.pumpAndSettle();
    expect(played, ['error']);
    Haptics.success();
    await tester.pump();
    expect(played, ['error', 'success']);
  });

  testWidgets('a switch sounds different going on and off', (tester) async {
    var on = false;
    await pump(
      tester,
      StatefulBuilder(
        builder: (context, setState) => LensSwitch(
          value: on,
          onChanged: (value) => setState(() => on = value),
        ),
      ),
    );
    await tester.tap(find.byType(LensSwitch));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(LensSwitch));
    await tester.pumpAndSettle();
    expect(played, ['toggleOn', 'toggleOff']);

    // Dragged across.
    await tester.drag(find.byType(LensSwitch), const Offset(60, 0));
    await tester.pumpAndSettle();
    expect(on, isTrue);
    expect(played, ['toggleOn', 'toggleOff', 'toggleOn']);
  });

  testWidgets('the switch silences everything, and is remembered', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await pump(
      tester,
      FilledButton(onPressed: () {}, child: const Text('b')),
    );
    await Sounds.setEnabled(false);
    expect(prefs.getBool(Sounds.preferenceKey), isFalse);
    await tester.tap(find.text('b'));
    Haptics.success();
    Sounds.step();
    Sounds.notify();
    await tester.pumpAndSettle();
    expect(played, isEmpty);

    loads = 0;
    Sounds.initialize(prefs);
    expect(Sounds.enabled, isFalse);
    expect(loads, 0);

    await Sounds.setEnabled(true);
    expect(played, ['toggleOn']);
    expect(prefs.getBool(Sounds.preferenceKey), isTrue);
  });

  testWidgets('sounds and vibration are switched separately', (tester) async {
    await Haptics.setEnabled(false);
    Haptics.success();
    await tester.pump();
    expect(played, ['success']);
  });

  test('logging out keeps the choice', () async {
    final prefs = await start({Sounds.preferenceKey: false, 'full_name': 'x'});
    await AuthService.clearAccountPreferences(prefs);
    expect(prefs.getKeys(), {Sounds.preferenceKey});
  });

  test('every sound Dart asks for has a file', () {
    final dart = File('lib/services/sounds.dart').readAsStringSync();
    final kotlin = File(
      'android/app/src/main/kotlin/com/parthm/attendease/UiSounds.kt',
    ).readAsStringSync();
    final files = {
      for (final m in RegExp(r'"(\w+)" to R\.raw\.(\w+)').allMatches(kotlin))
        m[1]!: m[2]!,
    };
    for (final name in ['tap', 'success', 'error', 'notify', 'step',
        'toggleOn', 'toggleOff']) {
      expect(dart, contains("'$name'"));
      expect(
        File('android/app/src/main/res/raw/${files[name]}.wav').existsSync(),
        isTrue,
        reason: name,
      );
    }
  });
}
