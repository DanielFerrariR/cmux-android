import 'package:shannon_lints/shannon_lints.dart';
import 'package:test/test.dart';

void main() {
  const config = LintConfig(
    maxFileLines: 10,
    maxFunctionLines: 3,
    maxBuildMethodLines: 4,
    allowDeprecated: ['lib/bridge.dart'],
  );

  List<String> rules(String path, String source) => [
    for (final v in checkSource(path, source, config)) v.rule,
  ];

  test('flags the deprecated Material import anywhere', () {
    const src = "import 'package:flutter/material.dart';\n";
    expect(rules('lib/a.dart', src), ['legacy_material']);
    expect(rules('test/a_test.dart', src), ['legacy_material']);
    expect(
      rules('lib/a.dart', "import 'package:material_ui/material_ui.dart';\n"),
      isEmpty,
    );
  });

  test('allows silencing deprecations only in listed files', () {
    const src = '// ignore: deprecated_member_use\nvoid f() {}\n';
    expect(rules('lib/a.dart', src), ['legacy_material']);
    expect(rules('lib/bridge.dart', src), isEmpty);
    expect(rules('lib/a.dart', '// ignore_for_file: deprecated_member_use\n'), [
      'legacy_material',
    ]);
  });

  test('limits file length in lib/ only', () {
    final src = 'int x = 0;\n' * 12;
    expect(rules('lib/a.dart', src), ['file_length']);
    expect(rules('test/a_test.dart', src), isEmpty);
  });

  test('limits functions, with a separate limit for build', () {
    const long = 'void f() {\n  1;\n  2;\n}\n';
    const shortBuild = 'class A {\n  void build() {\n    1;\n    2;\n  }\n}\n';
    const longBuild =
        'class A {\n  void build() {\n    1;\n    2;\n    3;\n  }\n}\n';
    expect(rules('lib/a.dart', long), ['function_length']);
    expect(rules('lib/a.dart', shortBuild), isEmpty);
    expect(rules('lib/a.dart', longBuild), ['function_length']);
  });

  test('reads settings from analysis_options.yaml', () {
    final c = LintConfig.fromYaml('''
shannon_lints:
  max_file_lines: 500
  allow_deprecated:
    - lib/x.dart
''');
    expect(c.maxFileLines, 500);
    expect(c.maxFunctionLines, 120);
    expect(c.allowDeprecated, ['lib/x.dart']);
  });
}
