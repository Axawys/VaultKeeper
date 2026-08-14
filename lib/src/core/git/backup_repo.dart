// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../vault/exclusions.dart';
import 'diff_parser.dart';
import 'git_exceptions.dart';
import 'git_runner.dart';

/// SHA пустого дерева. Позволяет единообразно сравнивать индекс с «ничем»,
/// когда в репозитории ещё нет ни одного коммита.
const String kEmptyTreeSha = '4b825dc642cb6eb9a060e54bf8d69288fbee4904';

/// Ветка бэкапа. Фиксируем явно, чтобы не зависеть от `init.defaultBranch`.
const String kBackupBranch = 'main';

/// Автор коммитов бэкапа. Задаётся в конфиге самого репозитория, поэтому
/// глобальные настройки git пользователя не нужны и не меняются.
const String kCommitterName = 'VaultKeeper';
const String kCommitterEmail = 'vaultkeeper@localhost';

/// Тип изменения файла между двумя состояниями.
enum FileChangeKind {
  added,
  modified,
  deleted,
  renamed,
  copied,
  typeChanged,
  unknown,
}

/// Изменение одного файла.
class FileChange {
  const FileChange({required this.kind, required this.path, this.previousPath});

  final FileChangeKind kind;

  /// Путь относительно корня хранилища.
  final String path;

  /// Прежний путь для переименований и копирований.
  final String? previousPath;

  @override
  String toString() => previousPath == null
      ? '${kind.name}: $path'
      : '${kind.name}: $previousPath -> $path';
}

/// Коммит бэкапа.
class BackupCommit {
  const BackupCommit({
    required this.sha,
    required this.timestamp,
    required this.subject,
  });

  final String sha;
  final DateTime timestamp;
  final String subject;

  /// Спасательный коммит, сделанный перед откатом.
  bool get isRescue => subject.startsWith('rescue:');
}

/// Бэкап-репозиторий хранилища.
///
/// git-директория лежит вне хранилища, рабочим деревом объявлена сама папка
/// хранилища. Внутри хранилища не создаётся ни одного файла VaultKeeper:
/// список исключений тоже хранится снаружи, через `core.excludesFile`.
class BackupRepository {
  BackupRepository({
    required this.gitDir,
    required this.vaultPath,
    required this.excludesFilePath,
    GitRunner runner = const GitRunner(),
  }) : _runner = runner.forRepository(gitDir: gitDir, workTree: vaultPath);

  final String gitDir;
  final String vaultPath;
  final String excludesFilePath;

  final GitRunner _runner;

  bool get isInitialized => Directory(gitDir).existsSync();

  /// Создаёт репозиторий, если его ещё нет, и приводит конфигурацию к нужной.
  ///
  /// Идемпотентна: повторный вызов лишь освежает конфиг.
  Future<void> initialize({
    ExclusionSet exclusions = const ExclusionSet(),
  }) async {
    if (!Directory(vaultPath).existsSync()) {
      throw VaultNotFoundException(vaultPath);
    }

    if (!isInitialized) {
      await Directory(gitDir).create(recursive: true);
      await _runner.run(<String>['init'], timeout: const Duration(minutes: 1));
      // Ветку задаём сами: `git init -b` зависит от версии, а
      // `init.defaultBranch` пользователя до нас не доходит (GIT_CONFIG_GLOBAL).
      await _runner.run(<String>[
        'symbolic-ref',
        'HEAD',
        'refs/heads/$kBackupBranch',
      ]);
    }

    await _applyConfiguration();
    await exclusions.writeTo(excludesFilePath);
  }

  Future<void> _applyConfiguration() async {
    const settings = <String, String>{
      // Репозиторий не bare: ему нужно рабочее дерево для отката.
      'core.bare': 'false',
      // Собственная личность коммитера — глобальный user.name не требуется.
      'user.name': kCommitterName,
      'user.email': kCommitterEmail,
      // Подпись коммитов в фоновом режиме невозможна (нет доступа к агенту).
      'commit.gpgSign': 'false',
      'tag.gpgSign': 'false',
      // Кириллица и юникод в путях выводятся как есть, а не в \NNN-escape.
      'core.quotePath': 'false',
      // Содержимое заметок сохраняется байт в байт.
      'core.autocrlf': 'false',
      'core.safecrlf': 'false',
      // Крупные вложения (видео, архивы) не пытаемся дельта-сжимать: выигрыш
      // около нуля, а время и память тратятся заметные.
      'core.bigFileThreshold': '32m',
      // Reflog — страховка: даёт восстановить ссылку после сбоя.
      'core.logAllRefUpdates': 'true',
    };

    for (final entry in settings.entries) {
      await _runner.run(<String>['config', entry.key, entry.value]);
    }
    await _runner.run(<String>[
      'config',
      'core.excludesFile',
      excludesFilePath,
    ]);
  }

  /// Проверяет целостность репозитория. Бросает
  /// [BackupRepositoryDamagedException], если git не признаёт его своим.
  Future<void> verify() async {
    if (!isInitialized) {
      throw BackupRepositoryDamagedException(
        gitDir,
        'каталог репозитория отсутствует',
      );
    }
    final result = await _runner.run(
      <String>['rev-parse', '--git-dir'],
      allowFailure: true,
      timeout: const Duration(seconds: 30),
    );
    if (!result.isSuccess) {
      throw BackupRepositoryDamagedException(gitDir, result.stderr.trim());
    }
  }

  /// SHA текущего HEAD или `null`, если коммитов ещё нет.
  Future<String?> headSha() async {
    final result = await _runner.run(
      <String>['rev-parse', '--verify', '--quiet', 'HEAD'],
      allowFailure: true,
      timeout: const Duration(seconds: 30),
    );
    final sha = result.stdout.trim();
    return result.isSuccess && sha.isNotEmpty ? sha : null;
  }

  /// Есть ли в хранилище изменения относительно последнего бэкапа.
  Future<bool> hasUncommittedChanges() async {
    final result = await _runner.run(<String>[
      'status',
      '--porcelain',
      '--untracked-files=all',
    ]);
    return result.stdout.trim().isNotEmpty;
  }

  /// Индексирует текущее состояние хранилища и коммитит его.
  ///
  /// Возвращает SHA нового коммита или `null`, если изменений не было —
  /// пустые коммиты не создаются, чтобы история не раздувалась.
  Future<String?> commitAll(String message) async {
    await _stageAll();

    final head = await headSha();
    final diff = await _runner.run(<String>[
      'diff',
      '--cached',
      '--quiet',
      head ?? kEmptyTreeSha,
    ], allowFailure: true);
    // `--quiet` кодирует ответ кодом возврата: 0 — различий нет, 1 — есть.
    if (diff.exitCode == 0) {
      return null;
    }
    if (diff.exitCode != 1) {
      throw GitCommandException(
        arguments: diff.arguments,
        exitCode: diff.exitCode,
        stderr: diff.stderr,
      );
    }

    await _runner.run(<String>[
      'commit',
      '--no-verify',
      '--no-gpg-sign',
      '-m',
      message,
    ]);
    return headSha();
  }

  Future<void> _stageAll() async {
    // `add -A` из корня рабочего дерева фиксирует и добавления, и изменения,
    // и удаления. Вложенные репозитории уже отсечены файлом исключений.
    await _runner.run(<String>['add', '-A', '--', '.']);
  }

  /// История бэкапов, новые коммиты первыми.
  Future<List<BackupCommit>> listCommits({int? limit}) async {
    final result = await _runner.run(<String>[
      'log',
      if (limit != null) '--max-count=$limit',
      // %x1f — разделитель полей, в путях и сообщениях он не встречается.
      '--format=%H%x1f%aI%x1f%s',
    ], allowFailure: true);

    if (!result.isSuccess) {
      // Единственная ожидаемая причина — веток ещё нет.
      if (result.stderr.contains('does not have any commits') ||
          result.stderr.contains('unknown revision')) {
        return const <BackupCommit>[];
      }
      throw GitCommandException(
        arguments: result.arguments,
        exitCode: result.exitCode,
        stderr: result.stderr,
      );
    }

    return result.stdoutLines.map((line) {
      final parts = line.split('\x1f');
      return BackupCommit(
        sha: parts[0],
        timestamp: DateTime.parse(parts[1]),
        subject: parts.length > 2 ? parts[2] : '',
      );
    }).toList();
  }

  /// Список изменений между двумя состояниями.
  ///
  /// [from] равный `null` означает пустое дерево — так получается содержимое
  /// самого первого коммита.
  Future<List<FileChange>> diff({
    required String? from,
    required String to,
  }) async {
    final result = await _runner.run(<String>[
      'diff',
      '--name-status',
      // Определять переименования: иначе перенос заметки выглядит как
      // удаление плюс добавление, и статистика по дню врёт.
      '--find-renames',
      // -z: пути разделены \0 и не экранируются, что безопасно для любых имён.
      '-z',
      from ?? kEmptyTreeSha,
      to,
    ]);
    return _parseNameStatusZ(result.stdout);
  }

  /// Изменения рабочего каталога относительно последнего бэкапа.
  Future<List<FileChange>> diffWorkingTree() async {
    await _stageAll();
    final head = await headSha();
    final result = await _runner.run(<String>[
      'diff',
      '--name-status',
      '--find-renames',
      '-z',
      '--cached',
      head ?? kEmptyTreeSha,
    ]);
    return _parseNameStatusZ(result.stdout);
  }

  /// Что произойдёт с рабочим каталогом при откате на [targetSha].
  ///
  /// Направление сравнения — от текущего состояния к целевому, а не наоборот:
  /// пользователю нужно видеть «файл будет удалён», а не «файл был добавлен
  /// после той даты». За это отвечает `-R`.
  Future<List<FileChange>> diffWorkingTreeTo(String targetSha) async {
    await _stageAll();
    final result = await _runner.run(<String>[
      'diff',
      '--name-status',
      '--find-renames',
      '-z',
      '-R',
      '--cached',
      targetSha,
    ]);
    return _parseNameStatusZ(result.stdout);
  }

  /// Приводит рабочий каталог хранилища к состоянию коммита [sha].
  ///
  /// Меняется только содержимое рабочего каталога и индекс: HEAD остаётся на
  /// месте, история не переписывается. Файлы, появившиеся после [sha],
  /// удаляются; файлы, существовавшие на тот момент, восстанавливаются.
  Future<void> restoreWorkingTree(String sha) async {
    await _runner.run(<String>['read-tree', '--reset', '-u', sha]);
  }

  /// Построчное сравнение одного файла между двумя состояниями.
  ///
  /// [from] равный `null` означает пустое дерево — так показывается содержимое
  /// файла, добавленного первым коммитом.
  Future<FileDiff> fileDiff({
    required String? from,
    required String to,
    required String path,
  }) async {
    final result = await _runner.run(<String>[
      'diff',
      '--no-color',
      // Внешние diff-утилиты пользователя выдали бы неразбираемый формат.
      '--no-ext-diff',
      '--find-renames',
      '--unified=3',
      from ?? kEmptyTreeSha,
      to,
      '--',
      path,
    ]);

    return parseUnifiedDiff(result.stdout, path: path);
  }

  /// Все файлы состояния [commitSha] с размерами.
  ///
  /// Один вызов git отдаёт и пути, и размеры блобов — отдельно ходить в
  /// файловую систему не нужно, да и нельзя: состояние прошлого дня существует
  /// только внутри репозитория.
  Future<List<TreeEntry>> listTree(String commitSha) async {
    final result = await _runner.run(<String>[
      'ls-tree',
      '-r',
      '-l',
      '-z',
      commitSha,
    ]);
    final entries = <TreeEntry>[];

    for (final record in result.stdout.split('\x00')) {
      if (record.isEmpty) {
        continue;
      }
      // `<режим> SP <тип> SP <sha> SP+ <размер> TAB <путь>`
      final tab = record.indexOf('\t');
      if (tab < 0) {
        continue;
      }
      final fields = record.substring(0, tab).split(RegExp(r'\s+'));
      if (fields.length < 4) {
        continue;
      }
      entries.add(
        TreeEntry(
          mode: fields[0],
          objectSha: fields[2],
          // У подмодулей размер обозначен прочерком.
          sizeBytes: int.tryParse(fields[3]) ?? 0,
          path: record.substring(tab + 1),
        ),
      );
    }
    return entries;
  }

  /// Читает содержимое блобов пачкой, одним процессом git.
  ///
  /// Запускать `git show` на каждый файл нельзя: на хранилище в тысячи заметок
  /// это тысячи процессов. `cat-file --batch` отдаёт всё за один запуск.
  Future<Map<String, String>> readBlobs(List<String> objectShas) async {
    if (objectShas.isEmpty) {
      return <String, String>{};
    }

    final process = await Process.start('git', <String>[
      '--git-dir',
      gitDir,
      'cat-file',
      '--batch',
    ], workingDirectory: gitDir);

    final collected = BytesBuilder(copy: false);
    final done = process.stdout.listen(collected.add).asFuture<void>();
    final errors = process.stderr.transform(utf8.decoder).join();

    process.stdin.write(objectShas.join('\n'));
    process.stdin.writeln();
    await process.stdin.close();

    final exitCode = await process.exitCode;
    await done;
    if (exitCode != 0) {
      throw GitCommandException(
        arguments: <String>['cat-file', '--batch'],
        exitCode: exitCode,
        stderr: await errors,
      );
    }

    return _parseCatFileBatch(collected.takeBytes(), objectShas.length);
  }

  /// Размер бэкап-репозитория на диске в байтах.
  Future<int> repositorySizeBytes() async {
    final result = await _runner.run(<String>[
      'count-objects',
      '-v',
    ], allowFailure: true);
    if (!result.isSuccess) {
      return 0;
    }
    var total = 0;
    for (final line in result.stdoutLines) {
      // Интересуют только строки размеров, они в килобайтах.
      if (line.startsWith('size:') || line.startsWith('size-pack:')) {
        total += (int.tryParse(line.split(':').last.trim()) ?? 0) * 1024;
      }
    }
    return total;
  }
}

/// Файл внутри дерева коммита.
class TreeEntry {
  const TreeEntry({
    required this.mode,
    required this.objectSha,
    required this.sizeBytes,
    required this.path,
  });

  final String mode;
  final String objectSha;
  final int sizeBytes;
  final String path;

  /// Символическая ссылка: её «содержимое» — путь назначения, а не текст.
  bool get isSymlink => mode == '120000';

  /// Ссылка на вложенный репозиторий. Появиться не должна — такие каталоги
  /// исключаются, — но встретить её лучше осознанно.
  bool get isGitlink => mode == '160000';
}

/// Разбирает поток `git cat-file --batch`.
///
/// На каждый объект: строка `<sha> SP <тип> SP <размер>`, затем ровно `размер`
/// байт содержимого и перевод строки. Размер в байтах, поэтому резать поток
/// нужно именно по байтам — на UTF-8 посимвольная нарезка разъехалась бы.
Map<String, String> _parseCatFileBatch(Uint8List bytes, int expected) {
  final blobs = <String, String>{};
  var offset = 0;

  while (offset < bytes.length && blobs.length < expected) {
    final lineEnd = bytes.indexOf(0x0a, offset);
    if (lineEnd < 0) {
      break;
    }

    final header = utf8.decode(
      bytes.sublist(offset, lineEnd),
      allowMalformed: true,
    );
    offset = lineEnd + 1;

    final parts = header.split(' ');
    if (parts.length < 3) {
      // `<sha> missing` — объекта нет; содержимого за таким ответом не следует.
      continue;
    }

    final size = int.tryParse(parts[2]) ?? 0;
    final end = (offset + size).clamp(0, bytes.length);
    blobs[parts[0]] = utf8.decode(
      bytes.sublist(offset, end),
      allowMalformed: true,
    );
    // +1 — перевод строки, которым git отделяет объекты друг от друга.
    offset = end + 1;
  }

  return blobs;
}

/// Разбирает вывод `git diff --name-status -z`.
///
/// Формат: `<статус>\0<путь>\0`, а для R/C — `<статус>\0<старый>\0<новый>\0`.
List<FileChange> _parseNameStatusZ(String raw) {
  final tokens = raw.split('\x00').where((token) => token.isNotEmpty).toList();
  final changes = <FileChange>[];

  var index = 0;
  while (index < tokens.length) {
    final status = tokens[index++];
    if (index >= tokens.length) {
      break;
    }
    final letter = status.isEmpty ? '?' : status[0];
    final isPair = letter == 'R' || letter == 'C';

    final first = tokens[index++];
    String? second;
    if (isPair) {
      if (index >= tokens.length) {
        break;
      }
      second = tokens[index++];
    }

    changes.add(
      FileChange(
        kind: _kindFromLetter(letter),
        path: second ?? first,
        previousPath: second == null ? null : first,
      ),
    );
  }
  return changes;
}

FileChangeKind _kindFromLetter(String letter) => switch (letter) {
  'A' => FileChangeKind.added,
  'M' => FileChangeKind.modified,
  'D' => FileChangeKind.deleted,
  'R' => FileChangeKind.renamed,
  'C' => FileChangeKind.copied,
  'T' => FileChangeKind.typeChanged,
  _ => FileChangeKind.unknown,
};
