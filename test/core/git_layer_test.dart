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
import 'package:vaultkeeper/src/core/git/git_environment.dart';
import 'package:vaultkeeper/src/core/git/git_exceptions.dart';
import 'package:vaultkeeper/src/core/paths.dart';
import 'package:vaultkeeper/src/core/vault/exclusions.dart';
import 'package:vaultkeeper/src/core/vault/vault_scanner.dart';

void main() {
  late Directory sandbox;
  late String vaultPath;
  late BackupRepository repo;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('vaultkeeper_test_');
    vaultPath = p.join(sandbox.path, 'Obsidian');
    await Directory(vaultPath).create(recursive: true);

    repo = BackupRepository(
      gitDir: p.join(sandbox.path, 'store', 'git'),
      vaultPath: vaultPath,
      excludesFilePath: p.join(sandbox.path, 'store', 'excludes'),
    );
  });

  tearDown(() async {
    if (sandbox.existsSync()) {
      await sandbox.delete(recursive: true);
    }
  });

  void writeNote(String relativePath, String content) {
    final file = File(p.join(vaultPath, relativePath))
      ..parent.createSync(recursive: true);
    file.writeAsStringSync(content);
  }

  group('окружение', () {
    test('git установлен и достаточно свежий', () async {
      final installation = await checkGitInstallation();
      expect(installation.version.first, greaterThanOrEqualTo(2));
    });
  });

  group('инициализация', () {
    test('не создаёт ничего внутри хранилища', () async {
      writeNote('note.md', 'привет');
      await repo.initialize();

      expect(Directory(p.join(vaultPath, '.git')).existsSync(), isFalse);
      expect(File(p.join(vaultPath, '.gitignore')).existsSync(), isFalse);
      expect(
        Directory(vaultPath).listSync().map((e) => p.basename(e.path)),
        <String>['note.md'],
      );
    });

    test('идемпотентна и переживает повторный вызов', () async {
      await repo.initialize();
      final sha = await repo.commitAll('backup: первый');
      await repo.initialize();

      expect(await repo.headSha(), sha);
    });

    test('падает с понятной ошибкой, если хранилища нет', () async {
      final missing = BackupRepository(
        gitDir: p.join(sandbox.path, 'x', 'git'),
        vaultPath: p.join(sandbox.path, 'нет-такой-папки'),
        excludesFilePath: p.join(sandbox.path, 'x', 'excludes'),
      );
      expect(missing.initialize(), throwsA(isA<VaultNotFoundException>()));
    });

    test('коммитит без глобальной git-личности пользователя', () async {
      // GIT_CONFIG_GLOBAL=/dev/null в runner'е означает, что user.name
      // пользователя недоступен: личность должна браться из конфига репозитория.
      writeNote('note.md', 'текст');
      await repo.initialize();

      expect(await repo.commitAll('backup: без личности'), isNotNull);
    });
  });

  group('коммиты', () {
    setUp(() async => repo.initialize());

    test('первый коммит фиксирует всё содержимое', () async {
      writeNote('note.md', 'привет');
      writeNote('daily/2026-08-14.md', 'заметка дня');

      final sha = await repo.commitAll('backup: 2026-08-14 10:00');

      expect(sha, isNotNull);
      final changes = await repo.diff(from: null, to: sha!);
      expect(
        changes.map((c) => c.path),
        containsAll(<String>['note.md', 'daily/2026-08-14.md']),
      );
    });

    test('без изменений коммит не создаётся', () async {
      writeNote('note.md', 'привет');
      await repo.commitAll('backup: первый');

      expect(await repo.commitAll('backup: второй'), isNull);
      expect((await repo.listCommits()).length, 1);
    });

    test('фиксирует удаление файла', () async {
      writeNote('note.md', 'привет');
      writeNote('второй.md', 'текст');
      final first = await repo.commitAll('backup: первый');

      File(p.join(vaultPath, 'второй.md')).deleteSync();
      final second = await repo.commitAll('backup: второй');

      final changes = await repo.diff(from: first, to: second!);
      expect(changes, hasLength(1));
      expect(changes.single.kind, FileChangeKind.deleted);
      expect(changes.single.path, 'второй.md');
    });

    test('распознаёт переименование, а не удаление плюс добавление', () async {
      writeNote(
        'заметка.md',
        'достаточно длинный текст, чтобы сработал поиск переименований',
      );
      final first = await repo.commitAll('backup: первый');

      File(
        p.join(vaultPath, 'заметка.md'),
      ).renameSync(p.join(vaultPath, 'архив.md'));
      final second = await repo.commitAll('backup: второй');

      final changes = await repo.diff(from: first, to: second!);
      expect(changes.single.kind, FileChangeKind.renamed);
      expect(changes.single.previousPath, 'заметка.md');
      expect(changes.single.path, 'архив.md');
    });

    test('справляется с бинарными вложениями', () async {
      final bytes = Uint8List.fromList(
        List<int>.generate(256 * 1024, (i) => i % 256),
      );
      final attachment = File(p.join(vaultPath, 'attachments', 'картинка.png'))
        ..parent.createSync(recursive: true);
      attachment.writeAsBytesSync(bytes);

      final sha = await repo.commitAll('backup: с вложением');

      expect(sha, isNotNull);
      expect(
        (await repo.diff(from: null, to: sha!)).single.path,
        'attachments/картинка.png',
      );
    });

    test('сохраняет символические ссылки как ссылки', () async {
      writeNote('цель.md', 'содержимое');
      Link(p.join(vaultPath, 'ссылка.md')).createSync('цель.md');

      final sha = await repo.commitAll('backup: со ссылкой');
      final changes = await repo.diff(from: null, to: sha!);

      expect(
        changes.map((c) => c.path),
        containsAll(<String>['цель.md', 'ссылка.md']),
      );
      expect(Link(p.join(vaultPath, 'ссылка.md')).existsSync(), isTrue);
    });
  });

  group('исключения', () {
    test('мусор Obsidian не попадает в бэкап', () async {
      writeNote('note.md', 'привет');
      writeNote('.obsidian/workspace.json', '{"panes":[]}');
      writeNote('.obsidian/app.json', '{"theme":"obsidian"}');
      await repo.initialize();

      final sha = await repo.commitAll('backup: первый');
      final paths = (await repo.diff(from: null, to: sha!)).map((c) => c.path);

      expect(paths, contains('.obsidian/app.json'));
      expect(paths, isNot(contains('.obsidian/workspace.json')));
    });

    test('изменение исключённого файла не порождает коммит', () async {
      writeNote('note.md', 'привет');
      writeNote('.obsidian/workspace.json', '{"panes":[]}');
      await repo.initialize();
      await repo.commitAll('backup: первый');

      writeNote('.obsidian/workspace.json', '{"panes":[1,2,3]}');

      expect(await repo.hasUncommittedChanges(), isFalse);
      expect(await repo.commitAll('backup: второй'), isNull);
    });
  });

  group('чужие git-репозитории', () {
    test('собственный .git пользователя не мешает и не бэкапится', () async {
      writeNote('note.md', 'привет');
      // Пользователь держит хранилище под своим git — например, для синка.
      await Process.run('git', <String>['init'], workingDirectory: vaultPath);
      expect(Directory(p.join(vaultPath, '.git')).existsSync(), isTrue);

      final scan = await scanVault(vaultPath);
      expect(scan.hasOwnGitAtRoot, isTrue);

      await repo.initialize(
        exclusions: const ExclusionSet().copyWith(hasOwnGitAtRoot: true),
      );
      final sha = await repo.commitAll('backup: первый');
      final paths = (await repo.diff(from: null, to: sha!)).map((c) => c.path);

      expect(paths, <String>['note.md']);
      expect(paths.any((path) => path.startsWith('.git/')), isFalse);
      // Репозиторий пользователя остался нетронутым.
      expect(Directory(p.join(vaultPath, '.git')).existsSync(), isTrue);
    });

    test(
      'вложенный репозиторий обнаруживается и исключается целиком',
      () async {
        writeNote('note.md', 'привет');
        final nested = p.join(vaultPath, 'проекты', 'code');
        await Directory(nested).create(recursive: true);
        File(p.join(nested, 'main.dart')).writeAsStringSync('void main() {}');
        await Process.run('git', <String>['init'], workingDirectory: nested);

        final scan = await scanVault(vaultPath);
        expect(scan.nestedRepositories, <String>['проекты/code']);

        await repo.initialize(
          exclusions: const ExclusionSet().copyWith(
            nestedRepositories: scan.nestedRepositories,
          ),
        );
        final sha = await repo.commitAll('backup: первый');
        final paths = (await repo.diff(
          from: null,
          to: sha!,
        )).map((c) => c.path).toList();

        expect(paths, <String>['note.md']);
        // Главное: каталог не записан как gitlink-подмодуль.
        expect(paths.any((path) => path.startsWith('проекты/')), isFalse);
      },
    );
  });

  group('откат', () {
    test('возвращает состояние дня, удаляя появившееся позже', () async {
      await repo.initialize();
      writeNote('note.md', 'версия 1');
      writeNote('удалённая.md', 'существовала в понедельник');
      final monday = await repo.commitAll('backup: понедельник');

      File(p.join(vaultPath, 'удалённая.md')).deleteSync();
      writeNote('note.md', 'версия 2');
      writeNote('новая.md', 'появилась во вторник');
      final tuesday = await repo.commitAll('backup: вторник');

      await repo.restoreWorkingTree(monday!);

      expect(File(p.join(vaultPath, 'note.md')).readAsStringSync(), 'версия 1');
      expect(File(p.join(vaultPath, 'удалённая.md')).existsSync(), isTrue);
      expect(File(p.join(vaultPath, 'новая.md')).existsSync(), isFalse);
      // История не переписана: оба коммита на месте, HEAD не сдвинут.
      expect(await repo.headSha(), tuesday);
      expect((await repo.listCommits()).length, 2);
    });

    test(
      'после отката следующий бэкап фиксирует откаченное состояние',
      () async {
        await repo.initialize();
        writeNote('note.md', 'версия 1');
        final first = await repo.commitAll('backup: первый');
        writeNote('note.md', 'версия 2');
        await repo.commitAll('backup: второй');

        await repo.restoreWorkingTree(first!);
        final third = await repo.commitAll('backup: после отката');

        expect(third, isNotNull);
        expect((await repo.listCommits()).length, 3);
        expect(
          File(p.join(vaultPath, 'note.md')).readAsStringSync(),
          'версия 1',
        );
      },
    );
  });

  group('идентификатор хранилища', () {
    test('стабилен для одного пути и различает разные', () {
      expect(
        vaultIdForPath('/home/u/Documents/Obsidian'),
        vaultIdForPath('/home/u/Documents/Obsidian/'),
      );
      expect(
        vaultIdForPath('/home/u/Documents/Obsidian'),
        isNot(vaultIdForPath('/home/u/Backup/Obsidian')),
      );
      // Кириллица в slug не выживает, поэтому имя вырождается в запасное.
      expect(vaultIdForPath('/home/u/Заметки'), startsWith('vault-'));
      expect(vaultIdForPath('/home/u/My Vault'), startsWith('my-vault-'));
    });
  });
}
