import 'package:flutter/material.dart';
import '../../widgets/glass_group.dart';

/// Shown when a signed-in account has nothing on this device and its cloud
/// backup could not be checked. Sending the student to setup instead would tell
/// someone with a full backup that they are starting over.
class RestoreFailedScreen extends StatefulWidget {
  static const routePath = '/restore-failed';

  /// Checks for the backup again. Completes with false when it still can't be
  /// reached; otherwise it has navigated away.
  final Future<bool> Function() onRetry;
  final VoidCallback onSetUp;

  const RestoreFailedScreen({
    super.key,
    required this.onRetry,
    required this.onSetUp,
  });

  @override
  State<RestoreFailedScreen> createState() => _RestoreFailedScreenState();
}

class _RestoreFailedScreenState extends State<RestoreFailedScreen> {
  bool _checking = false;

  Future<void> _retry() async {
    if (_checking) return;
    setState(() => _checking = true);
    final reached = await widget.onRetry();
    if (!mounted) return;
    setState(() => _checking = false);
    if (!reached) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Still can\'t reach your backup. Check your internet.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.cloud_off_rounded,
                    size: 48,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Couldn\'t check your backup',
                    style: theme.textTheme.titleLarge,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'If you\'ve used AttendEase before, your attendance is '
                    'still saved online. Connect to the internet and try again.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  GlassGroup(
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 8,
                      runSpacing: 10,
                      children: [
                        OutlinedButton(
                          onPressed: _checking ? null : widget.onSetUp,
                          child: const Text('Set up as new'),
                        ),
                        ElevatedButton(
                          onPressed: _checking ? null : _retry,
                          child: Text(_checking ? 'Checking…' : 'Try again'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
