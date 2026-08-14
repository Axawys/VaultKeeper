// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'dart:async';
import 'dart:isolate';

import '../git/backup_repo.dart';
import '../stats/stats_collector.dart';

/// Посчитанные метрики одного коммита с его местом в очереди.
class ComputedCommitStats {
  const ComputedCommitStats({required this.index, required this.stats});

  final int index;
  final CommitStats stats;
}

/// Считает метрики коммитов в отдельном изоляте.
///
/// В изолят вынесен именно этот участок: разбор markdown — единственная
/// по-настоящему процессорная работа в приложении, а на первой индексации она
/// идёт по всей истории сразу и без изолята подвесила бы интерфейс.
///
/// Результаты приходят по одному, по мере готовности, и вызывающий код
/// подтверждает каждый: иначе изолят убежал бы вперёд и держал в памяти
/// метрики всей истории, пока основной изолят пишет их в базу.
///
/// Прекратить работу можно, перестав слушать поток, — изолят будет убит.
Stream<ComputedCommitStats> computeStatsInIsolate({
  required String gitDir,
  required String vaultPath,
  required List<String> commitShas,
}) async* {
  if (commitShas.isEmpty) {
    return;
  }

  final incoming = ReceivePort();
  final isolate = await Isolate.spawn(
    _computeStats,
    _StatsRequest(
      responsePort: incoming.sendPort,
      gitDir: gitDir,
      vaultPath: vaultPath,
      commitShas: commitShas,
    ),
    onError: incoming.sendPort,
    onExit: incoming.sendPort,
    debugName: 'vaultkeeper-stats',
  );

  SendPort? acknowledge;
  try {
    await for (final message in incoming) {
      switch (message) {
        case final SendPort port:
          acknowledge = port;
        case final ComputedCommitStats stats:
          yield stats;
          acknowledge?.send(null);
        case final _StatsFailure failure:
          throw StateError(
            'Не удалось посчитать статистику: ${failure.message}',
          );
        case null:
          // Изолят завершился штатно.
          return;
        case final List<Object?> error:
          // Необработанное исключение изолята: [сообщение, стек].
          throw StateError('Сбой изолята статистики: ${error.firstOrNull}');
      }
    }
  } finally {
    incoming.close();
    isolate.kill(priority: Isolate.immediate);
  }
}

class _StatsRequest {
  const _StatsRequest({
    required this.responsePort,
    required this.gitDir,
    required this.vaultPath,
    required this.commitShas,
  });

  final SendPort responsePort;
  final String gitDir;
  final String vaultPath;
  final List<String> commitShas;
}

class _StatsFailure {
  const _StatsFailure(this.message);

  final String message;
}

Future<void> _computeStats(_StatsRequest request) async {
  final acknowledgements = ReceivePort();
  Completer<void>? awaitingAck;
  acknowledgements.listen((_) => awaitingAck?.complete());
  request.responsePort.send(acknowledgements.sendPort);

  final collector = StatsCollector(
    BackupRepository(
      gitDir: request.gitDir,
      vaultPath: request.vaultPath,
      // Считаем по истории, а не по рабочему каталогу: файл исключений тут не
      // используется, но конструктору нужен путь.
      excludesFilePath: '',
    ),
  );

  try {
    for (var index = 0; index < request.commitShas.length; index++) {
      final stats = await collector.collect(request.commitShas[index]);

      awaitingAck = Completer<void>();
      request.responsePort.send(
        ComputedCommitStats(index: index, stats: stats),
      );
      await awaitingAck.future;
    }
  } on Object catch (error) {
    request.responsePort.send(_StatsFailure('$error'));
  } finally {
    acknowledgements.close();
  }
}
