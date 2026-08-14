// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'package:drift/drift.dart';
import 'package:logging/logging.dart';

import '../data/database.dart';
import '../git/backup_repo.dart';
import '../isolates/stats_worker.dart';
import 'stats_collector.dart';

final Logger _log = Logger('stats');

/// Ход индексации: сколько коммитов посчитано из скольких.
class IndexingProgress {
  const IndexingProgress({
    required this.done,
    required this.total,
    this.currentDay,
  });

  final int done;
  final int total;
  final String? currentDay;

  double get fraction => total == 0 ? 1 : done / total;
  bool get isComplete => done >= total;
}

/// Инкрементальный кэш статистики.
///
/// Считает метрики только для коммитов, которых ещё нет в базе. Полный
/// пересчёт истории нужен ровно один раз — при первом открытии приложения на
/// существующем бэкапе.
class StatsRepository {
  StatsRepository({
    required this.database,
    required this.repository,
    required this.vaultId,
  });

  final VaultKeeperDatabase database;
  final BackupRepository repository;
  final String vaultId;

  /// Досчитывает то, чего не хватает в кэше.
  ///
  /// Тяжёлая часть (чтение блобов и подсчёт слов) выполняется в отдельном
  /// изоляте, поэтому интерфейс не замирает даже на первой полной индексации.
  /// Прерывается через [cancelled] — пользователь может закрыть экран, не
  /// дожидаясь конца.
  Future<int> synchronize({
    void Function(IndexingProgress progress)? onProgress,
    bool Function()? cancelled,
  }) async {
    final commits = await repository.listCommits();
    if (commits.isEmpty) {
      onProgress?.call(const IndexingProgress(done: 0, total: 0));
      return 0;
    }

    final indexed = await database.indexedCommitShas(vaultId);
    // От старых к новым: если индексация прервётся, в кэше останется
    // непрерывная история с начала, а не дырки посередине.
    final pending = commits.reversed
        .where((commit) => !indexed.contains(commit.sha))
        .toList(growable: false);

    if (pending.isEmpty) {
      onProgress?.call(
        IndexingProgress(done: commits.length, total: commits.length),
      );
      return 0;
    }

    _log.info('Индексирую ${pending.length} коммитов из ${commits.length}.');

    var done = 0;
    final stream = computeStatsInIsolate(
      gitDir: repository.gitDir,
      vaultPath: repository.vaultPath,
      commitShas: pending.map((commit) => commit.sha).toList(growable: false),
    );

    await for (final computed in stream) {
      final commit = pending[computed.index];
      await _save(commit, computed.stats);

      done++;
      onProgress?.call(
        IndexingProgress(
          done: done,
          total: pending.length,
          currentDay: formatDay(commit.timestamp),
        ),
      );

      if (cancelled?.call() ?? false) {
        _log.info(
          'Индексация прервана пользователем на $done из ${pending.length}.',
        );
        break;
      }
    }

    return done;
  }

  Future<void> _save(BackupCommit commit, CommitStats stats) {
    return database.saveCommitMetrics(
      commit: BackupCommitsCompanion.insert(
        sha: commit.sha,
        vaultId: vaultId,
        committedAt: commit.timestamp,
        subject: commit.subject,
        isRescue: Value<bool>(commit.isRescue),
      ),
      daily: DailyMetricsCompanion.insert(
        commitSha: commit.sha,
        vaultId: vaultId,
        day: formatDay(commit.timestamp),
        totalBytes: stats.totalBytes,
        fileCount: stats.fileCount,
        wordCount: stats.wordCount,
        markdownFileCount: stats.markdownFileCount,
      ),
      extensions: <ExtensionMetricsCompanion>[
        for (final group in stats.byExtension)
          ExtensionMetricsCompanion.insert(
            commitSha: commit.sha,
            vaultId: vaultId,
            extension: group.name,
            fileCount: group.fileCount,
            totalBytes: group.totalBytes,
          ),
      ],
      directories: <DirectoryMetricsCompanion>[
        for (final group in stats.byDirectory)
          DirectoryMetricsCompanion.insert(
            commitSha: commit.sha,
            vaultId: vaultId,
            directory: group.name,
            fileCount: group.fileCount,
            totalBytes: group.totalBytes,
            wordCount: group.wordCount,
          ),
      ],
    );
  }
}
