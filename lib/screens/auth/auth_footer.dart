import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

/// Let the account action move below its prompt on narrow browser windows.
class AuthFooter extends StatelessWidget {
  const AuthFooter({
    super.key,
    required this.prompt,
    required this.action,
    this.web = kIsWeb,
  });

  final String prompt;
  final Widget action;
  final bool web;

  @override
  Widget build(BuildContext context) {
    final children = [
      Text(
        prompt,
        textAlign: web ? TextAlign.center : null,
        style: TextStyle(color: Theme.of(context).textTheme.bodyMedium?.color),
      ),
      action,
    ];
    return web
        ? Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: children,
          )
        : Row(mainAxisAlignment: MainAxisAlignment.center, children: children);
  }
}
