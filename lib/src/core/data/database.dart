// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:logging/logging.dart';
import 'package:sqlite3/sqlite3.dart';

import 'tables.dart';

part 'database.g.dart';

final Logger _log = Logger('database');

/// Кэш статистики хранилища.
///
/// Содержимое базы целиком выводимо из git-истории, поэтому база всегда
/// одноразовая: при любых сомнениях её проще пересоздать, чем чинить.
@DriftDatabase(
  tables: <Type>[
    BackupCommits,
    DailyMetrics,
    ExtensionMetrics,
    DirectoryMetrics,
  ],
)
class VaultKeeperDatabase extends _$VaultKeeperDatabase {
  VaultKeeperDatabase(super.executor);

  /// Открывает базу файлом. Драйвер работает в отдельном изоляте, поэтому
  /// запросы не блокируют интерфейс.
  factory VaultKeeperDatabase.open(String path) =>
      VaultKeeperDatabase(_openConnection(path));

  /// База в памяти — для тестов.
  factory VaultKeeperDatabase.memory() =>
      VaultKeeperDatabase(NativeDatabase.memory());

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (Migrator m) => m.createAll(),
    // Кэш не мигрируют — его пересобирают. Схема меняется вместе со способом
    // подсчёта, и пересчитанные заново метрики надёжнее переписанных старых.
    onUpgrade: (Migrator m, int from, int to) async {
      _log.info('Схема кэша изменилась ($from → $to), пересобираю базу.');
      for (final table in allTables) {
        await m.deleteTable(table.actualTableName);
      }
      await m.createAll();
    },
    beforeOpen: (OpeningDetails details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );

  /// SHA коммитов, для которых статистика уже посчитана.
  Future<Set<String>> indexedCommitShas(String vaultId) async {
    final query = selectOnly(backupCommits)
      ..addColumns(<Expression<Object>>[backupCommits.sha])
      ..where(backupCommits.vaultId.equals(vaultId));
    final rows = await query.map((row) => row.read(backupCommits.sha)!).get();
    return rows.toSet();
  }

  /// Сохраняет метрики одного коммита целиком.
  ///
  /// Всё в одной транзакции: наполовину посчитанный коммит выглядел бы как
  /// посчитанный и никогда бы не пересчитался.
  Future<void> saveCommitMetrics({
    required BackupCommitsCompanion commit,
    required DailyMetricsCompanion daily,
    required List<ExtensionMetricsCompanion> extensions,
    required List<DirectoryMetricsCompanion> directories,
  }) => transaction(() async {
    await into(backupCommits).insertOnConflictUpdate(commit);
    await into(dailyMetrics).insertOnConflictUpdate(daily);

    final sha = commit.sha.value;
    await (delete(
      extensionMetrics,
    )..where((t) => t.commitSha.equals(sha))).go();
    await (delete(
      directoryMetrics,
    )..where((t) => t.commitSha.equals(sha))).go();

    await batch((Batch batch) {
      batch.insertAll(extensionMetrics, extensions);
      batch.insertAll(directoryMetrics, directories);
    });
  });

  /// Метрики за период, от старых к новым.
  Future<List<DailyMetric>> metricsInRange({
    required String vaultId,
    DateTime? from,
    DateTime? to,
  }) {
    final query = select(dailyMetrics)
      ..where((t) => t.vaultId.equals(vaultId))
      ..orderBy(<OrderClauseGenerator<$DailyMetricsTable>>[
        (t) => OrderingTerm.asc(t.day),
      ]);

    if (from != null) {
      query.where((t) => t.day.isBiggerOrEqualValue(formatDay(from)));
    }
    if (to != null) {
      query.where((t) => t.day.isSmallerOrEqualValue(formatDay(to)));
    }
    return query.get();
  }

  /// Самое свежее состояние хранилища.
  Future<DailyMetric?> latestMetric(String vaultId) {
    final query = select(dailyMetrics)
      ..where((t) => t.vaultId.equals(vaultId))
      ..orderBy(<OrderClauseGenerator<$DailyMetricsTable>>[
        (t) => OrderingTerm.desc(t.day),
      ])
      ..limit(1);
    return query.getSingleOrNull();
  }

  Future<List<ExtensionMetric>> extensionsForCommit(String sha) =>
      (select(extensionMetrics)..where((t) => t.commitSha.equals(sha))).get();

  Future<List<DirectoryMetric>> directoriesForCommit(String sha) =>
      (select(directoryMetrics)..where((t) => t.commitSha.equals(sha))).get();

  /// Динамика по каталогам первого уровня: метрики каждого каталога вместе с
  /// датой коммита, от старых к новым.
  ///
  /// Один запрос на все каталоги сразу: выбирать их по одному значило бы делать
  /// столько же запросов, сколько папок в хранилище.
  Future<List<DirectorySeriesRow>> directorySeries(String vaultId) async {
    final query =
        select(directoryMetrics).join(<Join<HasResultSet, dynamic>>[
          innerJoin(
            dailyMetrics,
            dailyMetrics.commitSha.equalsExp(directoryMetrics.commitSha),
          ),
        ])
          ..where(directoryMetrics.vaultId.equals(vaultId))
          ..orderBy(<OrderingTerm>[OrderingTerm.asc(dailyMetrics.day)]);

    final rows = await query.get();
    return <DirectorySeriesRow>[
      for (final row in rows)
        DirectorySeriesRow(
          day: row.readTable(dailyMetrics).day,
          metric: row.readTable(directoryMetrics),
        ),
    ];
  }

  /// Забывает всё, что относится к хранилищу (сменился путь, чистка настроек).
  Future<void> forgetVault(String vaultId) =>
      (delete(backupCommits)..where((t) => t.vaultId.equals(vaultId))).go();
}

/// Метрики каталога на конкретный день.
class DirectorySeriesRow {
  const DirectorySeriesRow({required this.day, required this.metric});

  /// Календарная дата коммита, `YYYY-MM-DD`.
  final String day;

  final DirectoryMetric metric;
}

/// Календарная дата в формате, в котором она лежит в базе.
String formatDay(DateTime time) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${time.year}-${two(time.month)}-${two(time.day)}';
}

/// Открывает файл базы, пересоздавая его, если он повреждён.
///
/// Потеря кэша безобидна: он полностью восстанавливается из git-истории. Отказ
/// запускаться из-за битого кэша — нет.
QueryExecutor _openConnection(String path) {
  final file = File(path);
  file.parent.createSync(recursive: true);

  if (file.existsSync() && !_isReadable(file.path)) {
    _log.warning('Кэш статистики повреждён, пересоздаю: $path');
    file.deleteSync();
    for (final suffix in <String>['-wal', '-shm']) {
      final companion = File('$path$suffix');
      if (companion.existsSync()) {
        companion.deleteSync();
      }
    }
  }

  return NativeDatabase.createInBackground(file);
}

bool _isReadable(String path) {
  Database? database;
  try {
    database = sqlite3.open(path);
    database.execute('PRAGMA quick_check');
    return true;
  } on SqliteException {
    return false;
  } finally {
    database?.close();
  }
}
