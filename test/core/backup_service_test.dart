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
import 'package:vaultkeeper/src/core/backup/process_lock.dart';
import 'package:vaultkeeper/src/core/git/git_exceptions.dart';
import 'package:vaultkeeper/src/core/paths.dart';

void main() {
  late Directory sandbox;
  late String vaultPath;
  late AppPaths paths;
  late BackupService service;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('vaultkeeper_service_');
    vaultPath = p.join(sandbox.path, 'Obsidian');
    await Directory(vaultPath).create(recursive: true);

    paths = AppPaths(
      configHome: p.join(sandbox.path, 'config'),
      dataHome: p.join(sandbox.path, 'data'),
    );
    service = BackupService(vaultPath: vaultPath, paths: paths);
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

  test('первый запуск создаёт репозиторий и коммит', () async {
    writeNote('note.md', 'привет');

    final result = await service.runBackup();

    expect(result.status, BackupStatus.committed);
    expect(result.commitSha, isNotNull);
    expect(Directory(paths.gitDir(service.vaultId)).existsSync(), isTrue);
    expect(File(paths.excludesFile(service.vaultId)).existsSync(), isTrue);
    // Внутри хранилища по-прежнему ничего своего.
    expect(
      Directory(vaultPath).listSync().map((e) => p.basename(e.path)),
      <String>['note.md'],
    );
  });

  test('повторный запуск без изменений не создаёт коммит', () async {
    writeNote('note.md', 'привет');
    await service.runBackup();

    final second = await service.runBackup();

    expect(second.status, BackupStatus.unchanged);
    expect((await service.repository.listCommits()).length, 1);
  });

  test('сообщение коммита имеет формат backup: YYYY-MM-DD HH:mm', () async {
    writeNote('note.md', 'привет');

    await service.runBackup(now: DateTime(2026, 8, 14, 9, 5));

    expect(
      (await service.repository.listCommits()).single.subject,
      'backup: 2026-08-14 09:05',
    );
  });

  test(
    'вложенный репозиторий, созданный после настройки, не ломает бэкап',
    () async {
      writeNote('note.md', 'привет');
      await service.runBackup();

      // Пользователь склонировал репозиторий прямо в хранилище.
      final nested = p.join(vaultPath, 'проекты', 'code');
      await Directory(nested).create(recursive: true);
      File(p.join(nested, 'main.dart')).writeAsStringSync('void main() {}');
      await Process.run('git', <String>['init'], workingDirectory: nested);
      writeNote('вторая.md', 'ещё заметка');

      final result = await service.runBackup();

      expect(result.status, BackupStatus.committed);
      expect(result.warnings.single, contains('проекты/code'));
      final head = await service.repository.headSha();
      final paths0 = (await service.repository.diff(
        from: null,
        to: head!,
      )).map((c) => c.path);
      expect(paths0, containsAll(<String>['note.md', 'вторая.md']));
      expect(paths0.any((path) => path.startsWith('проекты/')), isFalse);
    },
  );

  test('пропускает бэкап, если его уже выполняет другой процесс', () async {
    writeNote('note.md', 'привет');
    await service.runBackup();
    writeNote('note.md', 'изменено');

    final lockPath = p.join(paths.repoDir(service.vaultId), 'backup.lock');
    final held = await ProcessLock.tryAcquire(lockPath);
    addTearDown(() => held!.release());

    expect((await service.runBackup()).status, BackupStatus.alreadyRunning);
  });

  test('отсутствие хранилища — понятная ошибка', () async {
    await Directory(vaultPath).delete(recursive: true);

    expect(service.runBackup(), throwsA(isA<VaultNotFoundException>()));
  });

  group('блокировка', () {
    test(
      'вторая попытка захвата не проходит, после release — проходит',
      () async {
        final lockPath = p.join(sandbox.path, 'test.lock');

        final first = await ProcessLock.tryAcquire(lockPath);
        expect(first, isNotNull);
        expect(await ProcessLock.tryAcquire(lockPath), isNull);

        await first!.release();
        final second = await ProcessLock.tryAcquire(lockPath);
        expect(second, isNotNull);
        await second!.release();
      },
    );

    test('файл блокировки не растёт от захвата к захвату', () async {
      final lockPath = p.join(sandbox.path, 'growth.lock');

      for (var i = 0; i < 5; i++) {
        final lock = await ProcessLock.tryAcquire(lockPath);
        await lock!.release();
      }

      final content = File(lockPath).readAsStringSync();
      // Внутри только владелец и время — ни нулей от прошлых записей, ни их
      // самих: по этому файлу разбирают, кто держит бэкап.
      expect(content.split('\n').where((l) => l.isNotEmpty), hasLength(2));
      expect(content.codeUnits, isNot(contains(0)));
      expect(content.trimLeft(), content);
    });
  });
}
