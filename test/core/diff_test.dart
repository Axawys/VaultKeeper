// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:vaultkeeper/src/core/git/backup_repo.dart';
import 'package:vaultkeeper/src/core/git/diff_parser.dart';

void main() {
  late Directory sandbox;
  late String vaultPath;
  late BackupRepository repo;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('vaultkeeper_diff_');
    vaultPath = p.join(sandbox.path, 'Obsidian');
    await Directory(vaultPath).create(recursive: true);

    repo = BackupRepository(
      gitDir: p.join(sandbox.path, 'store', 'git'),
      vaultPath: vaultPath,
      excludesFilePath: p.join(sandbox.path, 'store', 'excludes'),
    );
    await repo.initialize();
  });

  tearDown(() async {
    if (sandbox.existsSync()) {
      await sandbox.delete(recursive: true);
    }
  });

  void writeNote(String relativePath, String content) {
    File(p.join(vaultPath, relativePath))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(content);
  }

  List<DiffLine> allLines(FileDiff diff) =>
      diff.hunks.expand((hunk) => hunk.lines).toList();

  group('разбор формата', () {
    test('пустой вывод — пустое сравнение', () {
      expect(parseUnifiedDiff('', path: 'note.md').isEmpty, isTrue);
    });

    test('номера строк считаются от заголовка куска', () {
      const raw = '''
diff --git a/note.md b/note.md
index 111..222 100644
--- a/note.md
+++ b/note.md
@@ -10,4 +10,5 @@
 контекст
-старая строка
+новая строка
+добавленная строка
 хвост
''';

      final diff = parseUnifiedDiff(raw, path: 'note.md');
      final lines = allLines(diff);

      expect(lines, hasLength(5));
      expect(lines[0].oldNumber, 10);
      expect(lines[0].newNumber, 10);
      expect(lines[1].kind, DiffLineKind.removed);
      expect(lines[1].oldNumber, 11);
      expect(lines[1].newNumber, isNull);
      expect(lines[2].kind, DiffLineKind.added);
      expect(lines[2].newNumber, 11);
      expect(lines[2].oldNumber, isNull);
      expect(lines[4].kind, DiffLineKind.context);
      // Контекст после правки: в старой версии 12-я, в новой 13-я строка.
      expect(lines[4].oldNumber, 12);
      expect(lines[4].newNumber, 13);
    });

    test('строка «\\ No newline» не попадает в содержимое', () {
      const raw = '''
@@ -1,1 +1,1 @@
-старое
\\ No newline at end of file
+новое
''';

      expect(allLines(parseUnifiedDiff(raw, path: 'note.md')), hasLength(2));
    });

    test('удаление с последующим добавлением — это изменение строки', () {
      const raw = '''
@@ -1,3 +1,3 @@
 контекст
-было так
+стало так
 хвост
''';

      final lines = allLines(parseUnifiedDiff(raw, path: 'note.md'));

      expect(lines[1].kind, DiffLineKind.removed);
      expect(lines[1].modified, isTrue);
      expect(lines[2].kind, DiffLineKind.added);
      expect(lines[2].modified, isTrue);
      // Контекст изменением не считается.
      expect(lines[0].modified, isFalse);
    });

    test('чистое добавление изменением не считается', () {
      const raw = '''
@@ -1,1 +1,3 @@
 контекст
+новая строка
+ещё одна
''';

      final diff = parseUnifiedDiff(raw, path: 'note.md');

      expect(diff.modifiedLines, 0);
      expect(diff.addedLines, 2);
      expect(allLines(diff).every((line) => !line.modified), isTrue);
    });

    test('лишние удаления остаются удалениями', () {
      const raw = '''
@@ -1,4 +1,2 @@
-первая
-вторая
-третья
+единственная
''';

      final diff = parseUnifiedDiff(raw, path: 'note.md');
      final lines = allLines(diff);

      // В пару сложилась одна строка, две оставшиеся — чистое удаление.
      expect(diff.modifiedLines, 1);
      expect(lines[0].modified, isTrue);
      expect(lines[1].modified, isFalse);
      expect(lines[2].modified, isFalse);
      expect(lines[3].modified, isTrue);
    });

    test('новый файл целиком добавлен, без изменённых строк', () {
      const raw = '''
@@ -0,0 +1,2 @@
+первая строка
+вторая строка
''';

      final diff = parseUnifiedDiff(raw, path: 'новая.md');

      expect(diff.addedLines, 2);
      expect(diff.modifiedLines, 0);
      expect(diff.removedLines, 0);
      // Нумерация только по новой версии.
      expect(allLines(diff).first.oldNumber, isNull);
      expect(allLines(diff).first.newNumber, 1);
    });

    test('бинарный файл помечается', () {
      const raw = 'Binary files a/картинка.png and b/картинка.png differ';

      final diff = parseUnifiedDiff(raw, path: 'картинка.png');

      expect(diff.isBinary, isTrue);
      expect(diff.hunks, isEmpty);
    });
  });

  group('на настоящем репозитории', () {
    test('показывает добавленные и удалённые строки', () async {
      writeNote('note.md', 'первая\nвторая\nтретья\n');
      final first = (await repo.commitAll('backup: первый'))!;

      writeNote('note.md', 'первая\nизменённая\nтретья\nчетвёртая\n');
      final second = (await repo.commitAll('backup: второй'))!;

      final diff = await repo.fileDiff(
        from: first,
        to: second,
        path: 'note.md',
      );

      expect(diff.addedLines, 2);
      expect(diff.removedLines, 1);
      final texts = allLines(diff).map((line) => line.text).toList();
      expect(texts, contains('изменённая'));
      expect(texts, contains('вторая'));
    });

    test('новый файл целиком состоит из добавленных строк', () async {
      writeNote('note.md', 'одна\n');
      final first = (await repo.commitAll('backup: первый'))!;

      writeNote('новая.md', 'строка один\nстрока два\n');
      final second = (await repo.commitAll('backup: второй'))!;

      final diff = await repo.fileDiff(
        from: first,
        to: second,
        path: 'новая.md',
      );

      expect(diff.addedLines, 2);
      expect(diff.removedLines, 0);
    });

    test('содержимое первого коммита читается без родителя', () async {
      writeNote('note.md', 'строка один\nстрока два\n');
      final first = (await repo.commitAll('backup: первый'))!;

      final diff = await repo.fileDiff(from: null, to: first, path: 'note.md');

      expect(diff.addedLines, 2);
    });

    test('удалённый файл показан удалёнными строками', () async {
      writeNote('note.md', 'одна\nдве\n');
      final first = (await repo.commitAll('backup: первый'))!;

      File(p.join(vaultPath, 'note.md')).deleteSync();
      final second = (await repo.commitAll('backup: второй'))!;

      final diff = await repo.fileDiff(
        from: first,
        to: second,
        path: 'note.md',
      );

      expect(diff.removedLines, 2);
      expect(diff.addedLines, 0);
    });

    test('кириллица не портится', () async {
      writeNote('заметка.md', 'Привет, мир\nВторая строка\n');
      final first = (await repo.commitAll('backup: первый'))!;

      writeNote('заметка.md', 'Привет, мир\nИзменённая строка ёжик\n');
      final second = (await repo.commitAll('backup: второй'))!;

      final diff = await repo.fileDiff(
        from: first,
        to: second,
        path: 'заметка.md',
      );

      expect(
        allLines(diff).map((line) => line.text),
        contains('Изменённая строка ёжик'),
      );
    });

    test('бинарное вложение не разбирается построчно', () async {
      // Нулевые байты обязательны: именно по ним git отличает бинарный файл
      // от текстового, и без них он честно попытался бы сравнить построчно.
      Uint8List blob(int fill) => Uint8List.fromList(<int>[
        0x89,
        0x50,
        0x4E,
        0x47,
        0x00,
        0x00,
        ...List<int>.filled(512, fill),
      ]);

      final attachment = File(p.join(vaultPath, 'картинка.png'))
        ..writeAsBytesSync(blob(7));
      final first = (await repo.commitAll('backup: первый'))!;

      attachment.writeAsBytesSync(blob(9));
      final second = (await repo.commitAll('backup: второй'))!;

      final diff = await repo.fileDiff(
        from: first,
        to: second,
        path: 'картинка.png',
      );

      expect(diff.isBinary, isTrue);
    });
  });
}
