import 'package:flutter_test/flutter_test.dart';
import 'package:shannon/views/chat_view.dart';

void main() {
  test('stacks markdown tables like Claude Code does on a narrow terminal', () {
    const md = '''Intro

| Content | Phone |
|---|:--|
| Messages | Read well |
| Tables | Messy |

After''';
    final out = stackTables(md);
    expect(out, contains('**Content:** Messages'));
    expect(out, contains('**Phone:** Read well'));
    expect(out, contains('**Content:** Tables'));
    expect(out, contains('---'));
    expect(out, isNot(contains('|')));
    expect(out, startsWith('Intro'));
    expect(out.trimRight(), endsWith('After'));
  });

  test('leaves tables inside code fences alone', () {
    const md = '```\n| a | b |\n|---|---|\n| 1 | 2 |\n```';
    expect(stackTables(md), md);
  });
}
