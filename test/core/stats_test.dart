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
import 'package:vaultkeeper/src/core/data/database.dart';
import 'package:vaultkeeper/src/core/git/backup_repo.dart';
import 'package:vaultkeeper/src/core/stats/stats_collector.dart';
import 'package:vaultkeeper/src/core/stats/stats_repository.dart';

void main() {
  late Directory sandbox;
  late String vaultPath;
  late BackupRepository repo;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('vaultkeeper_stats_');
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

  group('метрики коммита', () {
    test('считает файлы, вес и слова', () async {
      writeNote('daily/понедельник.md', 'Первая заметка из трёх слов');
      writeNote('daily/вторник.md', '# Заголовок\n\nЕщё две');
      final sha = (await repo.commitAll('backup: тест'))!;

      final stats = await StatsCollector(repo).collect(sha);

      expect(stats.fileCount, 2);
      expect(stats.markdownFileCount, 2);
      expect(stats.wordCount, 8);
      expect(stats.totalBytes, greaterThan(0));
    });

    test('разбивает по расширениям', () async {
      writeNote('note.md', 'текст');
      writeNote('другая.md', 'текст');
      File(p.join(vaultPath, 'attachments', 'a.png'))
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(Uint8List(2048));
      final sha = (await repo.commitAll('backup: тест'))!;

      final stats = await StatsCollector(repo).collect(sha);
      final byName = <String, GroupMetric>{
        for (final group in stats.byExtension) group.name: group,
      };

      expect(byName['md']!.fileCount, 2);
      expect(byName['png']!.fileCount, 1);
      expect(byName['png']!.totalBytes, 2048);
    });

    test('разбивает по каталогам первого уровня, корень отдельно', () async {
      writeNote('в-корне.md', 'одно слово');
      writeNote('Проекты/один.md', 'два слова тут');
      writeNote('Проекты/вложенная/два.md', 'ещё три слова здесь');
      writeNote('Дневник/день.md', 'запись');
      final sha = (await repo.commitAll('backup: тест'))!;

      final stats = await StatsCollector(repo).collect(sha);
      final byName = <String, GroupMetric>{
        for (final group in stats.byDirectory) group.name: group,
      };

      expect(byName.keys, containsAll(<String>['', 'Проекты', 'Дневник']));
      // Вложенные каталоги схлопываются в папку первого уровня.
      expect(byName['Проекты']!.fileCount, 2);
      expect(byName['Проекты']!.wordCount, 7);
      expect(byName['']!.fileCount, 1);
    });

    test('символическая ссылка не считается текстом', () async {
      writeNote('цель.md', 'одно два три');
      Link(p.join(vaultPath, 'ссылка.md')).createSync('цель.md');
      final sha = (await repo.commitAll('backup: тест'))!;

      final stats = await StatsCollector(repo).collect(sha);

      expect(stats.fileCount, 2);
      // Слова только из настоящего файла, содержимое ссылки — это путь.
      expect(stats.wordCount, 3);
    });

    test('метрики берутся из истории, а не из рабочего каталога', () async {
      writeNote('note.md', 'одно два три четыре');
      final first = (await repo.commitAll('backup: первый'))!;

      writeNote('note.md', 'одно');
      writeNote('вторая.md', 'ещё файл');
      await repo.commitAll('backup: второй');

      final past = await StatsCollector(repo).collect(first);

      expect(past.fileCount, 1);
      expect(past.wordCount, 4);
    });

    test('пустой коммит без файлов не ломает подсчёт', () async {
      writeNote('note.md', 'текст');
      final first = (await repo.commitAll('backup: первый'))!;
      File(p.join(vaultPath, 'note.md')).deleteSync();
      final second = (await repo.commitAll('backup: второй'))!;

      final stats = await StatsCollector(repo).collect(second);

      expect(stats.fileCount, 0);
      expect(stats.wordCount, 0);
      expect(stats.byDirectory, isEmpty);
      expect(first, isNot(second));
    });
  });

  group('чтение блобов пачкой', () {
    test('возвращает содержимое и не путает порядок', () async {
      writeNote('a.md', 'первый файл');
      writeNote('b.md', 'второй файл с кириллицей ёжик');
      final sha = (await repo.commitAll('backup: тест'))!;

      final entries = await repo.listTree(sha);
      final blobs = await repo.readBlobs(
        entries.map((e) => e.objectSha).toList(growable: false),
      );

      final byPath = <String, String>{
        for (final entry in entries) entry.path: blobs[entry.objectSha]!,
      };
      expect(byPath['a.md'], 'первый файл');
      expect(byPath['b.md'], 'второй файл с кириллицей ёжик');
    });

    test('размер блоба считается в байтах, а не в символах', () async {
      // Кириллица в UTF-8 — два байта на букву: если резать поток по символам,
      // содержимое соседних объектов разъезжается.
      writeNote('кириллица.md', 'ёжик ёжик ёжик');
      writeNote('после.md', 'следом');
      final sha = (await repo.commitAll('backup: тест'))!;

      final entries = await repo.listTree(sha);
      final blobs = await repo.readBlobs(
        entries.map((e) => e.objectSha).toList(growable: false),
      );

      expect(blobs.values, containsAll(<String>['ёжик ёжик ёжик', 'следом']));
    });
  });

  group('инкрементальный кэш', () {
    late VaultKeeperDatabase db;
    late StatsRepository stats;

    setUp(() {
      db = VaultKeeperDatabase.memory();
      stats = StatsRepository(
        database: db,
        repository: repo,
        vaultId: 'vault-1',
      );
    });
    tearDown(() => db.close());

    test('индексирует всю историю и сохраняет метрики', () async {
      writeNote('note.md', 'одно два');
      await repo.commitAll('backup: первый');
      writeNote('note.md', 'одно два три');
      await repo.commitAll('backup: второй');

      final indexed = await stats.synchronize();

      expect(indexed, 2);
      final range = await db.metricsInRange(vaultId: 'vault-1');
      expect(range, hasLength(2));
      expect(range.last.wordCount, 3);
    });

    test('повторный запуск считает только новые коммиты', () async {
      writeNote('note.md', 'одно два');
      await repo.commitAll('backup: первый');
      expect(await stats.synchronize(), 1);

      writeNote('note.md', 'одно два три');
      await repo.commitAll('backup: второй');

      expect(await stats.synchronize(), 1);
      expect(await stats.synchronize(), 0);
      expect(await db.metricsInRange(vaultId: 'vault-1'), hasLength(2));
    });

    test('сообщает о ходе индексации', () async {
      for (var day = 1; day <= 3; day++) {
        writeNote('note.md', 'слово ' * day);
        await repo.commitAll('backup: день $day');
      }

      final seen = <IndexingProgress>[];
      await stats.synchronize(onProgress: seen.add);

      expect(seen, hasLength(3));
      expect(seen.last.isComplete, isTrue);
      expect(seen.map((p) => p.done), <int>[1, 2, 3]);
    });

    test('прерывается по запросу и не теряет уже посчитанное', () async {
      for (var day = 1; day <= 4; day++) {
        writeNote('note$day.md', 'слово');
        await repo.commitAll('backup: день $day');
      }

      var processed = 0;
      final done = await stats.synchronize(
        cancelled: () {
          processed++;
          return processed >= 2;
        },
      );

      expect(done, 2);
      expect(await db.metricsInRange(vaultId: 'vault-1'), hasLength(2));
      // Остаток досчитается при следующем запуске.
      expect(await stats.synchronize(), 2);
    });

    test('пустая история не ломает синхронизацию', () async {
      expect(await stats.synchronize(), 0);
    });
  });
}
