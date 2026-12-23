import 'package:flutter/material.dart';

import '../screens/web/web_platform.dart';
import 'account_page.dart';
import 'account_pages.dart' deferred as pages;

bool _loaded = false;
Future<void>? _loading;

/// Downloads the signed-in app. Most visitors only use the public website, so
/// it is not part of the first download.
Future<void> loadAccountPages() async {
  if (_loaded) return;
  try {
    await (_loading ??= pages.loadLibrary());
    _loaded = true;
  } catch (_) {
    _loading = null;
    rethrow;
  }
}

Widget accountPage(AccountPage page, [Object? arg]) =>
    _AccountPageLoader(page, arg);

class _AccountPageLoader extends StatefulWidget {
  const _AccountPageLoader(this.page, this.arg);

  final AccountPage page;
  final Object? arg;

  @override
  State<_AccountPageLoader> createState() => _AccountPageLoaderState();
}

class _AccountPageLoaderState extends State<_AccountPageLoader> {
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    if (!_loaded) _load();
  }

  Future<void> _load() async {
    try {
      await loadAccountPages();
    } catch (error) {
      debugPrint('Account screens could not load: $error');
      _failed = true;
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (_loaded) return pages.buildAccountPage(widget.page, widget.arg);
    return Scaffold(
      body: Center(
        child: _failed
            ? Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 12,
                children: [
                  const Text('This page couldn\'t load.'),
                  // A site update can retire the file this tab was after, so
                  // start from the current version.
                  FilledButton(
                    onPressed: reopenWebPage,
                    child: const Text('Reload'),
                  ),
                ],
              )
            : const CircularProgressIndicator(),
      ),
    );
  }
}
