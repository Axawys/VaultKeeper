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
import 'day_screen.dart';
import 'restore_dialog.dart';

/// История бэкапов в виде календаря.
///
/// Календарь честнее списка: он показывает не только дни с бэкапами, но и
/// пропуски между ними — сразу видно, что автобэкап неделю не срабатывал.
class TimelineScreen extends ConsumerWidget {
  const TimelineScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vault = ref.watch(vaultContextProvider);
    if (vault == null) {
      return const EmptyState(
        icon: Icons.calendar_month_outlined,
        title: 'Хранилище не выбрано',
        message: 'История появится после того, как будет сделан первый бэкап.',
      );
    }

    final commits = ref.watch(commitsProvider);

    return commits.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, stack) => ErrorView(
        message: 'Не удалось прочитать историю бэкапов.',
        details: '$error',
        onRetry: () => ref.invalidate(commitsProvider),
      ),
      data: (list) {
        if (list.isEmpty) {
          return const EmptyState(
            icon: Icons.calendar_month_outlined,
            title: 'Бэкапов пока нет',
            message:
                'Сделайте первый бэкап на экране «Обзор» — он появится здесь.',
          );
        }
        return _CalendarBody(commits: list);
      },
    );
  }
}

class _CalendarBody extends StatefulWidget {
  const _CalendarBody({required this.commits});

  /// История, новые коммиты первыми.
  final List<BackupCommit> commits;

  @override
  State<_CalendarBody> createState() => _CalendarBodyState();
}

class _CalendarBodyState extends State<_CalendarBody> {
  late DateTime _month;
  late DateTime _selectedDay;

  /// Бэкапы по календарным дням.
  late Map<String, List<BackupCommit>> _byDay;

  @override
  void initState() {
    super.initState();
    _rebuildIndex();
    // Открываемся на последнем бэкапе: он интересует чаще всего.
    final latest = widget.commits.first.timestamp;
    _month = DateTime(latest.year, latest.month);
    _selectedDay = dateOnly(latest);
  }

  @override
  void didUpdateWidget(_CalendarBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.commits != widget.commits) {
      _rebuildIndex();
    }
  }

  void _rebuildIndex() {
    _byDay = <String, List<BackupCommit>>{};
    for (final commit in widget.commits) {
      _byDay
          .putIfAbsent(dayKey(commit.timestamp), () => <BackupCommit>[])
          .add(commit);
    }
  }

  List<BackupCommit> _commitsOn(DateTime day) =>
      _byDay[dayKey(day)] ?? const <BackupCommit>[];

  void _shiftMonth(int months) {
    setState(() => _month = DateTime(_month.year, _month.month + months));
  }

  void _goToLatest() {
    final latest = widget.commits.first.timestamp;
    setState(() {
      _month = DateTime(latest.year, latest.month);
      _selectedDay = dateOnly(latest);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selected = _commitsOn(_selectedDay);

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
                  Text('История', style: theme.textTheme.headlineSmall),
                  const SizedBox(height: 4),
                  Text(
                    '${backupsCount(widget.commits.length)} за '
                    '${_daysWithBackups()} ${plural(_daysWithBackups(), 'день', 'дня', 'дней')}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            TextButton.icon(
              onPressed: _goToLatest,
              icon: const Icon(Icons.today_outlined),
              label: const Text('К последнему'),
            ),
          ],
        ),
        const SizedBox(height: 16),

        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: <Widget>[
                _MonthHeader(
                  month: _month,
                  onPrevious: () => _shiftMonth(-1),
                  onNext: () => _shiftMonth(1),
                ),
                const SizedBox(height: 12),
                _MonthGrid(
                  month: _month,
                  selectedDay: _selectedDay,
                  commitsOn: _commitsOn,
                  onSelect: (day) => setState(() => _selectedDay = day),
                ),
                const SizedBox(height: 12),
                const _Legend(),
              ],
            ),
          ),
        ),

        const SizedBox(height: 24),
        SectionHeader(
          selected.isEmpty
              ? 'Бэкапов в этот день не было'
              : '${formatDate(_selectedDay)} — ${backupsCount(selected.length)}',
        ),
        if (selected.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Text(
                'Выберите в календаре день, отмеченный точкой.',
                style: theme.textTheme.bodyMedium,
              ),
            ),
          )
        else
          Card(
            child: Column(
              children: <Widget>[
                for (final commit in selected)
                  _CommitRow(
                    commit: commit,
                    isLatest: commit.sha == widget.commits.first.sha,
                  ),
              ],
            ),
          ),
      ],
    );
  }

  int _daysWithBackups() => _byDay.length;
}

class _MonthHeader extends StatelessWidget {
  const _MonthHeader({
    required this.month,
    required this.onPrevious,
    required this.onNext,
  });

  final DateTime month;
  final VoidCallback onPrevious;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        IconButton(
          onPressed: onPrevious,
          icon: const Icon(Icons.chevron_left),
          tooltip: 'Предыдущий месяц',
        ),
        Expanded(
          child: Text(
            formatMonth(month),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        IconButton(
          onPressed: onNext,
          icon: const Icon(Icons.chevron_right),
          tooltip: 'Следующий месяц',
        ),
      ],
    );
  }
}

/// Сетка месяца: недели по строкам, понедельник первым.
class _MonthGrid extends StatelessWidget {
  const _MonthGrid({
    required this.month,
    required this.selectedDay,
    required this.commitsOn,
    required this.onSelect,
  });

  final DateTime month;
  final DateTime selectedDay;
  final List<BackupCommit> Function(DateTime day) commitsOn;
  final void Function(DateTime day) onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final today = dateOnly(DateTime.now());

    final firstDay = DateTime(month.year, month.month);
    // DateTime.weekday: понедельник = 1, поэтому пустых клеток ровно на одну
    // меньше номера дня недели.
    final leadingBlanks = firstDay.weekday - 1;
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    final cells = leadingBlanks + daysInMonth;
    final rows = (cells / 7).ceil();

    return Column(
      children: <Widget>[
        Row(
          children: <Widget>[
            for (final label in weekdayLabels)
              Expanded(
                child: Center(
                  child: Text(
                    label,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        for (var row = 0; row < rows; row++)
          Row(
            children: <Widget>[
              for (var column = 0; column < 7; column++)
                Expanded(
                  child: Builder(
                    builder: (context) {
                      final index = row * 7 + column - leadingBlanks;
                      if (index < 0 || index >= daysInMonth) {
                        return const SizedBox(height: 48);
                      }
                      final day = DateTime(month.year, month.month, index + 1);
                      final commits = commitsOn(day);

                      return _DayCell(
                        day: day,
                        commits: commits,
                        isToday: day == today,
                        isSelected: day == selectedDay,
                        isFuture: day.isAfter(today),
                        onTap: () => onSelect(day),
                      );
                    },
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

/// Одна клетка календаря.
class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.day,
    required this.commits,
    required this.isToday,
    required this.isSelected,
    required this.isFuture,
    required this.onTap,
  });

  final DateTime day;
  final List<BackupCommit> commits;
  final bool isToday;
  final bool isSelected;
  final bool isFuture;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasBackup = commits.isNotEmpty;
    final hasRescue = commits.any((commit) => commit.isRescue);

    final Color background;
    final Color foreground;
    if (isSelected) {
      background = theme.colorScheme.primary;
      foreground = theme.colorScheme.onPrimary;
    } else if (hasBackup) {
      background = theme.colorScheme.primaryContainer;
      foreground = theme.colorScheme.onPrimaryContainer;
    } else {
      background = Colors.transparent;
      foreground = isFuture
          ? theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.4)
          : theme.colorScheme.onSurfaceVariant;
    }

    return Padding(
      padding: const EdgeInsets.all(2),
      child: SizedBox(
        height: 48,
        child: Tooltip(
          message: hasBackup
              ? '${formatDate(day)}: ${backupsCount(commits.length)}'
              : formatDate(day),
          waitDuration: const Duration(milliseconds: 600),
          child: Material(
            color: background,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: isToday && !isSelected
                  ? BorderSide(color: theme.colorScheme.primary, width: 1.5)
                  : BorderSide.none,
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: onTap,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Text(
                    '${day.day}',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: foreground,
                      fontWeight: hasBackup ? FontWeight.w600 : null,
                    ),
                  ),
                  const SizedBox(height: 3),
                  // Точка — признак бэкапа; вторая точка означает, что в этот
                  // день был спасательный коммит перед откатом.
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      if (hasBackup)
                        _Dot(
                          color: isSelected
                              ? theme.colorScheme.onPrimary
                              : theme.colorScheme.primary,
                        ),
                      if (hasRescue) ...<Widget>[
                        const SizedBox(width: 3),
                        _Dot(
                          color: isSelected
                              ? theme.colorScheme.onPrimary
                              : theme.colorScheme.tertiary,
                        ),
                      ],
                      if (!hasBackup) const SizedBox(height: 5),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 5,
      height: 5,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        _Dot(color: theme.colorScheme.primary),
        const SizedBox(width: 6),
        Text(
          'бэкап',
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: 20),
        _Dot(color: theme.colorScheme.tertiary),
        const SizedBox(width: 6),
        Text(
          'спасательный коммит',
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

/// Один бэкап выбранного дня.
class _CommitRow extends ConsumerWidget {
  const _CommitRow({required this.commit, required this.isLatest});

  final BackupCommit commit;
  final bool isLatest;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
      leading: CircleAvatar(
        backgroundColor: commit.isRescue
            ? theme.colorScheme.tertiaryContainer
            : theme.colorScheme.surfaceContainerHighest,
        child: Icon(
          commit.isRescue
              ? Icons.health_and_safety_outlined
              : Icons.backup_outlined,
          size: 20,
          color: commit.isRescue
              ? theme.colorScheme.onTertiaryContainer
              : theme.colorScheme.onSurfaceVariant,
        ),
      ),
      title: Row(
        children: <Widget>[
          Text(commit.subject),
          const SizedBox(width: 8),
          if (isLatest)
            Chip(
              label: const Text('текущее'),
              labelStyle: theme.textTheme.labelSmall,
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
            ),
          if (commit.isRescue)
            Chip(
              label: const Text('спасательный'),
              labelStyle: theme.textTheme.labelSmall,
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
            ),
        ],
      ),
      subtitle: Text(formatRelativeDay(commit.timestamp)),
      trailing: Wrap(
        spacing: 8,
        children: <Widget>[
          OutlinedButton.icon(
            onPressed: () => showRestoreDialog(context, ref, commit),
            icon: const Icon(Icons.settings_backup_restore, size: 18),
            label: const Text('Откатиться'),
          ),
          FilledButton.tonalIcon(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (context) => DayScreen(commitSha: commit.sha),
              ),
            ),
            icon: const Icon(Icons.chevron_right, size: 18),
            label: const Text('Изменения'),
          ),
        ],
      ),
    );
  }
}
