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
import '../../core/data/database.dart';
import '../shared/widgets.dart';
import 'charts.dart';

/// Период, за который показываются графики.
enum StatsPeriod {
  week('Неделя', 7),
  month('Месяц', 30),
  year('Год', 365),
  all('Всё время', null);

  const StatsPeriod(this.label, this.days);

  final String label;
  final int? days;
}

final NotifierProvider<StatsPeriodController, StatsPeriod> statsPeriodProvider =
    NotifierProvider<StatsPeriodController, StatsPeriod>(
      StatsPeriodController.new,
    );

class StatsPeriodController extends Notifier<StatsPeriod> {
  @override
  StatsPeriod build() => StatsPeriod.month;

  void select(StatsPeriod value) => state = value;
}

/// Метрики, отфильтрованные выбранным периодом, по одной точке на день.
///
/// Бэкапов за день может быть несколько (ручные плюс автоматический), но на
/// графике день — это одна точка: берётся последнее состояние дня, иначе одна и
/// та же дата повторялась бы на оси несколько раз.
final Provider<List<DailyMetric>> visibleMetricsProvider =
    Provider<List<DailyMetric>>((ref) {
      final all = ref.watch(metricsProvider).value ?? <DailyMetric>[];
      final period = ref.watch(statsPeriodProvider);

      final since = period.days == null
          ? null
          : formatDay(DateTime.now().subtract(Duration(days: period.days!)));

      final lastOfDay = <String, DailyMetric>{};
      for (final metric in all) {
        if (since != null && metric.day.compareTo(since) < 0) {
          continue;
        }
        lastOfDay[metric.day] = metric;
      }

      final days = lastOfDay.keys.toList()..sort();
      return <DailyMetric>[for (final day in days) lastOfDay[day]!];
    });

/// Каталог, выбранный для отдельных графиков.
///
/// `null` — обычный режим: статистика по всему хранилищу. За раз выбирается
/// только один каталог: два набора графиков рядом сравнивать всё равно неудобно,
/// а прокрутка растёт вдвое.
final NotifierProvider<SelectedDirectory, String?> selectedDirectoryProvider =
    NotifierProvider<SelectedDirectory, String?>(SelectedDirectory.new);

class SelectedDirectory extends Notifier<String?> {
  @override
  String? build() => null;

  /// Повторное нажатие по тому же каталогу убирает его графики.
  void toggle(String directory) {
    state = state == directory ? null : directory;
  }

  void clear() => state = null;
}

/// Динамика по каталогам: имя каталога → точки по дням.
final FutureProvider<Map<String, List<DirectorySeriesRow>>>
directorySeriesProvider = FutureProvider<Map<String, List<DirectorySeriesRow>>>(
  (ref) async {
    final context = ref.watch(vaultContextProvider);
    if (context == null) {
      return <String, List<DirectorySeriesRow>>{};
    }

    final rows = await ref
        .watch(databaseProvider)
        .directorySeries(context.vaultId);

    final grouped = <String, List<DirectorySeriesRow>>{};
    for (final row in rows) {
      grouped
          .putIfAbsent(row.metric.directory, () => <DirectorySeriesRow>[])
          .add(row);
    }
    return grouped;
  },
);

/// Каталоги первого уровня — из них строится список переключателей.
///
/// Файлы, лежащие в корне хранилища, каталогом не являются и в список не
/// попадают.
final Provider<List<String>> knownDirectoriesProvider = Provider<List<String>>((
  ref,
) {
  final series = ref.watch(directorySeriesProvider).value;
  if (series == null) {
    return const <String>[];
  }

  // Сортируем по последнему известному весу: крупные каталоги сверху.
  final byWeight =
      series.entries.where((entry) => entry.key.isNotEmpty).toList()..sort(
        (a, b) => b.value.last.metric.totalBytes.compareTo(
          a.value.last.metric.totalBytes,
        ),
      );
  return <String>[for (final entry in byWeight) entry.key];
});

/// Оставляет по одной точке на день и обрезает период.
List<DirectorySeriesRow> _collapseByDay(
  List<DirectorySeriesRow> rows,
  String? since,
) {
  final lastOfDay = <String, DirectorySeriesRow>{};
  for (final row in rows) {
    if (since != null && row.day.compareTo(since) < 0) {
      continue;
    }
    lastOfDay[row.day] = row;
  }
  final days = lastOfDay.keys.toList()..sort();
  return <DirectorySeriesRow>[for (final day in days) lastOfDay[day]!];
}

class StatisticsScreen extends ConsumerWidget {
  const StatisticsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vault = ref.watch(vaultContextProvider);
    if (vault == null) {
      return const EmptyState(
        icon: Icons.insights_outlined,
        title: 'Хранилище не выбрано',
        message:
            'Статистика считается по истории бэкапов — сначала настройте хранилище.',
      );
    }

    final metrics = ref.watch(metricsProvider);

    return metrics.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, stack) => ErrorView(
        message: 'Не удалось прочитать статистику.',
        details: '$error',
        onRetry: () => ref.invalidate(metricsProvider),
      ),
      data: (all) {
        if (all.isEmpty) {
          return EmptyState(
            icon: Icons.insights_outlined,
            title: 'Статистики пока нет',
            message:
                'Она появится, как только будет посчитан хотя бы один бэкап. '
                'Если бэкапы уже есть, запустите пересчёт.',
            action: FilledButton.tonalIcon(
              onPressed: () =>
                  ref.read(operationsProvider.notifier).synchronizeStats(),
              icon: const Icon(Icons.calculate_outlined),
              label: const Text('Посчитать статистику'),
            ),
          );
        }
        return const _StatisticsBody();
      },
    );
  }
}

class _StatisticsBody extends ConsumerWidget {
  const _StatisticsBody();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final period = ref.watch(statsPeriodProvider);
    final visible = ref.watch(visibleMetricsProvider);
    final selected = ref.watch(selectedDirectoryProvider);

    return ListView(
      padding: const EdgeInsets.all(24),
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text('Статистика', style: theme.textTheme.headlineSmall),
            ),
            SegmentedButton<StatsPeriod>(
              segments: <ButtonSegment<StatsPeriod>>[
                for (final value in StatsPeriod.values)
                  ButtonSegment<StatsPeriod>(
                    value: value,
                    label: Text(value.label),
                  ),
              ],
              selected: <StatsPeriod>{period},
              onSelectionChanged: (selection) => ref
                  .read(statsPeriodProvider.notifier)
                  .select(selection.first),
              showSelectedIcon: false,
            ),
          ],
        ),
        const SizedBox(height: 16),

        if (visible.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Text(
                'За выбранный период бэкапов нет. Выберите период побольше.',
                style: theme.textTheme.bodyMedium,
              ),
            ),
          )
        else
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SizedBox(width: 260, child: _DirectoryPicker()),
              const SizedBox(width: 24),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: selected == null
                      ? _wholeVault(context, visible)
                      : _directorySection(context, ref, selected),
                ),
              ),
            ],
          ),
      ],
    );
  }

  /// Статистика по всему хранилищу — режим, когда каталог не выбран.
  List<Widget> _wholeVault(BuildContext context, List<DailyMetric> visible) {
    final theme = Theme.of(context);
    final days = <String>[for (final metric in visible) metric.day];

    return <Widget>[
      _PeriodSummary(metrics: visible),
      const SizedBox(height: 24),
      const SectionHeader('Слова, заметки и файлы'),
      DualAxisChart(
        days: days,
        left: ChartSeries(
          label: 'слов',
          color: theme.colorScheme.tertiary,
          points: <ChartPoint>[
            for (final metric in visible)
              ChartPoint(day: metric.day, value: metric.wordCount.toDouble()),
          ],
        ),
        // Заметки и файлы — обе величины штучные, поэтому делят правую ось
        // между собой; отдельная третья шкала читалась бы уже никак.
        right: <ChartSeries>[
          ChartSeries(
            label: 'заметок',
            color: theme.colorScheme.primary,
            points: <ChartPoint>[
              for (final metric in visible)
                ChartPoint(
                  day: metric.day,
                  value: metric.markdownFileCount.toDouble(),
                ),
            ],
          ),
          ChartSeries(
            label: 'файлов',
            color: theme.colorScheme.secondary,
            points: <ChartPoint>[
              for (final metric in visible)
                ChartPoint(day: metric.day, value: metric.fileCount.toDouble()),
            ],
          ),
        ],
      ),
      const SizedBox(height: 24),
      // Вес — байты, а не штуки, поэтому у него отдельный график со своей осью.
      const SectionHeader('Вес хранилища'),
      MetricChart(
        points: <ChartPoint>[
          for (final metric in visible)
            ChartPoint(day: metric.day, value: metric.totalBytes.toDouble()),
        ],
        formatValue: (value) => formatSize(value.round()),
        color: theme.colorScheme.primary,
      ),
      const SizedBox(height: 24),
      const SectionHeader('По типам файлов'),
      ExtensionBreakdown(commitSha: visible.last.commitSha),
    ];
  }

  /// Графики выбранного каталога.
  List<Widget> _directorySection(
    BuildContext context,
    WidgetRef ref,
    String directory,
  ) {
    final theme = Theme.of(context);
    final series = ref.watch(directorySeriesProvider);
    final period = ref.watch(statsPeriodProvider);

    return series.when(
      loading: () => const <Widget>[
        Padding(
          padding: EdgeInsets.all(40),
          child: Center(child: CircularProgressIndicator()),
        ),
      ],
      error: (error, stack) => <Widget>[
        ErrorView(
          message: 'Не удалось прочитать статистику каталога.',
          details: '$error',
        ),
      ],
      data: (grouped) {
        final since = period.days == null
            ? null
            : formatDay(DateTime.now().subtract(Duration(days: period.days!)));
        final rows = _collapseByDay(
          grouped[directory] ?? const <DirectorySeriesRow>[],
          since,
        );

        if (rows.isEmpty) {
          return <Widget>[
            SectionHeader(directory),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  'За выбранный период по этому каталогу данных нет.',
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            ),
          ];
        }

        final last = rows.last.metric;
        final first = rows.first.metric;
        final noteDelta = last.fileCount - first.fileCount;
        final wordDelta = last.wordCount - first.wordCount;
        final hasRange = rows.length > 1;

        return <Widget>[
          SectionHeader(directory),
          Row(
            children: <Widget>[
              Expanded(
                child: StatTile(
                  label: 'Заметок',
                  value: formatNumber(last.fileCount),
                  delta: hasRange
                      ? '${formatDelta(noteDelta)} за период'
                      : 'первый бэкап',
                  deltaIsPositive: hasRange && noteDelta != 0
                      ? noteDelta > 0
                      : null,
                  icon: Icons.description_outlined,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: StatTile(
                  label: 'Слов',
                  value: formatNumber(last.wordCount),
                  delta: hasRange
                      ? '${formatDelta(wordDelta)} за период'
                      : 'первый бэкап',
                  deltaIsPositive: hasRange && wordDelta != 0
                      ? wordDelta > 0
                      : null,
                  icon: Icons.text_fields,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: StatTile(
                  label: 'Вес каталога',
                  value: formatSize(last.totalBytes),
                  icon: Icons.folder_outlined,
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          const SectionHeader('Заметки и объём текста'),
          DualAxisChart(
            days: <String>[for (final row in rows) row.day],
            left: ChartSeries(
              label: 'слов',
              color: theme.colorScheme.tertiary,
              points: <ChartPoint>[
                for (final row in rows)
                  ChartPoint(
                    day: row.day,
                    value: row.metric.wordCount.toDouble(),
                  ),
              ],
            ),
            right: <ChartSeries>[
              ChartSeries(
                label: 'заметок',
                color: theme.colorScheme.primary,
                points: <ChartPoint>[
                  for (final row in rows)
                    ChartPoint(
                      day: row.day,
                      value: row.metric.fileCount.toDouble(),
                    ),
                ],
              ),
            ],
          ),
        ];
      },
    );
  }
}

/// Каталоги первого уровня столбиком; выбран может быть только один.
class _DirectoryPicker extends ConsumerWidget {
  const _DirectoryPicker();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final directories = ref.watch(knownDirectoriesProvider);
    final selected = ref.watch(selectedDirectoryProvider);

    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text('Каталоги', style: theme.textTheme.titleSmall),
          ),
          _PickerRow(
            key: const ValueKey<String>('directory-all'),
            label: 'Всё хранилище',
            icon: Icons.inventory_2_outlined,
            selected: selected == null,
            onTap: () => ref.read(selectedDirectoryProvider.notifier).clear(),
          ),
          if (directories.isNotEmpty) const Divider(height: 1),
          for (final directory in directories)
            _PickerRow(
              key: ValueKey<String>('directory-$directory'),
              label: directory,
              icon: Icons.folder_outlined,
              selected: selected == directory,
              onTap: () => ref
                  .read(selectedDirectoryProvider.notifier)
                  .toggle(directory),
            ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              directories.isEmpty
                  ? 'Каталоги появятся, когда статистика будет посчитана.'
                  : 'Нажмите на выбранный каталог ещё раз, чтобы вернуться '
                        'к статистике всего хранилища.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PickerRow extends StatelessWidget {
  const _PickerRow({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
    super.key,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Material(
      color: selected
          ? theme.colorScheme.secondaryContainer
          : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: <Widget>[
              Icon(
                icon,
                size: 18,
                color: selected
                    ? theme.colorScheme.onSecondaryContainer
                    : theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: selected
                        ? theme.colorScheme.onSecondaryContainer
                        : null,
                    fontWeight: selected ? FontWeight.w600 : null,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Сводка за период.
///
/// Пока бэкап всего один, сравнивать не с чем — тогда показывается текущее
/// состояние, а не дельта.
class _PeriodSummary extends StatelessWidget {
  const _PeriodSummary({required this.metrics});

  final List<DailyMetric> metrics;

  bool get _hasRange => metrics.length > 1;

  @override
  Widget build(BuildContext context) {
    final first = metrics.first;
    final last = metrics.last;

    final words = last.wordCount - first.wordCount;
    final bytes = last.totalBytes - first.totalBytes;
    final files = last.fileCount - first.fileCount;

    return Row(
      children: <Widget>[
        Expanded(
          child: StatTile(
            label: _hasRange ? 'Слов за период' : 'Слов',
            value: _hasRange
                ? formatDelta(words)
                : formatNumber(last.wordCount),
            delta: _hasRange
                ? 'сейчас ${formatNumber(last.wordCount)}'
                : 'первый бэкап',
            deltaIsPositive: _hasRange && words != 0 ? words > 0 : null,
            icon: Icons.text_fields,
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: StatTile(
            label: _hasRange ? 'Вес за период' : 'Вес хранилища',
            value: _hasRange
                ? formatSizeDelta(bytes)
                : formatSize(last.totalBytes),
            delta: _hasRange
                ? 'сейчас ${formatSize(last.totalBytes)}'
                : 'первый бэкап',
            deltaIsPositive: _hasRange && bytes != 0 ? bytes > 0 : null,
            icon: Icons.folder_outlined,
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: StatTile(
            label: _hasRange ? 'Файлов за период' : 'Файлов',
            value: _hasRange
                ? formatDelta(files)
                : formatNumber(last.fileCount),
            delta: _hasRange
                ? 'сейчас ${formatNumber(last.fileCount)}'
                : 'первый бэкап',
            deltaIsPositive: _hasRange && files != 0 ? files > 0 : null,
            icon: Icons.description_outlined,
          ),
        ),
      ],
    );
  }
}
