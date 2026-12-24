// Glass is only worth having if it is smooth. A blur is redone on every frame
// that moves under it, so each one a page adds is paid for on every scroll.
// These hold the pages to a budget, on every tier of phone.
import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/theme/glass_surface.dart';
import 'package:attend_ease/widgets/app_overlays.dart';
import 'package:attend_ease/widgets/device_glass_scope.dart';
import 'package:attend_ease/widgets/glass_nav_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:liquid_glass_widgets/utils/glass_quality_adapter.dart';

/// A page as the tabs build it: glass cards that scroll under a glass title,
/// over the glass navbar.
class _Page extends StatelessWidget {
  const _Page({this.onBuildCard});

  final VoidCallback? onBuildCard;

  @override
  Widget build(BuildContext context) => Scaffold(
    extendBody: true,
    extendBodyBehindAppBar: true,
    appBar: AppBar(
      title: const Text('Page'),
      backgroundColor: Colors.transparent,
      flexibleSpace: const GlassTopBar(),
    ),
    body: SingleChildScrollView(
      padding: EdgeInsets.only(top: GlassTopBar.inset(context)),
      child: Column(
        children: [
          for (var i = 0; i < 20; i++)
            Builder(
              builder: (context) {
                onBuildCard?.call();
                return Card(child: ListTile(title: Text('Card $i')));
              },
            ),
        ],
      ),
    ),
    bottomNavigationBar: GlassNavBar(
      selectedIndex: 0,
      position: const AlwaysStoppedAnimation(0),
      onTabSelected: (_) {},
      iconBuilder: (_, {required filled}) => const Icon(Icons.circle),
    ),
  );
}

void main() {
  // The headless renderer has no shaders, which would pin every tier to the
  // simplest one.
  setUp(() => GlassQualityAdapter.skipStaticProbeForTesting = true);
  tearDown(() => GlassQualityAdapter.skipStaticProbeForTesting = false);

  Future<void> open(
    WidgetTester tester,
    GlassQuality quality,
    Widget home,
  ) async {
    await tester.pumpWidget(
      GlassAdaptiveScope(
        initialQuality: quality,
        allowStepUp: false,
        child: MaterialApp(theme: AppTheme.lightTheme, home: home),
      ),
    );
    await tester.pumpAndSettle();
  }

  int blurs(WidgetTester tester) =>
      tester.widgetList(find.byType(BackdropFilter)).length;

  for (final quality in [GlassQuality.standard, GlassQuality.minimal]) {
    testWidgets('${quality.name}: only the navbar blurs, scrolled or not', (
      tester,
    ) async {
      await open(tester, quality, const _Page());
      final atRest = blurs(tester);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(blurs(tester), atRest);
      expect(atRest, lessThanOrEqualTo(1));
    });

    testWidgets('${quality.name}: dialogs and sheets open without a blur', (
      tester,
    ) async {
      late BuildContext page;
      await open(
        tester,
        quality,
        Builder(
          builder: (context) {
            page = context;
            return const Scaffold();
          },
        ),
      );
      showAppDialog<void>(
        context: page,
        builder: (_) => const AlertDialog(title: Text('Dialog')),
      );
      await tester.pumpAndSettle();
      expect(blurs(tester), 0);
      Navigator.of(page).pop();
      await tester.pumpAndSettle();
      showAppModalSheet<void>(
        context: page,
        builder: (_) => const Text('Sheet'),
      );
      await tester.pumpAndSettle();
      expect(blurs(tester), 0);
    });
  }

  testWidgets('scrolling a page rebuilds none of its cards', (tester) async {
    var builds = 0;
    await open(
      tester,
      GlassQuality.standard,
      _Page(onBuildCard: () => builds++),
    );
    builds = 0;
    for (var i = 0; i < 10; i++) {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -40));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pumpAndSettle();
    expect(builds, 0);
  });

  testWidgets('the title bar draws nothing until a page scrolls under it', (
    tester,
  ) async {
    await open(tester, GlassQuality.standard, const _Page());
    final fade = find.descendant(
      of: find.byType(GlassTopBar),
      matching: find.byType(DecoratedBox),
    );
    expect(fade, findsNothing);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(fade, findsOneWidget);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 400));
    await tester.pumpAndSettle();
    expect(fade, findsNothing);
  });

  testWidgets('without a blur, nothing shows through the title', (
    tester,
  ) async {
    await open(tester, GlassQuality.standard, const _Page());
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -200));
    await tester.pumpAndSettle();
    final fade = find.descendant(
      of: find.byType(GlassTopBar),
      matching: find.byType(DecoratedBox),
    );
    final gradient =
        (tester.widget<DecoratedBox>(fade).decoration as BoxDecoration)
                .gradient!
            as LinearGradient;
    final bar = tester.getRect(fade);
    // Solid from the top to the second stop, which is below the words.
    expect(gradient.colors[0].a, 1);
    expect(gradient.colors[1].a, 1);
    expect(
      bar.top + bar.height * gradient.stops![1],
      greaterThan(tester.getRect(find.text('Page')).bottom),
    );
  });

  testWidgets('nothing keeps ticking once a page is still', (tester) async {
    await open(tester, GlassQuality.standard, const _Page());
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  test('a phone is measured against its own screen', () {
    expect(DeviceGlassScope.frameBudget(120), 8);
  });
}
