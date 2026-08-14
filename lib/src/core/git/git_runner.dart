// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'git_exceptions.dart';

/// Результат выполнения команды git.
class GitResult {
  const GitResult({
    required this.arguments,
    required this.exitCode,
    required this.stdout,
    required this.stderr,
  });

  final List<String> arguments;
  final int exitCode;
  final String stdout;
  final String stderr;

  bool get isSuccess => exitCode == 0;

  /// Строки stdout без завершающего пустого элемента.
  List<String> get stdoutLines => const LineSplitter()
      .convert(stdout)
      .where((line) => line.isNotEmpty)
      .toList();
}

/// Запускает системный `git` с явно заданными `--git-dir` и `--work-tree`.
///
/// Явные флаги принципиальны: они полностью отключают поиск репозитория вверх
/// по дереву каталогов, поэтому команды VaultKeeper физически не могут попасть
/// в git-репозиторий пользователя внутри хранилища.
class GitRunner {
  const GitRunner({
    this.gitDir,
    this.workTree,
    this.executable = 'git',
    this.defaultTimeout = const Duration(minutes: 10),
  });

  final String? gitDir;
  final String? workTree;
  final String executable;
  final Duration defaultTimeout;

  /// Тот же runner, но привязанный к конкретному репозиторию.
  GitRunner forRepository({required String gitDir, required String workTree}) =>
      GitRunner(
        gitDir: gitDir,
        workTree: workTree,
        executable: executable,
        defaultTimeout: defaultTimeout,
      );

  /// Выполняет команду. При ненулевом коде возврата бросает
  /// [GitCommandException], если не задан [allowFailure].
  Future<GitResult> run(
    List<String> arguments, {
    Duration? timeout,
    bool allowFailure = false,
    String? workingDirectory,
  }) async {
    final effectiveTimeout = timeout ?? defaultTimeout;
    final fullArguments = <String>[
      if (gitDir != null) ...<String>['--git-dir', gitDir!],
      if (workTree != null) ...<String>['--work-tree', workTree!],
      ...arguments,
    ];

    final Process process;
    try {
      process = await Process.start(
        executable,
        fullArguments,
        // Пути внутри work tree разрешаются относительно рабочего каталога
        // процесса, поэтому для операций над содержимым он должен быть корнем
        // хранилища.
        workingDirectory: workingDirectory ?? workTree,
        environment: _environment,
        includeParentEnvironment: true,
      );
    } on ProcessException catch (error) {
      if (error.errorCode == 2 || error.message.contains('No such file')) {
        throw const GitNotInstalledException();
      }
      rethrow;
    }

    final stdoutFuture = process.stdout.transform(utf8.decoder).join();
    final stderrFuture = process.stderr.transform(utf8.decoder).join();
    await process.stdin.close();

    final int exitCode;
    try {
      exitCode = await process.exitCode.timeout(effectiveTimeout);
    } on TimeoutException {
      process.kill(ProcessSignal.sigkill);
      unawaited(stdoutFuture.catchError((_) => ''));
      unawaited(stderrFuture.catchError((_) => ''));
      throw GitTimeoutException(
        arguments: fullArguments,
        timeout: effectiveTimeout,
      );
    }

    final result = GitResult(
      arguments: fullArguments,
      exitCode: exitCode,
      stdout: await stdoutFuture,
      stderr: await stderrFuture,
    );

    if (!result.isSuccess && !allowFailure) {
      throw GitCommandException(
        arguments: fullArguments,
        exitCode: exitCode,
        stderr: result.stderr,
      );
    }
    return result;
  }

  /// Окружение, в котором вывод git предсказуем, а сам он не может зависнуть
  /// в ожидании ввода.
  static const Map<String, String> _environment = <String, String>{
    // Английские и стабильные сообщения об ошибках — их разбирает код.
    'LC_ALL': 'C',
    'LANG': 'C',
    // Никаких интерактивных запросов: бэкап работает без пользователя.
    'GIT_TERMINAL_PROMPT': '0',
    // Пользовательская конфигурация не должна влиять на бэкап: ни глобальный
    // core.excludesFile, ни commit.gpgsign, ни алиасы, ни настройки из
    // /etc/gitconfig. Вся нужная конфигурация лежит в самом бэкап-репозитории.
    'GIT_CONFIG_GLOBAL': '/dev/null',
    'GIT_CONFIG_NOSYSTEM': '1',
    // Чтение состояния не должно ломаться из-за конкурентной блокировки.
    'GIT_OPTIONAL_LOCKS': '0',
  };
}
