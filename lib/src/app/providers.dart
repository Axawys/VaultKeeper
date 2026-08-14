// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/backup/backup_service.dart';
import '../core/backup/restore_service.dart';
import '../core/data/app_config.dart';
import '../core/data/database.dart';
import '../core/git/backup_repo.dart';
import '../core/git/diff_parser.dart';
import '../core/git/git_environment.dart';
import '../core/paths.dart';
import '../core/stats/stats_repository.dart';
import '../core/vault/vault_scanner.dart';
import 'theme.dart';

/// Пути приложения (XDG).
final Provider<AppPaths> appPathsProvider = Provider<AppPaths>(
  (ref) => AppPaths.resolve(),
);

/// Наличие и версия git. Проверяется один раз при старте.
final FutureProvider<GitInstallation> gitInstallationProvider =
    FutureProvider<GitInstallation>((ref) => checkGitInstallation());

/// Настройки приложения.
final AsyncNotifierProvider<ConfigController, AppConfig> configProvider =
    AsyncNotifierProvider<ConfigController, AppConfig>(ConfigController.new);

class ConfigController extends AsyncNotifier<AppConfig> {
  ConfigStore get _store => ConfigStore(ref.read(appPathsProvider).configFile);

  @override
  Future<AppConfig> build() async {
    final paths = ref.read(appPathsProvider);
    await paths.ensureDirectories();
    return _store.load();
  }

  Future<void> _update(AppConfig Function(AppConfig current) change) async {
    final current = state.value ?? const AppConfig();
    final updated = change(current);
    state = AsyncData<AppConfig>(updated);
    await _store.save(updated);
  }

  Future<void> setVaultPath(String path) =>
      _update((current) => current.copyWith(vaultPath: path));

  Future<void> setThemeMode(AppThemeMode mode) =>
      _update((current) => current.copyWith(themeMode: mode));

  Future<void> setExclusions(List<String> patterns) =>
      _update((current) => current.copyWith(exclusionPatterns: patterns));

  Future<void> setAutoBackupEnabled({required bool enabled}) =>
      _update((current) => current.copyWith(autoBackupEnabled: enabled));

  Future<void> setBackupRoot(String? root) => _update(
    (current) => root == null
        ? current.copyWith(clearBackupRootOverride: true)
        : current.copyWith(backupRootOverride: root),
  );

  Future<void> markBackedUp() =>
      _update((current) => current.copyWith(lastBackupAt: DateTime.now()));

  Future<void> setAccentColor(Color color) =>
      _update((current) => current.copyWith(accentColor: color.toARGB32()));

  Future<void> setSchemeVariant(AppSchemeVariant variant) =>
      _update((current) => current.copyWith(schemeVariant: variant));

  Future<void> setUiScale(double scale) =>
      _update((current) => current.copyWith(uiScale: scale.clamp(0.8, 1.6)));

  Future<void> setFontFamily(String? family) => _update(
    (current) => family == null
        ? current.copyWith(clearFontFamily: true)
        : current.copyWith(fontFamily: family),
  );
}

/// Выбранное оформление.
final Provider<AppThemeMode> appThemeProvider = Provider<AppThemeMode>(
  (ref) => ref.watch(configProvider).value?.themeMode ?? AppThemeMode.system,
);

/// Пользовательские настройки внешнего вида: акцент, схема, шрифт, масштаб.
final Provider<ThemeCustomization> themeCustomizationProvider =
    Provider<ThemeCustomization>((ref) {
      final config = ref.watch(configProvider).value ?? const AppConfig();

      return ThemeCustomization(
        accentColor: Color(config.accentColor),
        variant: schemeVariantOf(config.schemeVariant),
        fontFamily: config.fontFamily,
        scale: config.uiScale,
      );
    });

/// Режим для `MaterialApp`.
///
/// Палитры, существующие только в тёмном варианте, включают тёмный режим
/// принудительно; github и yaru есть в обоих и следуют системной светлости.
final Provider<ThemeMode> themeModeProvider = Provider<ThemeMode>((ref) {
  final mode = ref.watch(appThemeProvider);
  if (mode.isDarkOnly) {
    return ThemeMode.dark;
  }
  if (mode.followsSystem) {
    return ThemeMode.system;
  }
  return ThemeMode.light;
});

/// Кэш статистики. Живёт всё время работы приложения.
final Provider<VaultKeeperDatabase> databaseProvider =
    Provider<VaultKeeperDatabase>((ref) {
      final database = VaultKeeperDatabase.open(
        ref.watch(appPathsProvider).databaseFile,
      );
      ref.onDispose(database.close);
      return database;
    });

/// Всё, что нужно для работы с настроенным хранилищем.
///
/// `null`, пока путь к хранилищу не задан: экраны в этом состоянии предлагают
/// настройку вместо пустых графиков.
class VaultContext {
  const VaultContext({
    required this.vaultPath,
    required this.backupService,
    required this.restoreService,
    required this.statsRepository,
  });

  final String vaultPath;
  final BackupService backupService;
  final RestoreService restoreService;
  final StatsRepository statsRepository;

  String get vaultId => backupService.vaultId;

  BackupRepository get repository => backupService.repository;
}

final Provider<VaultContext?> vaultContextProvider = Provider<VaultContext?>((
  ref,
) {
  final config = ref.watch(configProvider).value;
  if (config == null || !config.isConfigured) {
    return null;
  }

  final backup = BackupService(
    vaultPath: config.vaultPath!,
    paths: ref.watch(appPathsProvider).withReposRoot(config.backupRootOverride),
    userExclusions: config.exclusionPatterns,
  );

  return VaultContext(
    vaultPath: config.vaultPath!,
    backupService: backup,
    restoreService: RestoreService(backupService: backup),
    statsRepository: StatsRepository(
      database: ref.watch(databaseProvider),
      repository: backup.repository,
      vaultId: backup.vaultId,
    ),
  );
});

/// Сводка для главного экрана.
class DashboardData {
  const DashboardData({
    required this.lastBackup,
    required this.hasUncommittedChanges,
    required this.repositorySizeBytes,
    required this.commitCount,
    required this.scan,
    required this.latest,
    required this.weekAgo,
  });

  final BackupCommit? lastBackup;
  final bool hasUncommittedChanges;
  final int repositorySizeBytes;
  final int commitCount;

  /// Текущее состояние папки на диске.
  final VaultScanResult scan;

  /// Последние посчитанные метрики и метрики недельной давности — для дельты.
  final DailyMetric? latest;
  final DailyMetric? weekAgo;

  bool get isFirstRun => lastBackup == null;
}

final FutureProvider<DashboardData> dashboardProvider =
    FutureProvider<DashboardData>((ref) async {
      final context = ref.watch(vaultContextProvider);
      if (context == null) {
        throw StateError('Хранилище не настроено');
      }

      final scan = await scanVault(context.vaultPath);
      final initialized = context.repository.isInitialized;

      final commits = initialized
          ? await context.repository.listCommits()
          : <BackupCommit>[];
      final database = ref.watch(databaseProvider);
      final metrics = await database.metricsInRange(vaultId: context.vaultId);

      final weekAgoDay = formatDay(
        DateTime.now().subtract(const Duration(days: 7)),
      );

      return DashboardData(
        lastBackup: commits.isEmpty ? null : commits.first,
        hasUncommittedChanges:
            initialized && await context.repository.hasUncommittedChanges(),
        repositorySizeBytes: initialized
            ? await context.repository.repositorySizeBytes()
            : 0,
        commitCount: commits.length,
        scan: scan,
        latest: metrics.isEmpty ? null : metrics.last,
        weekAgo: metrics
            .where((metric) => metric.day.compareTo(weekAgoDay) <= 0)
            .lastOrNull,
      );
    });

/// История бэкапов, новые сверху.
final FutureProvider<List<BackupCommit>> commitsProvider =
    FutureProvider<List<BackupCommit>>((ref) async {
      final context = ref.watch(vaultContextProvider);
      if (context == null || !context.repository.isInitialized) {
        return <BackupCommit>[];
      }
      return context.repository.listCommits();
    });

/// Метрики за всё время (фильтрация по периоду — уже в экране статистики).
final FutureProvider<List<DailyMetric>> metricsProvider =
    FutureProvider<List<DailyMetric>>((ref) async {
      final context = ref.watch(vaultContextProvider);
      if (context == null) {
        return <DailyMetric>[];
      }
      return ref
          .watch(databaseProvider)
          .metricsInRange(vaultId: context.vaultId);
    });

/// Изменения за конкретный день — считаются по запросу, не кэшируются в базе.
final dayDetailsProvider = FutureProvider.family<DayDetails, String>((
  ref,
  sha,
) async {
  final context = ref.watch(vaultContextProvider);
  if (context == null) {
    throw StateError('Хранилище не настроено');
  }

  final commits = await ref.watch(commitsProvider.future);
  final index = commits.indexWhere((commit) => commit.sha == sha);
  final previous = index >= 0 && index + 1 < commits.length
      ? commits[index + 1]
      : null;

  final database = ref.watch(databaseProvider);
  final metrics = await database.metricsInRange(vaultId: context.vaultId);

  DailyMetric? metricFor(String? commitSha) => commitSha == null
      ? null
      : metrics.where((m) => m.commitSha == commitSha).firstOrNull;

  return DayDetails(
    commit: commits[index < 0 ? 0 : index],
    previous: previous,
    changes: await context.repository.diff(from: previous?.sha, to: sha),
    metric: metricFor(sha),
    previousMetric: metricFor(previous?.sha),
    directories: await database.directoriesForCommit(sha),
  );
});

/// Построчное сравнение одного файла за конкретный день.
///
/// Считается по запросу и только для открытого файла: тянуть diff всех
/// изменившихся файлов сразу незачем, а на дне с сотней правок это была бы
/// сотня вызовов git впустую.
final fileDiffProvider =
    FutureProvider.family<FileDiff, ({String sha, String path})>((
      ref,
      args,
    ) async {
      final context = ref.watch(vaultContextProvider);
      if (context == null) {
        throw StateError('Хранилище не настроено');
      }

      final commits = await ref.watch(commitsProvider.future);
      final index = commits.indexWhere((commit) => commit.sha == args.sha);
      final previous = index >= 0 && index + 1 < commits.length
          ? commits[index + 1]
          : null;

      return context.repository.fileDiff(
        from: previous?.sha,
        to: args.sha,
        path: args.path,
      );
    });

/// Что показывает экран дня.
class DayDetails {
  const DayDetails({
    required this.commit,
    required this.previous,
    required this.changes,
    required this.metric,
    required this.previousMetric,
    required this.directories,
  });

  final BackupCommit commit;
  final BackupCommit? previous;
  final List<FileChange> changes;
  final DailyMetric? metric;
  final DailyMetric? previousMetric;
  final List<DirectoryMetric> directories;

  int get wordDelta =>
      (metric?.wordCount ?? 0) - (previousMetric?.wordCount ?? 0);

  int get byteDelta =>
      (metric?.totalBytes ?? 0) - (previousMetric?.totalBytes ?? 0);

  int get fileDelta =>
      (metric?.fileCount ?? 0) - (previousMetric?.fileCount ?? 0);
}
