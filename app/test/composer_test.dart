import 'package:flutter_test/flutter_test.dart';
import 'package:shannon/widgets/composer.dart';

void main() {
  group('attachment tokens', () {
    const tok = '[Image 1: shot.png]';
    final toks = [tok];

    test('backspace on a token removes all of it', () {
      const o = 'look $tok now';
      final n = o.replaceFirst(']', ''); // one char deleted inside
      final r = guardTokens(o, n, toks)!;
      expect(r.text, 'look  now');
      expect(r.caret, 5);
    });

    test('deleting the space after it leaves it whole', () {
      expect(guardTokens('$tok x', '${tok}x', toks), isNull);
    });

    test('typing inside a token goes after it', () {
      const o = 'a $tok b';
      final n = o.replaceFirst('shot', 'sxhot');
      final r = guardTokens(o, n, toks)!;
      expect(r.text, 'a ${tok}x b');
    });

    test('edits elsewhere pass through', () {
      expect(guardTokens('hi $tok', 'hey $tok', toks), isNull);
    });

    test('tokens become paths on send', () {
      final a = Attachment(number: 1, name: 'shot.png', image: true)
        ..path = '/Users/me/.local/share/shannon/uploads/x-shot.png';
      expect(a.token, tok);
      expect(
        withPaths('fix $tok please', [a]),
        'fix /Users/me/.local/share/shannon/uploads/x-shot.png please',
      );
    });

    test('a name with brackets still makes one token', () {
      expect(
        Attachment(number: 2, name: 'a[1].pdf', image: false).token,
        '[File 2: a1.pdf]',
      );
    });
  });

  group('picker triggers', () {
    test('/ only at the start of the message', () {
      expect(pickerTrigger('/sim', 4)?.kind, PickerKind.commands);
      expect(pickerTrigger('/sim', 4)?.query, 'sim');
      expect(pickerTrigger('/simplify now', 13), isNull);
      expect(pickerTrigger('use a/b', 7), isNull);
    });

    test('@ at the start of a word', () {
      final t = pickerTrigger('read @app/li', 12)!;
      expect(t.kind, PickerKind.files);
      expect(t.start, 5);
      expect(t.query, 'app/li');
      expect(pickerTrigger('me@mail.com', 11), isNull);
      expect(pickerTrigger('@a then', 7), isNull);
    });
  });

  group('ranking', () {
    final cmds = [
      const SlashCommand('code-review', 'Review the diff'),
      const SlashCommand('compact', 'Summarize'),
      const SlashCommand('composio:connect', 'Connect an app'),
      const SlashCommand('simplify', 'Clean up the changed code'),
    ];

    test('commands: prefix first, then word, then description', () {
      expect(rankCommands(cmds, 'co').map((c) => c.name).toList(), [
        'code-review',
        'compact',
        'composio:connect',
        'simplify', // "code" in its description
      ]);
      expect(rankCommands(cmds, 'review').first.name, 'code-review');
      expect(rankCommands(cmds, 'connect').first.name, 'composio:connect');
    });

    final files = [
      'app/',
      'app/lib/',
      'app/lib/main.dart',
      'bridge/',
      'bridge/composer.mjs',
      'README.md',
    ];

    test('files: no query shows the top level, folders first', () {
      expect(rankFiles(files, ''), ['app/', 'bridge/', 'README.md']);
    });

    test('files: path prefix, then name, then anywhere', () {
      expect(rankFiles(files, 'app/l').first, 'app/lib/');
      expect(rankFiles(files, 'main').first, 'app/lib/main.dart');
      expect(rankFiles(files, 'cmps'), ['bridge/composer.mjs']);
    });
  });
}
