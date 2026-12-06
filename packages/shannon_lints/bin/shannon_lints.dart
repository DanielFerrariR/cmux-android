import 'dart:io';

import 'package:shannon_lints/shannon_lints.dart';

void main(List<String> args) {
  final root = args.isEmpty ? Directory.current.path : args.first;
  final violations = checkApp(root);
  for (final v in violations) {
    stdout.writeln(v);
  }
  if (violations.isNotEmpty) {
    stdout.writeln('\n${violations.length} shannon_lints issue(s).');
    exitCode = 1;
  }
}
