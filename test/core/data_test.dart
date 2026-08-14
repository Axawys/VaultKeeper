// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:vaultkeeper/src/core/data/app_config.dart';
import 'package:vaultkeeper/src/core/data/database.dart';

void main() {
  late Directory sandbox;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('vaultkeeper_data_');
  });

  tearDown(() async {
    if (sandbox.existsSync()) {
      await sandbox.delete(recursive: true);
    }
  });

  group('конфигурация', () {
    test('без файла возвращаются настройки по умолчанию', () async {
      final store = ConfigStore(p.join(sandbox.path, 'config.json'));

      final config = await store.load();

      expect(config.isConfigured, isFalse);
      expect(config.themeMode, AppThemeMode.system);
      expect(config.exclusionPatterns, contains('.obsidian/workspace.json'));
    });

    test('сохранение и чтение сохраняют все поля', () async {
      final store = ConfigStore(p.join(sandbox.path, 'config.json'));
      final original = AppConfig(
        vaultPath: '/home/u/Заметки',
        themeMode: AppThemeMode.dark,
        exclusionPatterns: const <String>['*.tmp'],
        autoBackupEnabled: true,
        backupRootOverride: '/mnt/backup',
        lastBackupAt: DateTime(2026, 8, 14, 9, 30),
      );

      await store.save(original);
      final restored = await store.load();

      expect(restored.vaultPath, '/home/u/Заметки');
      expect(restored.themeMode, AppThemeMode.dark);
      expect(restored.exclusionPatterns, <String>['*.tmp']);
      expect(restored.autoBackupEnabled, isTrue);
      expect(restored.backupRootOverride, '/mnt/backup');
      expect(restored.lastBackupAt, DateTime(2026, 8, 14, 9, 30));
    });

    test('битый файл не мешает запуску и сохраняется рядом', () async {
      final path = p.join(sandbox.path, 'config.json');
      File(path).writeAsStringSync('{это не json');

      final config = await ConfigStore(path).load();

      expect(config.isConfigured, isFalse);
      expect(File('$path.broken').existsSync(), isTrue);
    });

    test('запись атомарна: временный файл не остаётся', () async {
      final path = p.join(sandbox.path, 'config.json');

      await ConfigStore(path).save(const AppConfig(vaultPath: '/tmp/v'));

      expect(File('$path.tmp').existsSync(), isFalse);
      expect(File(path).existsSync(), isTrue);
    });
  });

  group('кэш статистики', () {
    late VaultKeeperDatabase db;

    setUp(() => db = VaultKeeperDatabase.memory());
    tearDown(() => db.close());

    Future<void> saveDay(
      String sha,
      String day, {
      int bytes = 100,
      int words = 10,
    }) {
      return db.saveCommitMetrics(
        commit: BackupCommitsCompanion.insert(
          sha: sha,
          vaultId: 'vault-1',
          committedAt: DateTime.parse('${day}T10:00:00'),
          subject: 'backup: $day 10:00',
        ),
        daily: DailyMetricsCompanion.insert(
          commitSha: sha,
          vaultId: 'vault-1',
          day: day,
          totalBytes: bytes,
          fileCount: 3,
          wordCount: words,
          markdownFileCount: 2,
        ),
        extensions: <ExtensionMetricsCompanion>[
          ExtensionMetricsCompanion.insert(
            commitSha: sha,
            vaultId: 'vault-1',
            extension: 'md',
            fileCount: 2,
            totalBytes: bytes,
          ),
        ],
        directories: <DirectoryMetricsCompanion>[
          DirectoryMetricsCompanion.insert(
            commitSha: sha,
            vaultId: 'vault-1',
            directory: 'daily',
            fileCount: 2,
            totalBytes: bytes,
            wordCount: words,
          ),
        ],
      );
    }

    test('знает, какие коммиты уже посчитаны', () async {
      await saveDay('aaa', '2026-08-12');
      await saveDay('bbb', '2026-08-13');

      expect(await db.indexedCommitShas('vault-1'), <String>{'aaa', 'bbb'});
      expect(await db.indexedCommitShas('vault-2'), isEmpty);
    });

    test('выбирает метрики за период по возрастанию даты', () async {
      await saveDay('aaa', '2026-08-10', bytes: 100);
      await saveDay('bbb', '2026-08-12', bytes: 200);
      await saveDay('ccc', '2026-08-14', bytes: 300);

      final range = await db.metricsInRange(
        vaultId: 'vault-1',
        from: DateTime(2026, 8, 11),
        to: DateTime(2026, 8, 13),
      );

      expect(range.map((m) => m.day), <String>['2026-08-12']);
      expect(
        (await db.metricsInRange(vaultId: 'vault-1')).map((m) => m.totalBytes),
        <int>[100, 200, 300],
      );
    });

    test('последнее состояние — самый свежий день', () async {
      await saveDay('aaa', '2026-08-10', bytes: 100);
      await saveDay('bbb', '2026-08-14', bytes: 999);

      expect((await db.latestMetric('vault-1'))!.totalBytes, 999);
    });

    test('повторный расчёт коммита не дублирует разбивки', () async {
      await saveDay('aaa', '2026-08-10');
      await saveDay('aaa', '2026-08-10');

      expect(await db.extensionsForCommit('aaa'), hasLength(1));
      expect(await db.directoriesForCommit('aaa'), hasLength(1));
    });

    test('забывание хранилища удаляет и связанные разбивки', () async {
      await saveDay('aaa', '2026-08-10');

      await db.forgetVault('vault-1');

      expect(await db.indexedCommitShas('vault-1'), isEmpty);
      expect(await db.metricsInRange(vaultId: 'vault-1'), isEmpty);
      expect(await db.extensionsForCommit('aaa'), isEmpty);
    });
  });

  group('открытие файла базы', () {
    test('повреждённый файл пересоздаётся, а не роняет приложение', () async {
      final path = p.join(sandbox.path, 'cache', 'vaultkeeper.db');
      File(path)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('это не база данных');

      final db = VaultKeeperDatabase.open(path);
      addTearDown(db.close);

      // Обращение к базе не должно бросить: файл будет пересоздан.
      expect(await db.indexedCommitShas('vault-1'), isEmpty);
    });
  });
}
