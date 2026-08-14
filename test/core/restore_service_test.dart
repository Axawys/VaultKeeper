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
import 'package:vaultkeeper/src/core/backup/backup_service.dart';
import 'package:vaultkeeper/src/core/backup/restore_service.dart';
import 'package:vaultkeeper/src/core/paths.dart';

void main() {
  late Directory sandbox;
  late String vaultPath;
  late BackupService backup;
  late RestoreService restore;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('vaultkeeper_restore_');
    vaultPath = p.join(sandbox.path, 'Obsidian');
    await Directory(vaultPath).create(recursive: true);

    backup = BackupService(
      vaultPath: vaultPath,
      paths: AppPaths(
        configHome: p.join(sandbox.path, 'config'),
        dataHome: p.join(sandbox.path, 'data'),
      ),
    );
    restore = RestoreService(backupService: backup);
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

  bool exists(String relativePath) =>
      File(p.join(vaultPath, relativePath)).existsSync();

  String read(String relativePath) =>
      File(p.join(vaultPath, relativePath)).readAsStringSync();

  /// Хранилище с двумя днями истории: понедельник и вторник.
  Future<String> buildTwoDayHistory() async {
    writeNote('note.md', 'версия понедельника');
    writeNote('удалённая.md', 'существовала в понедельник');
    final monday = (await backup.runBackup(
      now: DateTime(2026, 8, 10, 9),
    )).commitSha!;

    File(p.join(vaultPath, 'удалённая.md')).deleteSync();
    writeNote('note.md', 'версия вторника');
    writeNote('новая.md', 'появилась во вторник');
    await backup.runBackup(now: DateTime(2026, 8, 11, 9));

    return monday;
  }

  group('превью', () {
    test('показывает, что будет удалено, восстановлено и изменено', () async {
      final monday = await buildTwoDayHistory();

      final preview = await restore.preview(monday);

      expect(preview.filesToDelete, 1, reason: 'новая.md появилась позже');
      expect(preview.filesToRestore, 1, reason: 'удалённая.md вернётся');
      expect(preview.filesToModify, 1, reason: 'note.md откатится');
      expect(preview.totalAffected, 3);
      expect(
        preview.changes.map((c) => c.path),
        containsAll(<String>['новая.md', 'удалённая.md', 'note.md']),
      );
    });

    test('замечает несохранённые изменения', () async {
      final monday = await buildTwoDayHistory();
      expect((await restore.preview(monday)).hasUncommittedChanges, isFalse);

      writeNote('черновик.md', 'ещё не в бэкапе');

      expect((await restore.preview(monday)).hasUncommittedChanges, isTrue);
    });

    test('откат на текущее состояние ничего не меняет', () async {
      writeNote('note.md', 'единственная версия');
      final sha = (await backup.runBackup()).commitSha!;

      final preview = await restore.preview(sha);

      expect(preview.isEmpty, isTrue);
      expect(preview.totalAffected, 0);
    });

    test('несуществующий коммит — понятная ошибка', () async {
      writeNote('note.md', 'текст');
      await backup.runBackup();

      expect(restore.preview('0' * 40), throwsA(isA<ArgumentError>()));
    });
  });

  group('откат', () {
    test('приводит рабочий каталог к выбранному дню', () async {
      final monday = await buildTwoDayHistory();

      final result = await restore.restore(monday);

      expect(read('note.md'), 'версия понедельника');
      expect(exists('удалённая.md'), isTrue);
      expect(exists('новая.md'), isFalse);
      expect(result.affectedFiles, 3);
    });

    test('история не переписывается: HEAD и коммиты на месте', () async {
      final monday = await buildTwoDayHistory();
      final before = await backup.repository.listCommits();
      final headBefore = await backup.repository.headSha();

      await restore.restore(monday);

      final after = await backup.repository.listCommits();
      expect(after.map((c) => c.sha), before.map((c) => c.sha));
      expect(await backup.repository.headSha(), headBefore);
    });

    test('несохранённые изменения спасаются коммитом до отката', () async {
      final monday = await buildTwoDayHistory();
      writeNote('важный черновик.md', 'написан только что, ещё не в бэкапе');

      final result = await restore.restore(
        monday,
        now: DateTime(2026, 8, 12, 15, 30),
      );

      expect(result.madeRescueCommit, isTrue);
      final commits = await backup.repository.listCommits();
      expect(commits.first.subject, 'rescue: 2026-08-12 15:30');
      expect(commits.first.isRescue, isTrue);

      // Черновика в рабочем каталоге больше нет — но он сохранён в истории.
      expect(exists('важный черновик.md'), isFalse);
      final saved = await backup.repository.diff(
        from: commits[1].sha,
        to: result.rescueCommitSha!,
      );
      expect(saved.map((c) => c.path), contains('важный черновик.md'));
    });

    test(
      'без несохранённых изменений спасательный коммит не создаётся',
      () async {
        final monday = await buildTwoDayHistory();
        final countBefore = (await backup.repository.listCommits()).length;

        final result = await restore.restore(monday);

        expect(result.madeRescueCommit, isFalse);
        expect((await backup.repository.listCommits()).length, countBefore);
      },
    );

    test(
      'после отката можно вернуться на состояние, с которого откатились',
      () async {
        final monday = await buildTwoDayHistory();
        final tuesday = (await backup.repository.listCommits()).first.sha;

        await restore.restore(monday);
        expect(exists('новая.md'), isFalse);

        await restore.restore(tuesday);

        expect(read('note.md'), 'версия вторника');
        expect(exists('новая.md'), isTrue);
        expect(exists('удалённая.md'), isFalse);
      },
    );

    test('следующий бэкап фиксирует откаченное состояние как новое', () async {
      final monday = await buildTwoDayHistory();
      await restore.restore(monday);

      final result = await backup.runBackup(now: DateTime(2026, 8, 12, 10));

      expect(result.status, BackupStatus.committed);
      final commits = await backup.repository.listCommits();
      expect(commits.first.subject, 'backup: 2026-08-12 10:00');
      // Содержимое нового коммита совпадает с состоянием понедельника.
      expect(
        await backup.repository.diff(from: monday, to: commits.first.sha),
        isEmpty,
      );
    });

    test('исключённые файлы откат не трогает', () async {
      writeNote('note.md', 'версия понедельника');
      final monday = (await backup.runBackup()).commitSha!;

      writeNote('note.md', 'версия вторника');
      await backup.runBackup();
      // Мусор Obsidian не отслеживается — значит, и откатывать его нечем.
      writeNote('.obsidian/workspace.json', '{"панели":"как я их оставил"}');

      await restore.restore(monday);

      expect(read('.obsidian/workspace.json'), '{"панели":"как я их оставил"}');
      expect(read('note.md'), 'версия понедельника');
    });

    test('переименование откатывается обратно', () async {
      writeNote(
        'заметка.md',
        'достаточно длинный текст для поиска переименований',
      );
      final before = (await backup.runBackup()).commitSha!;

      File(
        p.join(vaultPath, 'заметка.md'),
      ).renameSync(p.join(vaultPath, 'архив.md'));
      await backup.runBackup();

      await restore.restore(before);

      expect(exists('заметка.md'), isTrue);
      expect(exists('архив.md'), isFalse);
    });

    test('вложенные каталоги удаляются вместе с файлами', () async {
      writeNote('note.md', 'текст');
      final monday = (await backup.runBackup()).commitSha!;

      writeNote('Проекты/2026/план.md', 'появился позже');
      await backup.runBackup();

      await restore.restore(monday);

      expect(exists('Проекты/2026/план.md'), isFalse);
      // Пустые каталоги тоже должны исчезнуть: в проводнике Obsidian они
      // выглядели бы как оставшийся мусор.
      expect(Directory(p.join(vaultPath, 'Проекты')).existsSync(), isFalse);
    });
  });
}
