/// Shannon's own checks, run as `dart run shannon_lints` in `app/`.
///
/// - `file_length`: a file in `lib/` longer than `max_file_lines`.
/// - `function_length`: a function or method longer than
///   `max_function_lines` (`build` methods: `max_build_method_lines`).
/// - `legacy_material`: an import of the deprecated
///   `package:flutter/material.dart`, or an `ignore` of
///   `deprecated_member_use` outside the files in `allow_deprecated`.
///
/// Settings live under `shannon_lints:` in `analysis_options.yaml`.
library;

import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

class LintConfig {
  const LintConfig({
    this.maxFileLines = 800,
    this.maxFunctionLines = 120,
    this.maxBuildMethodLines = 150,
    this.allowDeprecated = const [],
  });

  /// Reads `shannon_lints:` from [analysisOptions]; missing keys keep the
  /// defaults.
  factory LintConfig.fromYaml(String analysisOptions) {
    final root = loadYaml(analysisOptions);
    final section = root is YamlMap ? root['shannon_lints'] : null;
    if (section is! YamlMap) return const LintConfig();
    int read(String key, int fallback) {
      final v = section[key];
      return v is int ? v : fallback;
    }

    final allow = section['allow_deprecated'];
    return LintConfig(
      maxFileLines: read('max_file_lines', 800),
      maxFunctionLines: read('max_function_lines', 120),
      maxBuildMethodLines: read('max_build_method_lines', 150),
      allowDeprecated: allow is YamlList
          ? allow.whereType<String>().toList()
          : const [],
    );
  }

  final int maxFileLines;
  final int maxFunctionLines;
  final int maxBuildMethodLines;

  /// Paths, relative to the app, that may silence `deprecated_member_use`.
  final List<String> allowDeprecated;
}

class Violation {
  const Violation(this.path, this.line, this.rule, this.message);

  final String path;
  final int line;
  final String rule;
  final String message;

  @override
  String toString() => '$path:$line • $rule • $message';
}

final _ignoreDeprecated = RegExp(
  r'//\s*ignore(_for_file)?:.*\bdeprecated_member_use\b',
);

/// Checks one file. [path] is relative to the app, with `/` separators;
/// size limits apply to `lib/` only.
List<Violation> checkSource(String path, String source, LintConfig config) {
  final out = <Violation>[];
  final unit = parseString(content: source, throwIfDiagnostics: false).unit;
  final lineInfo = unit.lineInfo;

  for (final d in unit.directives.whereType<ImportDirective>()) {
    if (d.uri.stringValue == 'package:flutter/material.dart') {
      out.add(
        Violation(
          path,
          lineInfo.getLocation(d.offset).lineNumber,
          'legacy_material',
          "Import 'package:material_ui/material_ui.dart' instead.",
        ),
      );
    }
  }
  if (!config.allowDeprecated.contains(path)) {
    final lines = source.split('\n');
    for (var i = 0; i < lines.length; i++) {
      if (_ignoreDeprecated.hasMatch(lines[i])) {
        out.add(
          Violation(
            path,
            i + 1,
            'legacy_material',
            'Use the replacement instead of silencing deprecated_member_use '
                '(allowed only in allow_deprecated files).',
          ),
        );
      }
    }
  }

  if (path.startsWith('lib/')) {
    final lineCount = lineInfo.lineCount;
    if (lineCount > config.maxFileLines) {
      out.add(
        Violation(
          path,
          1,
          'file_length',
          '$lineCount lines; the limit is ${config.maxFileLines}. '
              'Split it by feature.',
        ),
      );
    }
    unit.accept(
      _FunctionLength((node, name) {
        final start = lineInfo.getLocation(node.offset).lineNumber;
        final end = lineInfo.getLocation(node.end).lineNumber;
        final count = end - start + 1;
        final limit = name == 'build'
            ? config.maxBuildMethodLines
            : config.maxFunctionLines;
        if (count > limit) {
          out.add(
            Violation(
              path,
              start,
              'function_length',
              "'$name' has $count lines; the limit is $limit. "
                  'Extract widgets or helpers.',
            ),
          );
        }
      }),
    );
  }
  return out;
}

class _FunctionLength extends RecursiveAstVisitor<void> {
  _FunctionLength(this.check);

  final void Function(AstNode node, String name) check;

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    check(node, node.name.lexeme);
    super.visitMethodDeclaration(node);
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    check(node, node.name.lexeme);
    super.visitFunctionDeclaration(node);
  }
}

/// Checks every Dart file in [appRoot]'s `lib/` and `test/`.
List<Violation> checkApp(String appRoot) {
  final options = File(p.join(appRoot, 'analysis_options.yaml'));
  final config = options.existsSync()
      ? LintConfig.fromYaml(options.readAsStringSync())
      : const LintConfig();
  final out = <Violation>[];
  for (final dir in ['lib', 'test']) {
    final d = Directory(p.join(appRoot, dir));
    if (!d.existsSync()) continue;
    final files =
        d
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    for (final f in files) {
      final rel = p.relative(f.path, from: appRoot).replaceAll(r'\', '/');
      out.addAll(checkSource(rel, f.readAsStringSync(), config));
    }
  }
  return out;
}
