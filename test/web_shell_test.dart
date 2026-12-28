import 'dart:async';
import 'dart:io';

import 'package:attend_ease/screens/profile/faq_data.dart';
import 'package:attend_ease/screens/web/web_app_shell.dart';
import 'package:attend_ease/screens/web/web_faq_page.dart';
import 'package:attend_ease/screens/web/web_home_demo.dart';
import 'package:attend_ease/screens/web/web_home_page.dart';
import 'package:attend_ease/screens/web/web_rendering.dart';
import 'package:attend_ease/screens/web/web_terms_page.dart';
import 'package:attend_ease/screens/web/web_ui.dart';
import 'package:attend_ease/screens/web/web_upload_panel.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final (family, file) in [
      (kSans, 'Inter'),
      (kDisplay, 'PlusJakartaSans'),
    ]) {
      final loader = FontLoader(family);
      for (final weight in ['Regular', 'SemiBold', 'Bold']) {
        final bytes = await File(
          'assets/fonts/$file-$weight.ttf',
        ).readAsBytes();
        loader.addFont(Future.value(ByteData.sublistView(bytes)));
      }
      await loader.load();
    }
  });

  void viewport(WidgetTester tester, double width) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 800);
    addTearDown(tester.view.reset);
  }

  Widget enlarged(BuildContext context, Widget? child) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(2), disableAnimations: true),
    child: child!,
  );

  testWidgets('compact header keeps the entire wordmark', (tester) async {
    viewport(tester, 320);
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(child: SizedBox(width: 140, child: WebWordmark())),
      ),
    );
    await tester.pumpAndSettle();
    final label = find.text('AttendEase', findRichText: true);
    expect(
      tester.renderObject<RenderParagraph>(label).didExceedMaxLines,
      isFalse,
    );
    expect(tester.getTopRight(label).dx, lessThanOrEqualTo(230.01));
  });

  testWidgets('upload targets survive the home layout breakpoint', (
    tester,
  ) async {
    viewport(tester, 1440);
    await tester.pumpWidget(const MaterialApp(home: WebHomePage()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Set targets'));
    await tester.pumpAndSettle();
    final overall = find.byType(TextField).first;
    await tester.enterText(overall, '82');
    tester.view.physicalSize = const Size(320, 800);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(overall).controller!.text, '82');
    expect(tester.takeException(), isNull);
  });

  testWidgets('320px enlarged home keeps projections and targets readable', (
    tester,
  ) async {
    viewport(tester, 320);
    await tester.pumpWidget(
      MaterialApp(builder: enlarged, home: const WebHomePage()),
    );
    await tester.pumpAndSettle();
    final settings = find.text('Set targets');
    await Scrollable.ensureVisible(tester.element(settings), alignment: .5);
    await tester.pumpAndSettle();
    await tester.tap(settings);
    await tester.pumpAndSettle();
    final fields = find.byType(WebPercentField);
    expect(
      tester.getTopLeft(fields.last).dy,
      greaterThan(tester.getBottomLeft(fields.first).dy),
    );
    final scroll = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    for (var i = 0; i < 40 && scroll.extentAfter > 0; i++) {
      scroll.jumpTo((scroll.pixels + 500).clamp(0, scroll.maxScrollExtent));
      await tester.pumpAndSettle();
    }
    expect(find.text('Privacy'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('large text sample stacks the result and updates it on a tap', (
    tester,
  ) async {
    viewport(tester, 320);
    await tester.pumpWidget(
      MaterialApp(
        builder: enlarged,
        home: const Scaffold(
          body: SingleChildScrollView(child: WebSamplePlanner()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final value = find.textContaining(RegExp(r'^[0-9.]+%$'));
    expect(
      tester.getTopLeft(value).dy,
      greaterThan(tester.getBottomLeft(find.text('Projected attendance')).dy),
    );
    final before = tester.widget<Text>(value).data;
    await tester.tap(find.text('Computer Networks'));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(value).data, isNot(before));
    expect(tester.takeException(), isNull);
  });

  testWidgets('FAQ search reports a match and clears at large text', (
    tester,
  ) async {
    viewport(tester, 320);
    await tester.pumpWidget(
      MaterialApp(builder: enlarged, home: const WebFaqPage()),
    );
    final question = faqSections.first.items.first;
    await tester.enterText(find.byType(TextField), question.question);
    await tester.pumpAndSettle();
    expect(find.text('1 match'), findsOneWidget);
    expect(find.text(question.answer), findsOneWidget);
    await Scrollable.ensureVisible(
      tester.element(find.byTooltip('Clear')),
      alignment: .5,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Clear'));
    await tester.pumpAndSettle();
    expect(find.text(question.answer), findsNothing);
    await tester.pumpWidget(
      MaterialApp(builder: enlarged, home: const WebTermsPage()),
    );
    await tester.pumpAndSettle();
    expect(find.byType(WebTermsPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('report dialog fits a 320px screen with enlarged text', (
    tester,
  ) async {
    viewport(tester, 320);
    await tester.pumpWidget(
      MaterialApp(
        builder: enlarged,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showWebUploadDialog(context),
              child: const Text('Replace'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Replace'));
    await tester.pumpAndSettle();
    expect(find.text('Choose PDF'), findsOneWidget);
    expect(find.byType(WebPercentField), findsNWidgets(2));
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(WebUploadPanel), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final size in const [Size(320, 480), Size(568, 320), Size(800, 600)]) {
    testWidgets('confirmation actions remain reachable at 200% on $size', (
      tester,
    ) async {
      viewport(tester, size.width);
      tester.view.physicalSize = size;
      bool? result;
      await tester.pumpWidget(
        MaterialApp(
          builder: enlarged,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await confirmWeb(
                    context,
                    title: 'Send this report for analysis?',
                    message:
                        'Only continue if you want this report sent for analysis. The results are saved in this browser.',
                    confirmLabel: 'Send for analysis',
                  );
                },
                child: const Text('Confirm'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      final send = find.text('Send for analysis');
      await Scrollable.ensureVisible(tester.element(send), alignment: .5);
      await tester.pumpAndSettle();
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(result, isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'only one picker opens during a double tap and resize, then cancellation permits retry',
    (tester) async {
      viewport(tester, 320);
      tester.view.physicalSize = const Size(320, 480);
      final picker = _PendingPicker();
      FilePicker.platform = picker;
      await tester.pumpWidget(
        MaterialApp(builder: enlarged, home: const WebHomePage()),
      );
      await tester.pumpAndSettle();
      final pick = find.text('Import attendance PDF');
      await Scrollable.ensureVisible(tester.element(pick), alignment: .5);
      await tester.pumpAndSettle();
      await tester.tap(pick);
      await tester.tap(pick);
      tester.view.physicalSize = const Size(800, 600);
      await tester.pumpAndSettle();
      await Scrollable.ensureVisible(tester.element(pick), alignment: .5);
      await tester.pumpAndSettle();
      await tester.tap(pick);
      expect(picker.calls, 1);
      picker.pending.complete(null);
      await tester.pumpAndSettle();
      await tester.tap(pick);
      expect(picker.calls, 2);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'one upload dialog keeps editable targets through keyboard and orientation changes',
    (tester) async {
      viewport(tester, 320);
      tester.view.physicalSize = const Size(320, 480);
      await tester.pumpWidget(
        MaterialApp(
          builder: enlarged,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () {
                  showWebUploadDialog(context);
                  showWebUploadDialog(context);
                },
                child: const Text('Replace'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Replace'));
      await tester.pumpAndSettle();
      expect(find.byType(WebUploadPanel, skipOffstage: false), findsOneWidget);
      final fields = find.byType(TextField);
      await Scrollable.ensureVisible(
        tester.element(fields.first),
        alignment: .5,
      );
      await tester.pumpAndSettle();
      await tester.enterText(fields.first, '83');
      tester.view.physicalSize = const Size(568, 320);
      tester.view.viewInsets = const FakeViewPadding(bottom: 164);
      await tester.pumpAndSettle();
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pumpAndSettle();
      final inputs = find.byType(EditableText);
      expect(
        tester.widget<EditableText>(inputs.last).focusNode.hasFocus,
        isTrue,
      );
      expect(tester.getBottomLeft(inputs.last).dy, lessThanOrEqualTo(156));
      await tester.enterText(fields.last, '76');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      tester.view.viewInsets = const FakeViewPadding();
      tester.view.physicalSize = const Size(800, 600);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(fields.first).controller!.text, '83');
      expect(tester.widget<TextField>(fields.last).controller!.text, '76');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(WebUploadPanel), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('enlarged shell navigates from tablet to desktop to phone', (
    tester,
  ) async {
    viewport(tester, 768);
    final warm = WebSwipeTabs.warmUp;
    WebSwipeTabs.warmUp = true;
    addTearDown(() => WebSwipeTabs.warmUp = warm);
    final router = GoRouter(
      initialLocation: '/page0',
      routes: [
        StatefulShellRoute(
          builder: (_, _, shell) => WebAppShell(navigationShell: shell),
          navigatorContainerBuilder: (_, shell, children) =>
              WebSwipeTabs(navigationShell: shell, children: children),
          branches: [
            for (var i = 0; i < 4; i++)
              StatefulShellBranch(
                preload: true,
                routes: [
                  GoRoute(
                    path: '/page$i',
                    builder: (_, _) => WebTab(
                      index: i,
                      child: Center(child: Text('Page $i')),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        builder: (context, child) =>
            WebRendering(lightweight: true, child: enlarged(context, child)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Page 1', skipOffstage: false), findsNothing);
    for (final (width, label, index) in [
      (768, 'Calendar', 1),
      (1024, 'Timetable', 2),
      (1440, 'Profile', 3),
      (320, 'Dashboard', 0),
    ]) {
      tester.view.physicalSize = Size(width.toDouble(), 800);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey(label)));
      await tester.pumpAndSettle();
      expect(find.text('Page $index'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });
}

class _PendingPicker extends FilePicker {
  int calls = 0;
  final pending = Completer<FilePickerResult?>();
  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) {
    calls++;
    return pending.future;
  }
}
