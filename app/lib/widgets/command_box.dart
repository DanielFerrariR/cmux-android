// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';

/// A terminal command to run on the Mac, in a box with a copy button. Long
/// lines scroll sideways rather than wrap, so a command never looks broken.
class CommandBox extends StatelessWidget {
  const CommandBox(this.command, {super.key});

  final String command;

  @override
  Widget build(BuildContext context) {
    final t = CmuxTheme.of(context);
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: t.divider),
        borderRadius: BorderRadius.circular(8),
      ),
      padding: const EdgeInsets.fromLTRB(10, 6, 0, 6),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SelectableText(
                command,
                style: const TextStyle(
                  fontFamily: kMonoFont,
                  fontFamilyFallback: kMonoFallback,
                  fontSize: 10.5,
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Copy',
            icon: const Icon(Icons.copy, size: 18),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: command));
              ScaffoldMessenger.of(context)
                  .showSnackBar(const SnackBar(content: Text('Copied')));
            },
          ),
        ],
      ),
    );
  }
}
