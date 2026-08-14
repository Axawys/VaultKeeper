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
import '../paths.dart';
import 'backup_service.dart';
import 'process_lock.dart';

final Logger _log = Logger('restore');

/// Что именно изменится в рабочем каталоге при откате.
///
/// Показывается пользователю до подтверждения: операция разрушительна для
/// рабочей папки, и он должен видеть масштаб заранее.
class RestorePreview {
  const RestorePreview({
    required this.targetSha,
    required this.targetCommit,
    required this.changes,
    required this.hasUncommittedChanges,
  });

  final String targetSha;
  final BackupCommit targetCommit;

  /// Изменения в направлении «текущее состояние → выбранный день».
  final List<FileChange> changes;

  /// Есть ли прямо сейчас несохранённые изменения. Если да, перед откатом
  /// будет сделан спасательный коммит.
  final bool hasUncommittedChanges;

  Iterable<FileChange> get _kinds => changes;

  /// Файлы, которых на выбранную дату не было — они будут удалены.
  int get filesToDelete =>
      _kinds.where((c) => c.kind == FileChangeKind.deleted).length;

  /// Файлы, существовавшие на выбранную дату и удалённые позже, — вернутся.
  int get filesToRestore =>
      _kinds.where((c) => c.kind == FileChangeKind.added).length;

  /// Файлы, содержимое которых откатится к прежней версии.
  int get filesToModify => _kinds
      .where(
        (c) =>
            c.kind == FileChangeKind.modified ||
            c.kind == FileChangeKind.renamed ||
            c.kind == FileChangeKind.copied ||
            c.kind == FileChangeKind.typeChanged,
      )
      .length;

  bool get isEmpty => changes.isEmpty;

  int get totalAffected => changes.length;
}

/// Итог отката.
class RestoreResult {
  const RestoreResult({
    required this.targetSha,
    required this.affectedFiles,
    this.rescueCommitSha,
  });

  final String targetSha;
  final int affectedFiles;

  /// Коммит, которым спасено состояние, бывшее до отката. `null`, если
  /// несохранённых изменений не было и спасать было нечего.
  final String? rescueCommitSha;

  bool get madeRescueCommit => rescueCommitSha != null;
}

/// Откат содержимого хранилища на состояние выбранного дня.
///
/// История бэкапа при этом не меняется: HEAD остаётся на месте, ни один коммит
/// не переписывается и не удаляется. Меняется только рабочий каталог, поэтому
/// откат всегда обратим — вернуться можно на любой другой день, включая тот,
/// с которого откатились.
class RestoreService {
  RestoreService({required this.backupService});

  final BackupService backupService;

  BackupRepository get _repository => backupService.repository;

  AppPaths get _paths => backupService.paths;

  String get _lockPath =>
      p.join(_paths.repoDir(backupService.vaultId), 'backup.lock');

  /// Считает, что изменится при откате на [targetSha].
  Future<RestorePreview> preview(String targetSha) async {
    await _ensureVaultExists();
    await _repository.verify();

    final commits = await _repository.listCommits();
    final target = commits.firstWhere(
      (commit) => commit.sha == targetSha,
      orElse: () =>
          throw ArgumentError('Коммит $targetSha не найден в истории бэкапов'),
    );

    final hasChanges = await _repository.hasUncommittedChanges();
    final changes = await _repository.diffWorkingTreeTo(targetSha);

    return RestorePreview(
      targetSha: targetSha,
      targetCommit: target,
      changes: changes,
      hasUncommittedChanges: hasChanges,
    );
  }

  /// Выполняет откат.
  ///
  /// Порядок принципиален: сначала спасательный коммит, и только потом
  /// изменение рабочего каталога. Иначе состояние, которое пользователь видел
  /// перед откатом, исчезло бы безвозвратно.
  Future<RestoreResult> restore(String targetSha, {DateTime? now}) async {
    final result = await ProcessLock.withLock(
      _lockPath,
      () => _restoreLocked(targetSha, now),
    );
    if (result == null) {
      throw const RepositoryBusyException();
    }
    return result;
  }

  Future<RestoreResult> _restoreLocked(String targetSha, DateTime? now) async {
    await _ensureVaultExists();
    await _repository.verify();

    final rescueSha = await _repository.commitAll(
      'rescue: ${formatBackupTimestamp(now ?? DateTime.now())}',
    );
    if (rescueSha != null) {
      _log.info(
        'Спасательный коммит перед откатом: ${rescueSha.substring(0, 10)}',
      );
    }

    // Считается уже после спасательного коммита: к этому моменту рабочий
    // каталог и HEAD совпадают, так что число файлов точное.
    final changes = await _repository.diffWorkingTreeTo(targetSha);

    _log.info('Откат на $targetSha: затронуто ${changes.length} файлов.');
    await _repository.restoreWorkingTree(targetSha);
    _log.info('Откат завершён. История не изменена, HEAD на месте.');

    return RestoreResult(
      targetSha: targetSha,
      affectedFiles: changes.length,
      rescueCommitSha: rescueSha,
    );
  }

  Future<void> _ensureVaultExists() async {
    if (!Directory(backupService.vaultPath).existsSync()) {
      throw VaultNotFoundException(backupService.vaultPath);
    }
  }
}
