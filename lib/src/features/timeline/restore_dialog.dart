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
import '../../core/backup/restore_service.dart';
import '../../core/git/backup_repo.dart';
import '../shared/widgets.dart';

/// Показывает подтверждение отката и выполняет его при согласии.
///
/// Откат разрушителен для рабочей папки, поэтому пользователь видит точный
/// список того, что изменится, ещё до того, как что-либо произойдёт.
Future<void> showRestoreDialog(
  BuildContext context,
  WidgetRef ref,
  BackupCommit commit,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => _RestoreDialog(commit: commit),
  );

  if (confirmed != true || !context.mounted) {
    return;
  }

  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context);
  final message = await ref
      .read(operationsProvider.notifier)
      .restore(commit.sha);

  if (!context.mounted) {
    return;
  }
  messenger.showSnackBar(
    SnackBar(
      content: Text(message.text),
      duration: const Duration(seconds: 8),
      backgroundColor: message.isError
          ? Theme.of(context).colorScheme.errorContainer
          : null,
    ),
  );
  if (!message.isError && navigator.canPop()) {
    navigator.pop();
  }
}

class _RestoreDialog extends ConsumerWidget {
  const _RestoreDialog({required this.commit});

  final BackupCommit commit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final preview = ref.watch(restorePreviewProvider(commit.sha));

    return AlertDialog(
      icon: Icon(Icons.warning_amber_outlined, color: theme.colorScheme.error),
      title: const Text('Откатить хранилище?'),
      // Ширина именно жёсткая, а не «не больше 560». AlertDialog оборачивает
      // содержимое в IntrinsicWidth, а тот спрашивает ширину у всего дерева
      // внутри — включая ленивый список файлов, который такой вопрос не
      // переживает: посчитать её он может, только построив все элементы, ради
      // отказа от чего список и ленивый. Заданная ширина обрывает опрос на
      // этом месте, и до списка он не доходит.
      content: SizedBox(
        width: 520,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 460),
          child: preview.when(
            loading: () => const SizedBox(
              height: 120,
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (error, stack) => ErrorView(
              message: 'Не удалось посчитать, что изменится.',
              details: '$error',
            ),
            data: (data) => _PreviewBody(commit: commit, preview: data),
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Отмена'),
        ),
        FilledButton(
          onPressed: preview.hasValue && !preview.requireValue.isEmpty
              ? () => Navigator.of(context).pop(true)
              : null,
          style: FilledButton.styleFrom(
            backgroundColor: theme.colorScheme.error,
            foregroundColor: theme.colorScheme.onError,
          ),
          child: const Text('Откатиться'),
        ),
      ],
    );
  }
}

class _PreviewBody extends StatefulWidget {
  const _PreviewBody({required this.commit, required this.preview});

  final BackupCommit commit;
  final RestorePreview preview;

  @override
  State<_PreviewBody> createState() => _PreviewBodyState();
}

class _PreviewBodyState extends State<_PreviewBody> {
  // Полосе прокрутки нужен тот же контроллер, что и списку: своего у неё нет,
  // а PrimaryScrollController на Linux к спискам не подключается.
  final ScrollController _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final commit = widget.commit;
    final preview = widget.preview;

    if (preview.isEmpty) {
      return Text(
        'Содержимое хранилища уже совпадает с состоянием на '
        '${formatDate(commit.timestamp)} — откатывать нечего.',
        style: theme.textTheme.bodyMedium,
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          'Рабочая папка будет приведена к состоянию на '
          '${formatDate(commit.timestamp)}.',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 16),
        _CountRow(
          icon: Icons.remove_circle_outline,
          color: theme.colorScheme.error,
          text: 'Будет удалено: ${filesCount(preview.filesToDelete)}',
          visible: preview.filesToDelete > 0,
        ),
        _CountRow(
          icon: Icons.add_circle_outline,
          color: theme.colorScheme.primary,
          text: 'Будет восстановлено: ${filesCount(preview.filesToRestore)}',
          visible: preview.filesToRestore > 0,
        ),
        _CountRow(
          icon: Icons.edit_outlined,
          color: theme.colorScheme.onSurfaceVariant,
          text: 'Будет изменено: ${filesCount(preview.filesToModify)}',
          visible: preview.filesToModify > 0,
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: theme.colorScheme.secondaryContainer,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(
                Icons.shield_outlined,
                size: 20,
                color: theme.colorScheme.onSecondaryContainer,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  preview.hasUncommittedChanges
                      ? 'Сейчас есть несохранённые изменения — перед откатом они будут '
                            'сохранены отдельным коммитом, ничего не потеряется. '
                            'История бэкапов не переписывается.'
                      : 'История бэкапов не переписывается: вернуться на сегодняшнее '
                            'состояние можно будет в любой момент.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSecondaryContainer,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Text('Затронутые файлы', style: theme.textTheme.labelLarge),
        const SizedBox(height: 8),
        Flexible(
          child: Container(
            decoration: BoxDecoration(
              border: Border.all(color: theme.colorScheme.outlineVariant),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Scrollbar(
              controller: _controller,
              child: ListView.builder(
                controller: _controller,
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(vertical: 4),
                itemCount: preview.changes.length,
                itemBuilder: (context, index) {
                  final change = preview.changes[index];
                  final (IconData icon, Color color) = switch (change.kind) {
                    FileChangeKind.deleted => (
                      Icons.remove_circle_outline,
                      theme.colorScheme.error,
                    ),
                    FileChangeKind.added => (
                      Icons.add_circle_outline,
                      theme.colorScheme.primary,
                    ),
                    _ => (
                      Icons.edit_outlined,
                      theme.colorScheme.onSurfaceVariant,
                    ),
                  };

                  return Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                    child: Row(
                      children: <Widget>[
                        Icon(icon, size: 16, color: color),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            change.path,
                            style: theme.textTheme.bodySmall,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CountRow extends StatelessWidget {
  const _CountRow({
    required this.icon,
    required this.color,
    required this.text,
    required this.visible,
  });

  final IconData icon;
  final Color color;
  final String text;
  final bool visible;

  @override
  Widget build(BuildContext context) {
    if (!visible) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Text(text, style: Theme.of(context).textTheme.bodyMedium),
        ],
      ),
    );
  }
}
