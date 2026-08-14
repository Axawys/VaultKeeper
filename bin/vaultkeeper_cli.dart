// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

/// Консольная часть VaultKeeper.
///
/// Именно её запускает systemd-таймер: отдельный бинарник не тянет Flutter и
/// работает без графической сессии. Собирается так:
///
/// ```
/// dart build cli -o build/cli
/// ```
///
/// Именно `dart build cli`, а не `dart compile exe`: пакет sqlite3 поставляет
/// нативную библиотеку через build hooks, которые `dart compile` не выполняет.
/// Результат — бандл `bin/vaultkeeper_cli` рядом с `lib/libsqlite3.so`,
/// переносить их нужно вместе.
library;

import 'dart:io';

import 'package:args/args.dart';
import 'package:vaultkeeper/src/core/backup/backup_service.dart';
import 'package:vaultkeeper/src/core/data/app_config.dart';
import 'package:vaultkeeper/src/core/data/database.dart';
import 'package:vaultkeeper/src/core/git/git_environment.dart';
import 'package:vaultkeeper/src/core/git/git_exceptions.dart';
import 'package:vaultkeeper/src/core/logging/app_logger.dart';
import 'package:vaultkeeper/src/core/paths.dart';
import 'package:vaultkeeper/src/core/scheduler/systemd_installer.dart';
import 'package:vaultkeeper/src/core/stats/stats_repository.dart';

/// Коды возврата. systemd и скрипты пользователя различают причины отказа
/// именно по ним, поэтому набор фиксированный.
class ExitCodes {
  static const int success = 0;
  static const int failure = 1;
  static const int usage = 2;
  static const int gitMissing = 3;
  static const int vaultMissing = 4;
  static const int busy = 5;
}

Future<void> main(List<String> arguments) async {
  final parser = ArgParser()
    ..addFlag('backup-now', negatable: false, help: 'Сделать бэкап и выйти.')
    ..addFlag('status', negatable: false, help: 'Показать состояние бэкапов.')
    ..addFlag(
      'install-timer',
      negatable: false,
      help: 'Включить ежедневный автобэкап.',
    )
    ..addFlag('uninstall-timer', negatable: false, help: 'Выключить автобэкап.')
    ..addOption('vault', help: 'Путь к хранилищу Obsidian.', valueHelp: 'путь')
    ..addOption(
      'executable',
      help: 'Путь к этому бинарнику для юнита systemd (по умолчанию текущий).',
      valueHelp: 'путь',
    )
    ..addFlag('verbose', abbr: 'v', negatable: false, help: 'Подробный вывод.')
    ..addFlag(
      'help',
      abbr: 'h',
      negatable: false,
      help: 'Показать эту справку.',
    );

  final ArgResults options;
  try {
    options = parser.parse(arguments);
  } on FormatException catch (error) {
    stderr.writeln('Ошибка в аргументах: ${error.message}\n');
    stderr.writeln(parser.usage);
    exit(ExitCodes.usage);
  }

  if (options['help'] as bool || arguments.isEmpty) {
    stdout.writeln('VaultKeeper — бэкап хранилища Obsidian через git.\n');
    stdout.writeln(parser.usage);
    exit(options['help'] as bool ? ExitCodes.success : ExitCodes.usage);
  }

  exit(await _run(options, parser));
}

Future<int> _run(ArgResults options, ArgParser parser) async {
  final paths = AppPaths.resolve();
  await paths.ensureDirectories();

  final logger = await AppLogger.attach(
    logsDir: paths.logsDir,
    source: 'cli',
    alsoStdout: options['verbose'] as bool,
  );

  try {
    final store = ConfigStore(paths.configFile);
    final config = await store.load();

    final vaultPath = (options['vault'] as String?) ?? config.vaultPath;

    if (options['install-timer'] as bool) {
      return await _installTimer(options, paths, vaultPath);
    }
    if (options['uninstall-timer'] as bool) {
      return await _uninstallTimer(paths);
    }

    if (vaultPath == null || vaultPath.isEmpty) {
      stderr.writeln(
        'Не указан путь к хранилищу. Задайте его в настройках приложения '
        'или передайте --vault=<путь>.',
      );
      return ExitCodes.usage;
    }

    if (options['status'] as bool) {
      return await _showStatus(paths, config, vaultPath);
    }
    if (options['backup-now'] as bool) {
      return await _runBackup(paths, store, config, vaultPath);
    }

    stderr.writeln('Нечего делать. Укажите действие.\n');
    stderr.writeln(parser.usage);
    return ExitCodes.usage;
  } on GitNotInstalledException catch (error) {
    stderr.writeln(error.userMessage);
    return ExitCodes.gitMissing;
  } on VaultNotFoundException catch (error) {
    stderr.writeln(error.userMessage);
    return ExitCodes.vaultMissing;
  } on RepositoryBusyException catch (error) {
    stderr.writeln(error.userMessage);
    return ExitCodes.busy;
  } on GitException catch (error) {
    stderr.writeln(error.userMessage);
    return ExitCodes.failure;
  } on SystemdUnavailableException catch (error) {
    stderr.writeln(error.userMessage);
    return ExitCodes.failure;
  } finally {
    await logger.detach();
  }
}

Future<int> _runBackup(
  AppPaths paths,
  ConfigStore store,
  AppConfig config,
  String vaultPath,
) async {
  await checkGitInstallation();

  final service = BackupService(
    vaultPath: vaultPath,
    paths: paths.withReposRoot(config.backupRootOverride),
    userExclusions: config.exclusionPatterns,
  );

  final result = await service.runBackup();

  switch (result.status) {
    case BackupStatus.alreadyRunning:
      stdout.writeln('Бэкап уже выполняется другим процессом — пропускаю.');
      return ExitCodes.busy;
    case BackupStatus.unchanged:
      stdout.writeln('Изменений с прошлого бэкапа нет — коммит не создан.');
    case BackupStatus.committed:
      stdout.writeln('Бэкап создан: ${result.commitSha!.substring(0, 10)}');
  }

  for (final warning in result.warnings) {
    stderr.writeln('Предупреждение: $warning');
  }

  await store.save(config.copyWith(lastBackupAt: DateTime.now()));

  // Досчитываем статистику здесь же: иначе она копилась бы до следующего
  // открытия приложения, и первый же запуск встречал бы пользователя долгой
  // индексацией.
  final database = VaultKeeperDatabase.open(paths.databaseFile);
  try {
    await StatsRepository(
      database: database,
      repository: service.repository,
      vaultId: service.vaultId,
    ).synchronize();
  } finally {
    await database.close();
  }

  return ExitCodes.success;
}

Future<int> _showStatus(
  AppPaths paths,
  AppConfig config,
  String vaultPath,
) async {
  final installation = await checkGitInstallation();
  final service = BackupService(
    vaultPath: vaultPath,
    paths: paths.withReposRoot(config.backupRootOverride),
    userExclusions: config.exclusionPatterns,
  );

  stdout.writeln('Хранилище:      $vaultPath');
  stdout.writeln('git:            ${installation.versionString}');

  if (!service.repository.isInitialized) {
    stdout.writeln('Бэкапы:         ещё не настроены');
    return ExitCodes.success;
  }

  final commits = await service.repository.listCommits(limit: 1);
  final size = await service.repository.repositorySizeBytes();

  stdout.writeln('Репозиторий:    ${paths.gitDir(service.vaultId)}');
  stdout.writeln('Размер:         ${formatBytes(size)}');
  stdout.writeln(
    'Последний:      ${commits.isEmpty ? 'коммитов ещё нет' : commits.single.subject}',
  );
  stdout.writeln(
    'Изменения:      '
    '${await service.repository.hasUncommittedChanges() ? 'есть несохранённые' : 'нет'}',
  );

  final timer = await SystemdInstaller(
    unitDirectory: _systemdUnitDirectory(paths),
    executablePath: Platform.resolvedExecutable,
    vaultPath: vaultPath,
  ).status();
  stdout.writeln(
    'Автобэкап:      ${timer.isWorking ? 'включён' : 'выключен'}'
    '${timer.nextRun == null ? '' : ', следующий запуск ${timer.nextRun}'}',
  );

  return ExitCodes.success;
}

Future<int> _installTimer(
  ArgResults options,
  AppPaths paths,
  String? vaultPath,
) async {
  if (vaultPath == null || vaultPath.isEmpty) {
    stderr.writeln('Для автобэкапа нужен путь к хранилищу: --vault=<путь>.');
    return ExitCodes.usage;
  }

  await SystemdInstaller(
    unitDirectory: _systemdUnitDirectory(paths),
    executablePath:
        (options['executable'] as String?) ?? Platform.resolvedExecutable,
    vaultPath: vaultPath,
  ).install();

  stdout.writeln('Автобэкап включён: $kTimerUnit');
  return ExitCodes.success;
}

Future<int> _uninstallTimer(AppPaths paths) async {
  await SystemdInstaller(
    unitDirectory: _systemdUnitDirectory(paths),
    executablePath: Platform.resolvedExecutable,
    vaultPath: '',
  ).uninstall();

  stdout.writeln('Автобэкап выключен.');
  return ExitCodes.success;
}

/// `~/.config/systemd/user` — рядом с конфигом приложения, но в каталоге systemd.
String _systemdUnitDirectory(AppPaths paths) {
  final configRoot = Directory(paths.configHome).parent.path;
  return '$configRoot/systemd/user';
}
