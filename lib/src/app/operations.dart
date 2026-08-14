// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/backup/backup_service.dart';
import '../core/backup/restore_service.dart';
import '../core/git/git_exceptions.dart';
import '../core/stats/stats_repository.dart';
import 'formatting.dart';
import 'providers.dart';

/// Результат операции в виде, пригодном для показа пользователю.
class OperationMessage {
  const OperationMessage(this.text, {this.isError = false, this.details});

  final String text;
  final bool isError;

  /// Подробности для раскрывающегося блока (предупреждения, длинные ошибки).
  final String? details;
}

/// Идёт ли сейчас длительная операция и что именно.
class OperationState {
  const OperationState({this.busy = false, this.label, this.indexing});

  final bool busy;
  final String? label;
  final IndexingProgress? indexing;
}

/// Запуск бэкапа, отката и индексации статистики из интерфейса.
///
/// Держит одно состояние занятости на всё приложение: параллельно эти операции
/// всё равно выполняться не могут — их разделяет файловая блокировка.
final NotifierProvider<OperationsController, OperationState>
operationsProvider = NotifierProvider<OperationsController, OperationState>(
  OperationsController.new,
);

class OperationsController extends Notifier<OperationState> {
  @override
  OperationState build() => const OperationState();

  /// Делает бэкап и обновляет всё, что от него зависит.
  Future<OperationMessage> runBackup() async {
    final context = ref.read(vaultContextProvider);
    if (context == null) {
      return const OperationMessage(
        'Сначала укажите папку хранилища.',
        isError: true,
      );
    }

    state = const OperationState(busy: true, label: 'Создаю бэкап…');
    try {
      final result = await context.backupService.runBackup();
      await ref.read(configProvider.notifier).markBackedUp();

      final message = switch (result.status) {
        BackupStatus.committed => OperationMessage(
          'Бэкап создан: ${filesCount(result.scan?.fileCount ?? 0)}.',
          details: result.warnings.isEmpty
              ? null
              : result.warnings.join('\n\n'),
        ),
        BackupStatus.unchanged => const OperationMessage(
          'Изменений с прошлого бэкапа нет — коммит не создан.',
        ),
        BackupStatus.alreadyRunning => const OperationMessage(
          'Бэкап уже выполняется — дождитесь окончания.',
          isError: true,
        ),
      };

      if (result.status == BackupStatus.committed) {
        await _synchronizeStats();
      }
      _invalidateAll();
      return message;
    } on GitException catch (error) {
      return OperationMessage(
        error.userMessage,
        isError: true,
        details: '$error',
      );
    } finally {
      state = const OperationState();
    }
  }

  /// Откатывает хранилище на состояние выбранного коммита.
  Future<OperationMessage> restore(String targetSha) async {
    final context = ref.read(vaultContextProvider);
    if (context == null) {
      return const OperationMessage('Хранилище не настроено.', isError: true);
    }

    state = const OperationState(busy: true, label: 'Откатываю хранилище…');
    try {
      final result = await context.restoreService.restore(targetSha);
      await _synchronizeStats();
      _invalidateAll();

      final rescue = result.madeRescueCommit
          ? ' Состояние до отката сохранено спасательным коммитом.'
          : '';
      return OperationMessage(
        'Хранилище откачено: затронуто ${filesCount(result.affectedFiles)}.$rescue '
        'При следующем бэкапе это состояние будет записано как новое — это нормально.',
      );
    } on GitException catch (error) {
      return OperationMessage(
        error.userMessage,
        isError: true,
        details: '$error',
      );
    } finally {
      state = const OperationState();
    }
  }

  /// Досчитывает статистику по новым коммитам.
  Future<void> synchronizeStats() async {
    state = const OperationState(busy: true, label: 'Считаю статистику…');
    try {
      await _synchronizeStats();
      ref.invalidate(metricsProvider);
    } finally {
      state = const OperationState();
    }
  }

  Future<void> _synchronizeStats() async {
    final context = ref.read(vaultContextProvider);
    if (context == null) {
      return;
    }
    await context.statsRepository.synchronize(
      onProgress: (progress) {
        state = OperationState(
          busy: true,
          label: 'Считаю статистику…',
          indexing: progress,
        );
      },
    );
  }

  void _invalidateAll() {
    ref
      ..invalidate(dashboardProvider)
      ..invalidate(commitsProvider)
      ..invalidate(metricsProvider);
  }
}

/// Превью отката для диалога подтверждения.
final restorePreviewProvider = FutureProvider.family<RestorePreview, String>((
  ref,
  sha,
) async {
  final context = ref.watch(vaultContextProvider);
  if (context == null) {
    throw StateError('Хранилище не настроено');
  }
  return context.restoreService.preview(sha);
});
