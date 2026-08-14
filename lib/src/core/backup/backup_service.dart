// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../git/backup_repo.dart';
import '../git/git_exceptions.dart';
import '../git/git_runner.dart';
import '../paths.dart';
import '../vault/exclusions.dart';
import '../vault/vault_scanner.dart';
import 'process_lock.dart';

final Logger _log = Logger('backup');

/// Чем закончилась попытка бэкапа.
enum BackupStatus {
  /// Создан новый коммит.
  committed,

  /// Изменений с прошлого бэкапа не было — коммит не создавался.
  unchanged,

  /// Бэкап уже выполняется другим процессом.
  alreadyRunning,
}

/// Итог бэкапа.
class BackupResult {
  const BackupResult({
    required this.status,
    this.commitSha,
    this.scan,
    this.warnings = const <String>[],
  });

  final BackupStatus status;
  final String? commitSha;
  final VaultScanResult? scan;

  /// Сообщения, которые стоит показать пользователю (вложенные репозитории,
  /// нечитаемые файлы). Бэкапу они не мешают.
  final List<String> warnings;
}

/// Оркестрирует бэкап: сканирование хранилища, обновление исключений, коммит.
class BackupService {
  BackupService({
    required this.vaultPath,
    required this.paths,
    this.userExclusions = kDefaultExclusionPatterns,
    this.runner = const GitRunner(),
  }) : vaultId = vaultIdForPath(vaultPath);

  final String vaultPath;
  final AppPaths paths;
  final List<String> userExclusions;
  final String vaultId;
  final GitRunner runner;

  String get _lockPath => p.join(paths.repoDir(vaultId), 'backup.lock');

  BackupRepository get repository => BackupRepository(
    gitDir: paths.gitDir(vaultId),
    vaultPath: vaultPath,
    excludesFilePath: paths.excludesFile(vaultId),
    runner: runner,
  );

  /// Выполняет бэкап под межпроцессной блокировкой.
  ///
  /// [now] переопределяется в тестах, чтобы сообщение коммита было предсказуемым.
  Future<BackupResult> runBackup({
    DateTime? now,
    String prefix = 'backup',
  }) async {
    if (!Directory(vaultPath).existsSync()) {
      throw VaultNotFoundException(vaultPath);
    }
    await Directory(paths.repoDir(vaultId)).create(recursive: true);

    final result = await ProcessLock.withLock(
      _lockPath,
      () => _runBackupLocked(now, prefix),
    );
    if (result == null) {
      _log.warning('Бэкап пропущен: он уже выполняется другим процессом.');
      return const BackupResult(status: BackupStatus.alreadyRunning);
    }
    return result;
  }

  Future<BackupResult> _runBackupLocked(DateTime? now, String prefix) async {
    if (!Directory(vaultPath).existsSync()) {
      throw VaultNotFoundException(vaultPath);
    }

    final repo = repository;
    // Сканирование перед каждым бэкапом, а не только при настройке: вложенный
    // репозиторий, созданный пользователем после настройки, иначе обрушил бы
    // `git add` целиком и автобэкап молча перестал бы работать.
    final scan = await scanVault(vaultPath);
    final exclusions = ExclusionSet(
      userPatterns: userExclusions,
      nestedRepositories: scan.nestedRepositories,
      hasOwnGitAtRoot: scan.hasOwnGitAtRoot,
    );

    if (repo.isInitialized) {
      await repo.verify();
      await exclusions.writeTo(repo.excludesFilePath);
    } else {
      _log.info('Создаю бэкап-репозиторий для $vaultPath');
      await repo.initialize(exclusions: exclusions);
    }

    final warnings = _warningsFor(scan);
    for (final warning in warnings) {
      _log.warning(warning);
    }

    final timestamp = now ?? DateTime.now();
    final message = '$prefix: ${formatBackupTimestamp(timestamp)}';

    final String? sha;
    try {
      sha = await repo.commitAll(message);
    } on GitCommandException catch (error) {
      throw _translate(error);
    }

    if (sha == null) {
      _log.info('Изменений нет — коммит не создан.');
      return BackupResult(
        status: BackupStatus.unchanged,
        scan: scan,
        warnings: warnings,
      );
    }

    _log.info(
      'Бэкап создан: ${sha.substring(0, 10)} '
      '(${scan.fileCount} файлов, ${formatBytes(scan.totalBytes)})',
    );
    return BackupResult(
      status: BackupStatus.committed,
      commitSha: sha,
      scan: scan,
      warnings: warnings,
    );
  }

  List<String> _warningsFor(VaultScanResult scan) => <String>[
    if (scan.nestedRepositories.isNotEmpty)
      'Вложенные git-репозитории исключены из бэкапа '
          '(${scan.nestedRepositories.length}): ${scan.nestedRepositories.join(', ')}. '
          'У них собственная история — бэкапьте их отдельно.',
    if (scan.unreadablePaths.isNotEmpty)
      'Не удалось прочитать ${scan.unreadablePaths.length} путей — они пропущены: '
          '${scan.unreadablePaths.take(5).join(', ')}',
  ];

  /// Переводит ошибки git в осмысленные для пользователя.
  GitException _translate(GitCommandException error) {
    final text = error.stderr.toLowerCase();
    if (text.contains('no space left on device') ||
        text.contains('quota exceeded')) {
      return OutOfDiskSpaceException(paths.repoDir(vaultId));
    }
    if (text.contains('does not have a commit checked out')) {
      // Значит, вложенный репозиторий появился между сканированием и коммитом.
      return BackupRepositoryDamagedException(
        paths.gitDir(vaultId),
        'внутри хранилища появился вложенный git-репозиторий; повторите бэкап',
      );
    }
    if (text.contains('index.lock')) {
      return BackupRepositoryDamagedException(
        paths.gitDir(vaultId),
        'остался файл блокировки index.lock от прерванной операции',
      );
    }
    if (text.contains('loose object') ||
        text.contains('object file') ||
        text.contains('corrupt')) {
      return BackupRepositoryDamagedException(
        paths.gitDir(vaultId),
        error.stderr.trim(),
      );
    }
    return error;
  }
}

/// Сообщение коммита бэкапа: `backup: 2026-08-14 09:30`.
String formatBackupTimestamp(DateTime time) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${time.year}-${two(time.month)}-${two(time.day)} '
      '${two(time.hour)}:${two(time.minute)}';
}

String formatBytes(int bytes) {
  const units = <String>['Б', 'КБ', 'МБ', 'ГБ'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value.toStringAsFixed(unit == 0 ? 0 : 1)} ${units[unit]}';
}
