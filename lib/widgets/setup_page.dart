import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/app_breakpoints.dart';
import '../theme/app_dimens.dart';
import '../services/haptics.dart';
import '../theme/app_theme.dart';
import '../theme/glass_button.dart';
import 'app_buttons.dart';
import 'glass_app_bar.dart';

/// The layout shared by the pages that set up a semester, in the wizard and
/// when opened again from Profile: a title, one line on what to do, the content
/// and the Back / Next buttons, all on the same left and right edges.
class SetupPage extends StatefulWidget {
  const SetupPage({
    super.key,
    required this.title,
    this.subtitle,
    required this.child,
    this.scrolls = true,
    required this.onBack,
    required this.onNext,
    required this.nextLabel,
    this.nextLoading = false,
  });

  final String title;
  final String? subtitle;
  final Widget child;

  /// False for content that manages its own scrolling and fills the height.
  final bool scrolls;
  final VoidCallback onBack;

  /// Runs once at a time. Until it finishes the page can't be left, so a second
  /// tap can't save everything twice and Back can't close two pages.
  final FutureOr<void> Function()? onNext;
  final String nextLabel;
  final bool nextLoading;

  @override
  State<SetupPage> createState() => _SetupPageState();
}

class _SetupPageState extends State<SetupPage> {
  bool _working = false;

  Future<void> _next() async {
    if (_working) return;
    setState(() => _working = true);
    try {
      await widget.onNext!();
    } catch (error) {
      debugPrint('Setup page could not save: $error');
      if (mounted) {
        Haptics.error();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save. Please try again.')),
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_working,
    child: _page(context),
  );

  Widget _page(BuildContext context) {
    final SetupPage(
      :title,
      :subtitle,
      :child,
      :scrolls,
      :onBack,
      :onNext,
      :nextLabel,
      :nextLoading,
    ) = widget;
    final theme = Theme.of(context);
    final gutter = AppBreakpoints.isMobile(context) ? 16.0 : 40.0;
    final intro = subtitle == null
        ? null
        : Padding(
            padding: const EdgeInsets.only(bottom: AppDimens.space16),
            child: Text(subtitle, style: theme.textTheme.bodyMedium),
          );

    return Scaffold(
      appBar: GlassAppBar(
        automaticallyImplyLeading: false,
        titleSpacing: 0,
        title: _column(gutter, Text(title)),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: scrolls
                  // Scrolls edge to edge, so nothing is clipped at the gutter.
                  ? SingleChildScrollView(
                      child: _column(
                        gutter,
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [?intro, child],
                        ),
                      ),
                    )
                  : _column(
                      gutter,
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ?intro,
                          Expanded(child: child),
                        ],
                      ),
                    ),
            ),
            _column(
              gutter,
              Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: AppDimens.space16,
                ),
                child: SetupNavButtons(
                  onBack: _working ? () {} : onBack,
                  onNext: onNext == null ? null : _next,
                  nextLabel: nextLabel,
                  nextLoading: nextLoading,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _column(double gutter, Widget child) => Align(
    alignment: Alignment.topCenter,
    heightFactor: widget.scrolls ? 1 : null,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 600),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: gutter),
        child: SizedBox(width: double.infinity, child: child),
      ),
    ),
  );
}

/// The plus beside a field, the same height as the field.
class SetupAddButton extends StatelessWidget {
  const SetupAddButton({
    super.key,
    required this.tooltip,
    required this.onPressed,
  });

  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final Brightness brightness = Theme.of(context).brightness;
    return IconButton.filled(
      tooltip: tooltip,
      icon: const Icon(Icons.add_rounded),
      onPressed: onPressed,
      style: GlassButtons.enabled
          ? GlassButtons.style(
              brightness,
              ink: GlassButtons.main(brightness),
              fixedSize: const Size.square(52),
              disc: 52,
            )
          : IconButton.styleFrom(
              backgroundColor: AppTheme.primaryBlue,
              foregroundColor: Colors.white,
              fixedSize: const Size.square(52),
              shape: const RoundedRectangleBorder(borderRadius: AppDimens.brMd),
            ),
    );
  }
}
