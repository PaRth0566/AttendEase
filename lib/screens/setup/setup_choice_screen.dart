import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:go_router/go_router.dart';
import 'dart:ui';
import '../../router/web_routes.dart';
import '../../services/auth_service.dart';
import '../../services/auto_refresh_service.dart';
import '../../services/haptics.dart';
import '../../theme/container_transform.dart';
import '../../widgets/app_tooltip.dart';
import '../web/web_account_navigation.dart';

class SetupChoiceScreen extends StatelessWidget {
  const SetupChoiceScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final choices = [
      if (!kIsWeb)
        _SetupChoice(
          title: 'Auto-Fetch from SAP',
          subtitle: const AutoRefreshService().isWithinFetchWindow()
              ? 'Connect your SVKM account to import attendance and keep it updated automatically.'
              : 'Connect your SAP account now. Your attendance downloads automatically when SAP opens at 6 PM IST.',
          icon: Icons.cloud_download_outlined,
          route: '/setup/fetch',
          preferred: true,
        ),
      const _SetupChoice(
        title: 'Smart PDF Extraction',
        subtitle:
            'Upload your SAP attendance PDF to automatically detect subjects and current attendance.',
        icon: Icons.auto_awesome_rounded,
        route: '/setup/upload',
      ),
      const _SetupChoice(
        title: 'Manual Configuration',
        subtitle:
            'Manually input your subjects, criteria, and timetable step-by-step.',
        icon: Icons.draw_rounded,
        route: '/setup/basic',
      ),
    ];
    final cardText = [
      for (final choice in choices) _buildCardText(theme, choice),
    ];

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        automaticallyImplyLeading: false,
        actions: [
          if (kIsWeb) const WebsiteButton(),
          AppTooltipIconButton(
            icon: const Icon(Icons.logout_rounded),
            tooltip: 'Log Out',
            onPressed: () async {
              final authService = AuthService();
              try {
                final signOut = authService.signOut();
                await (kIsWeb
                    ? signOut
                    : signOut.timeout(const Duration(seconds: 20)));
                if (context.mounted) {
                  context.go(kIsWeb ? WebRoutes.start : '/login');
                }
              } catch (e) {
                // Local cleanup may time out after Firebase already signed out.
                if (authService.currentUser == null) {
                  if (context.mounted) {
                    context.go(kIsWeb ? WebRoutes.start : '/login');
                  }
                  return;
                }
                if (context.mounted) {
                  Haptics.error();
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Could not log out. Please try again.'),
                    ),
                  );
                }
              }
            },
          ),
        ],
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540),
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(
                left: 24,
                right: 24,
                top: 48,
                bottom: 24,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primary.withValues(alpha: 0.1),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.settings_suggest_rounded,
                        size: 64,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 32),
                  Text(
                    "Let's configure your profile",
                    style: TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.bold,
                      letterSpacing: -0.5,
                      color: theme.textTheme.bodyLarge?.color,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    "Choose how you want to import your subjects and attendance data into AttendEase.",
                    style: TextStyle(
                      fontSize: 16,
                      height: 1.5,
                      color: theme.textTheme.bodyMedium?.color,
                    ),
                  ),
                  const SizedBox(height: 48),

                  for (var index = 0; index < choices.length; index++) ...[
                    if (index > 0) const SizedBox(height: 20),
                    _buildGlassCard(
                      context: context,
                      choice: choices[index],
                      content: kIsWeb
                          ? cardText[index]
                          // The tallest text block determines every mobile card's height.
                          : IndexedStack(
                              index: index,
                              children: cardText,
                            ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCardText(ThemeData theme, _SetupChoice choice) {
    final titleStyle = TextStyle(
      fontSize: 18,
      fontWeight: FontWeight.bold,
      color: theme.textTheme.bodyLarge?.color,
    );
    final accent = theme.colorScheme.primary;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
          TextSpan(
            text: choice.title,
            children: [
              if (choice.preferred) ...[
                const TextSpan(text: ' '),
                WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      child: Text(
                        'Preferred',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: accent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          style: titleStyle,
        ),
        const SizedBox(height: 6),
        Text(
          choice.subtitle,
          style: TextStyle(
            fontSize: 14,
            height: 1.4,
            color: theme.textTheme.bodyMedium?.color,
          ),
        ),
      ],
    );
  }

  Widget _buildGlassCard({
    required BuildContext context,
    required _SetupChoice choice,
    required Widget content,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final colors = theme.colorScheme;
    final backgroundColor = isDark
        ? Colors.white.withValues(alpha: 0.05)
        : Colors.black.withValues(alpha: 0.03);

    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.1)
        : Colors.black.withValues(alpha: 0.08);

    return ContainerTransformAnchor(
      borderRadius: 20,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () => context.go(choice.route),
              child: Ink(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: choice.preferred
                      ? colors.primary.withValues(alpha: 0.10)
                      : backgroundColor,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: borderColor, width: 1.5),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: colors.primary.withValues(alpha: 0.15),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(choice.icon, color: colors.primary, size: 28),
                    ),
                    const SizedBox(width: 16),
                    Expanded(child: content),
                    const SizedBox(width: 8),
                    Icon(
                      Icons.arrow_forward_ios_rounded,
                      size: 16,
                      color: theme.iconTheme.color?.withValues(alpha: 0.5),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SetupChoice {
  const _SetupChoice({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.route,
    this.preferred = false,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final String route;
  final bool preferred;
}
