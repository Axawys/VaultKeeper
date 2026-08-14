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
import '../../app/providers.dart';
import '../../core/git/backup_repo.dart';
import '../shared/widgets.dart';
import 'diff_view.dart';
import 'restore_dialog.dart';

/// Изменения за день: слева список файлов, справа построчное сравнение.
class DayScreen extends ConsumerWidget {
  const DayScreen({required this.commitSha, super.key});

  final String commitSha;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final details = ref.watch(dayDetailsProvider(commitSha));

    return Scaffold(
      appBar: AppBar(
        title: Text(
          details.value == null
              ? 'Изменения'
              : formatDate(details.value!.commit.timestamp),
        ),
        actions: <Widget>[
          if (details.value != null)
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: OutlinedButton.icon(
                onPressed: () =>
                    showRestoreDialog(context, ref, details.value!.commit),
                icon: const Icon(Icons.settings_backup_restore, size: 18),
                label: const Text('Откатиться на этот день'),
              ),
            ),
        ],
      ),
      body: details.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stack) => ErrorView(
          message: 'Не удалось прочитать изменения за этот день.',
          details: '$error',
          onRetry: () => ref.invalidate(dayDetailsProvider(commitSha)),
        ),
        data: (data) => _DayBody(data: data),
      ),
    );
  }
}

class _DayBody extends StatefulWidget {
  const _DayBody({required this.data});

  final DayDetails data;

  @override
  State<_DayBody> createState() => _DayBodyState();
}

class _DayBodyState extends State<_DayBody> {
  String? _selectedPath;

  @override
  void initState() {
    super.initState();
    // Сразу открываем первый изменившийся файл: пустая правая панель при
    // непустом списке слева выглядит как будто что-то не загрузилось.
    _selectedPath = widget.data.changes.isEmpty
        ? null
        : widget.data.changes.first.path;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final data = widget.data;

    if (data.changes.isEmpty) {
      return Column(
        children: <Widget>[
          _Summary(data: data),
          const Expanded(
            child: EmptyState(
              icon: Icons.done_all,
              title: 'Изменений нет',
              message:
                  'В этот день содержимое хранилища не отличается от '
                  'предыдущего бэкапа.',
            ),
          ),
        ],
      );
    }

    return Column(
      children: <Widget>[
        _Summary(data: data),
        const Divider(height: 1),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              SizedBox(
                width: 340,
                child: _FileList(
                  changes: data.changes,
                  selectedPath: _selectedPath,
                  onSelect: (path) => setState(() => _selectedPath = path),
                ),
              ),
              VerticalDivider(
                width: 1,
                color: theme.colorScheme.outlineVariant,
              ),
              Expanded(
                child: _selectedPath == null
                    ? const SizedBox.shrink()
                    : _DiffPane(
                        commitSha: data.commit.sha,
                        change: data.changes.firstWhere(
                          (change) => change.path == _selectedPath,
                        ),
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Шапка: дата, с чем сравнивается и дельты за день.
class _Summary extends StatelessWidget {
  const _Summary({required this.data});

  final DayDetails data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  formatDateTime(data.commit.timestamp),
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  data.previous == null
                      ? 'Первый бэкап — сравнивать не с чем, показано всё содержимое.'
                      : 'По сравнению с ${formatDate(data.previous!.timestamp)}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (data.metric != null) ...<Widget>[
            _Delta(
              label: 'слов',
              value: data.wordDelta,
              format: formatDelta,
              show: data.previousMetric != null,
            ),
            const SizedBox(width: 24),
            _Delta(
              label: 'вес',
              value: data.byteDelta,
              format: formatSizeDelta,
              show: data.previousMetric != null,
            ),
            const SizedBox(width: 24),
            _Delta(
              label: 'файлов',
              value: data.fileDelta,
              format: formatDelta,
              show: data.previousMetric != null,
            ),
          ],
        ],
      ),
    );
  }
}

class _Delta extends StatelessWidget {
  const _Delta({
    required this.label,
    required this.value,
    required this.format,
    required this.show,
  });

  final String label;
  final int value;
  final String Function(int value) format;
  final bool show;

  @override
  Widget build(BuildContext context) {
    if (!show) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final color = value == 0
        ? theme.colorScheme.onSurfaceVariant
        : value > 0
        ? theme.colorScheme.primary
        : theme.colorScheme.error;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: <Widget>[
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          format(value),
          style: theme.textTheme.titleSmall?.copyWith(color: color),
        ),
      ],
    );
  }
}

/// Список изменившихся файлов.
class _FileList extends StatelessWidget {
  const _FileList({
    required this.changes,
    required this.selectedPath,
    required this.onSelect,
  });

  final List<FileChange> changes;
  final String? selectedPath;
  final void Function(String path) onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: changes.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Text(
              'Изменённые файлы: ${changes.length}',
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          );
        }

        final change = changes[index - 1];
        final selected = change.path == selectedPath;
        final (IconData icon, Color color, String tooltip) = _visualFor(
          context,
          change.kind,
        );

        return Material(
          color: selected
              ? theme.colorScheme.secondaryContainer
              : Colors.transparent,
          child: InkWell(
            onTap: () => onSelect(change.path),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: <Widget>[
                  Tooltip(
                    message: tooltip,
                    child: Icon(icon, size: 16, color: color),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          _fileName(change.path),
                          style: theme.textTheme.bodyMedium,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (_directory(change.path).isNotEmpty)
                          Text(
                            _directory(change.path),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  static String _fileName(String path) => path.split('/').last;

  static String _directory(String path) {
    final index = path.lastIndexOf('/');
    return index <= 0 ? '' : path.substring(0, index);
  }

  static (IconData, Color, String) _visualFor(
    BuildContext context,
    FileChangeKind kind,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return switch (kind) {
      FileChangeKind.added => (
        Icons.add_circle_outline,
        DiffColors.added,
        'добавлен',
      ),
      FileChangeKind.deleted => (
        Icons.remove_circle_outline,
        DiffColors.removed,
        'удалён',
      ),
      FileChangeKind.renamed => (
        Icons.drive_file_move_outline,
        scheme.tertiary,
        'переименован',
      ),
      FileChangeKind.copied => (
        Icons.copy_outlined,
        scheme.tertiary,
        'скопирован',
      ),
      FileChangeKind.typeChanged => (
        Icons.swap_horiz,
        scheme.tertiary,
        'изменён тип',
      ),
      FileChangeKind.modified || FileChangeKind.unknown => (
        Icons.edit_outlined,
        scheme.onSurfaceVariant,
        'изменён',
      ),
    };
  }
}

/// Правая панель: заголовок файла и его построчное сравнение.
class _DiffPane extends ConsumerWidget {
  const _DiffPane({required this.commitSha, required this.change});

  final String commitSha;
  final FileChange change;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final diff = ref.watch(
      fileDiffProvider((sha: commitSha, path: change.path)),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          color: theme.colorScheme.surfaceContainerLow,
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    SelectableText(
                      change.path,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontFamily: 'monospace',
                      ),
                      maxLines: 1,
                    ),
                    if (change.previousPath != null)
                      Text(
                        'был: ${change.previousPath}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              diff.when(
                loading: () => const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                error: (error, stack) => const SizedBox.shrink(),
                data: (data) => Row(
                  children: <Widget>[
                    if (data.modifiedLines > 0) ...<Widget>[
                      _LineCount(
                        text: '±${data.modifiedLines}',
                        color: DiffColors.modified,
                      ),
                      const SizedBox(width: 8),
                    ],
                    if (data.addedLines > 0)
                      _LineCount(
                        text: '+${data.addedLines}',
                        color: DiffColors.added,
                      ),
                    if (data.removedLines > 0) ...<Widget>[
                      const SizedBox(width: 8),
                      _LineCount(
                        text: '−${data.removedLines}',
                        color: DiffColors.removed,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        Expanded(
          // DiffView прокручивается сам и переносит длинные строки. Обёртка
          // из вложенных прокруток давала строкам бесконечную ширину, и
          // содержимое просто не отрисовывалось.
          child: diff.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, stack) => ErrorView(
              message: 'Не удалось построить сравнение файла.',
              details: '$error',
            ),
            data: (data) => DiffView(diff: data),
          ),
        ),
      ],
    );
  }
}

class _LineCount extends StatelessWidget {
  const _LineCount({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: Theme.of(context).textTheme.labelLarge?.copyWith(
        color: color,
        fontFamily: 'monospace',
        fontWeight: FontWeight.w600,
      ),
    );
  }
}
