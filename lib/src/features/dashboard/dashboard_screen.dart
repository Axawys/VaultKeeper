// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/formatting.dart';
import '../../app/operations.dart';
import '../../app/providers.dart';
import '../../core/stats/stats_repository.dart';
import '../shared/widgets.dart';

/// Главный экран: состояние бэкапов и кнопка «Сделать бэкап сейчас».
class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({required this.onOpenSettings, super.key});

  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vault = ref.watch(vaultContextProvider);
    if (vault == null) {
      return EmptyState(
        icon: Icons.folder_off_outlined,
        title: 'Хранилище не выбрано',
        message:
            'Укажите папку хранилища Obsidian — после этого VaultKeeper начнёт '
            'делать ежедневные бэкапы и собирать статистику.',
        action: FilledButton.icon(
          onPressed: onOpenSettings,
          icon: const Icon(Icons.settings_outlined),
          label: const Text('Открыть настройки'),
        ),
      );
    }

    final dashboard = ref.watch(dashboardProvider);

    return dashboard.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, stack) => ErrorView(
        message: switch (error) {
          final Object e when e.toString().contains('не найдена') =>
            'Папка хранилища не найдена: ${vault.vaultPath}',
          _ => 'Не удалось прочитать состояние хранилища.',
        },
        details: '$error',
        onRetry: () => ref.invalidate(dashboardProvider),
      ),
      data: (data) =>
          _DashboardBody(data: data, onOpenSettings: onOpenSettings),
    );
  }
}

class _DashboardBody extends ConsumerWidget {
  const _DashboardBody({required this.data, required this.onOpenSettings});

  final DashboardData data;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final operation = ref.watch(operationsProvider);
    final vault = ref.watch(vaultContextProvider)!;

    final wordDelta =
        (data.latest?.wordCount ?? 0) - (data.weekAgo?.wordCount ?? 0);
    final sizeDelta =
        (data.latest?.totalBytes ?? 0) - (data.weekAgo?.totalBytes ?? 0);

    return ListView(
      padding: const EdgeInsets.all(24),
      children: <Widget>[
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('Обзор', style: theme.textTheme.headlineSmall),
                  const SizedBox(height: 4),
                  Text(
                    vault.vaultPath,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            FilledButton.icon(
              onPressed: operation.busy ? null : () => _runBackup(context, ref),
              icon: operation.busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.backup_outlined),
              label: Text(operation.busy ? 'Работаю…' : 'Сделать бэкап сейчас'),
            ),
          ],
        ),
        if (operation.indexing != null) ...<Widget>[
          const SizedBox(height: 16),
          _IndexingBanner(progress: operation.indexing!),
        ],
        const SizedBox(height: 24),

        if (data.isFirstRun)
          Card(
            color: theme.colorScheme.secondaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.rocket_launch_outlined,
                    color: theme.colorScheme.onSecondaryContainer,
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      'Бэкапов ещё нет. Первый займёт чуть больше времени — '
                      'дальше сохраняются только изменения.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSecondaryContainer,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          )
        else
          _StatusCard(data: data),

        const SizedBox(height: 24),
        const SectionHeader('Хранилище сейчас'),
        _TileGrid(
          children: <Widget>[
            StatTile(
              label: 'Файлов',
              value: formatNumber(data.scan.fileCount),
              icon: Icons.description_outlined,
            ),
            StatTile(
              label: 'Вес хранилища',
              value: formatSize(data.scan.totalBytes),
              delta: data.weekAgo == null
                  ? null
                  : '${formatSizeDelta(sizeDelta)} за неделю',
              deltaIsPositive: sizeDelta == 0 ? null : sizeDelta > 0,
              icon: Icons.folder_outlined,
            ),
            StatTile(
              label: 'Слов в заметках',
              value: formatNumber(data.latest?.wordCount ?? 0),
              delta: data.weekAgo == null
                  ? null
                  : '${formatDelta(wordDelta)} за неделю',
              deltaIsPositive: wordDelta == 0 ? null : wordDelta > 0,
              icon: Icons.text_fields,
            ),
            StatTile(
              label: 'Размер бэкапов',
              value: formatSize(data.repositorySizeBytes),
              delta: '${backupsCount(data.commitCount)} в истории',
              icon: Icons.inventory_2_outlined,
            ),
          ],
        ),

        if (data.scan.hasWarnings) ...<Widget>[
          const SizedBox(height: 24),
          _WarningsCard(data: data),
        ],
      ],
    );
  }

  Future<void> _runBackup(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final message = await ref.read(operationsProvider.notifier).runBackup();
    if (!context.mounted) {
      return;
    }
    messenger.showSnackBar(
      SnackBar(
        content: Text(message.text),
        backgroundColor: message.isError
            ? Theme.of(context).colorScheme.errorContainer
            : null,
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.data});

  final DashboardData data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final last = data.lastBackup!;
    final dirty = data.hasUncommittedChanges;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Row(
          children: <Widget>[
            Icon(
              dirty ? Icons.pending_outlined : Icons.check_circle_outline,
              size: 40,
              color: dirty
                  ? theme.colorScheme.tertiary
                  : theme.colorScheme.primary,
            ),
            const SizedBox(width: 20),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    dirty
                        ? 'Есть изменения, которых нет в бэкапе'
                        : 'Всё сохранено',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Последний бэкап — ${formatRelativeDay(last.timestamp)}, '
                    '${formatDateTime(last.timestamp)}',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WarningsCard extends StatelessWidget {
  const _WarningsCard({required this.data});

  final DashboardData data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scan = data.scan;

    return Card(
      color: theme.colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(Icons.info_outline, color: theme.colorScheme.tertiary),
                const SizedBox(width: 12),
                Text(
                  'Что не попадает в бэкап',
                  style: theme.textTheme.titleSmall,
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (scan.nestedRepositories.isNotEmpty)
              Text(
                'Вложенные git-репозитории (${scan.nestedRepositories.length}): '
                '${scan.nestedRepositories.join(', ')}.\n'
                'У них своя история — бэкапьте их отдельно.',
                style: theme.textTheme.bodyMedium,
              ),
            if (scan.unreadablePaths.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                'Не удалось прочитать ${scan.unreadablePaths.length} путей: '
                '${scan.unreadablePaths.take(3).join(', ')}',
                style: theme.textTheme.bodyMedium,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _IndexingBanner extends StatelessWidget {
  const _IndexingBanner({required this.progress});

  final IndexingProgress progress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final done = progress.done;
    final total = progress.total;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Считаю статистику: $done из $total',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(value: total == 0 ? null : done / total),
          ],
        ),
      ),
    );
  }
}

/// Адаптивная сетка плиток: на узком окне — меньше колонок.
class _TileGrid extends StatelessWidget {
  const _TileGrid({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = switch (constraints.maxWidth) {
          < 560 => 1,
          < 900 => 2,
          _ => 4,
        };
        const spacing = 16.0;
        final width =
            (constraints.maxWidth - spacing * (columns - 1)) / columns;

        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: <Widget>[
            for (final child in children) SizedBox(width: width, child: child),
          ],
        );
      },
    );
  }
}
