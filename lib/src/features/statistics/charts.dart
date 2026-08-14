// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/formatting.dart';
import '../../app/providers.dart';
import '../../core/data/database.dart';

/// Одна точка графика: день и значение.
class ChartPoint {
  const ChartPoint({required this.day, required this.value});

  /// Календарная дата, `YYYY-MM-DD`.
  final String day;

  final double value;
}

/// Именованная серия точек с собственным цветом.
class ChartSeries {
  const ChartSeries({
    required this.label,
    required this.color,
    required this.points,
  });

  final String label;
  final Color color;
  final List<ChartPoint> points;
}

/// График одной метрики во времени.
///
/// Каждая метрика — отдельный график с собственной осью: вес, слова и файлы
/// живут в разных порядках величин, и совмещение их на двух шкалах в одних
/// осях делало бы картинку красивой, но нечитаемой.
class MetricChart extends StatelessWidget {
  const MetricChart({
    required this.points,
    required this.formatValue,
    required this.color,
    this.height = 220,
    super.key,
  });

  final List<ChartPoint> points;
  final String Function(double value) formatValue;
  final Color color;
  final double height;

  /// Одна точка — это ещё не динамика, но и прятать её незачем: значение
  /// показывается кружком, а подпись объясняет, когда появится линия.
  bool get _isSinglePoint => points.length == 1;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final values = points.map((point) => point.value).toList(growable: false);

    final minValue = values.reduce((a, b) => a < b ? a : b);
    final maxValue = values.reduce((a, b) => a > b ? a : b);
    // Небольшой запас сверху и снизу, иначе линия липнет к рамке. Когда
    // значение одно (или все равны), запас симметричный — точка оказывается
    // по центру, а не прижимается к нижнему краю.
    final padding = maxValue == minValue
        ? maxValue.abs() * 0.2 + 1
        : (maxValue - minValue) * 0.15;
    final bottom = (minValue - padding).clamp(0, double.infinity).toDouble();
    final top = maxValue + padding;

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 24, 24, 12),
        child: Column(
          children: <Widget>[
            SizedBox(
              height: height,
              child: LineChart(
                LineChartData(
                  minY: bottom,
                  maxY: top,
                  // Единственная точка иначе прижалась бы к левому краю.
                  minX: _isSinglePoint ? -0.5 : null,
                  maxX: _isSinglePoint ? 0.5 : null,
                  // Сетка приглушена: она помогает читать значения, но не должна
                  // спорить с самой линией.
                  gridData: FlGridData(
                    drawVerticalLine: false,
                    horizontalInterval: (top - bottom) / 4,
                    getDrawingHorizontalLine: (value) => FlLine(
                      color: theme.colorScheme.outlineVariant.withValues(
                        alpha: 0.5,
                      ),
                      strokeWidth: 1,
                    ),
                  ),
                  borderData: FlBorderData(show: false),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(),
                    rightTitles: const AxisTitles(),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 64,
                        interval: (top - bottom) / 4,
                        getTitlesWidget: (value, meta) => SideTitleWidget(
                          meta: meta,
                          child: Text(
                            formatValue(value),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 28,
                        // Не более шести подписей, иначе даты налезают друг на друга.
                        interval: (points.length / 6).ceilToDouble(),
                        getTitlesWidget: (value, meta) {
                          final index = value.round();
                          if (index < 0 || index >= points.length) {
                            return const SizedBox.shrink();
                          }
                          return SideTitleWidget(
                            meta: meta,
                            child: Text(
                              formatDateShort(
                                DateTime.parse(points[index].day),
                              ),
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  lineTouchData: LineTouchData(
                    touchTooltipData: LineTouchTooltipData(
                      getTooltipColor: (_) => theme.colorScheme.inverseSurface,
                      tooltipBorderRadius: BorderRadius.circular(8),
                      getTooltipItems: (spots) => spots.map((spot) {
                        final point = points[spot.x.round()];
                        return LineTooltipItem(
                          '${formatDate(DateTime.parse(point.day))}\n',
                          TextStyle(
                            color: theme.colorScheme.onInverseSurface,
                            fontSize: 11,
                          ),
                          children: <TextSpan>[
                            TextSpan(
                              text: formatValue(spot.y),
                              style: TextStyle(
                                color: theme.colorScheme.onInverseSurface,
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        );
                      }).toList(),
                    ),
                    getTouchedSpotIndicator: (barData, indexes) => indexes
                        .map(
                          (index) => TouchedSpotIndicatorData(
                            FlLine(
                              color: color.withValues(alpha: 0.4),
                              strokeWidth: 1,
                            ),
                            FlDotData(
                              getDotPainter: (spot, percent, bar, index) =>
                                  FlDotCirclePainter(
                                    radius: 4,
                                    color: color,
                                    // Кольцо цвета фона отделяет точку от линии.
                                    strokeColor: theme.colorScheme.surface,
                                    strokeWidth: 2,
                                  ),
                            ),
                          ),
                        )
                        .toList(),
                  ),
                  lineBarsData: <LineChartBarData>[
                    LineChartBarData(
                      spots: <FlSpot>[
                        for (var i = 0; i < points.length; i++)
                          FlSpot(i.toDouble(), values[i]),
                      ],
                      color: color,
                      barWidth: 2,
                      isCurved: false,
                      // Точки на каждом дне превратились бы в шум, поэтому обычно
                      // они появляются только под курсором. Единственная точка —
                      // исключение: без неё график был бы пустым.
                      dotData: FlDotData(
                        show: _isSinglePoint,
                        getDotPainter: (spot, percent, bar, index) =>
                            FlDotCirclePainter(
                              radius: 5,
                              color: color,
                              strokeColor: theme.colorScheme.surface,
                              strokeWidth: 2,
                            ),
                      ),
                      belowBarData: BarAreaData(
                        show: true,
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: <Color>[
                            color.withValues(alpha: 0.22),
                            color.withValues(alpha: 0.02),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (_isSinglePoint)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Пока это единственный бэкап за период — линия появится '
                  'со следующего.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Разбивка по типам файлов на последний день периода.
class ExtensionBreakdown extends ConsumerWidget {
  const ExtensionBreakdown({required this.commitSha, super.key});

  final String commitSha;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final database = ref.watch(databaseProvider);

    return FutureBuilder<List<ExtensionMetric>>(
      future: database.extensionsForCommit(commitSha),
      builder: (context, snapshot) {
        final rows = snapshot.data;
        if (rows == null) {
          return const Card(
            child: SizedBox(
              height: 120,
              child: Center(child: CircularProgressIndicator()),
            ),
          );
        }
        if (rows.isEmpty) {
          return const SizedBox.shrink();
        }

        final total = rows.fold<int>(0, (sum, row) => sum + row.totalBytes);
        final visible = rows.take(8).toList(growable: false);

        return Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: <Widget>[
                for (final row in visible)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Row(
                      children: <Widget>[
                        SizedBox(
                          width: 80,
                          child: Text(
                            row.extension.isEmpty
                                ? 'без типа'
                                : '.${row.extension}',
                            style: theme.textTheme.bodyMedium,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: total == 0 ? 0 : row.totalBytes / total,
                              minHeight: 8,
                              backgroundColor:
                                  theme.colorScheme.surfaceContainerHighest,
                            ),
                          ),
                        ),
                        const SizedBox(width: 16),
                        SizedBox(
                          width: 88,
                          child: Text(
                            formatSize(row.totalBytes),
                            textAlign: TextAlign.end,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 80,
                          child: Text(
                            filesCount(row.fileCount),
                            textAlign: TextAlign.end,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (rows.length > visible.length)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'и ещё ${rows.length - visible.length} типов',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Диапазон значений одной оси.
///
/// Вынесен отдельно, потому что пересчёт значений правой оси в координаты
/// левой — единственное место, где двухосевой график может незаметно наврать.
class AxisScale {
  const AxisScale({required this.min, required this.max});

  /// Диапазон по значениям с запасом сверху и снизу, чтобы линия не липла
  /// к рамке.
  factory AxisScale.forValues(Iterable<double> values) {
    if (values.isEmpty) {
      return const AxisScale(min: 0, max: 1);
    }

    final minValue = values.reduce((a, b) => a < b ? a : b);
    final maxValue = values.reduce((a, b) => a > b ? a : b);
    final padding = maxValue == minValue
        ? maxValue.abs() * 0.2 + 1
        : (maxValue - minValue) * 0.15;

    return AxisScale(
      min: (minValue - padding).clamp(0, double.infinity).toDouble(),
      max: maxValue + padding,
    );
  }

  final double min;
  final double max;

  double get span => max - min;

  /// Переносит значение этой оси в координаты [target].
  double projectTo(double value, AxisScale target) {
    if (span == 0) {
      return target.min + target.span / 2;
    }
    return target.min + (value - min) * target.span / span;
  }

  /// Обратный перенос: из координат [source] обратно в собственные значения.
  double unprojectFrom(double projected, AxisScale source) {
    if (source.span == 0) {
      return min;
    }
    return min + (projected - source.min) * span / source.span;
  }
}

/// График двух величин с разными шкалами: левая ось для одной, правая для
/// остальных.
///
/// Две шкалы в одних осях — приём с известной оговоркой: пересечения линий и их
/// взаимное расположение ничего не значат, каждая линия читается только по
/// своей оси. Поэтому подписи осей окрашены в цвет своих линий, а в подсказке
/// показываются настоящие значения, а не координаты.
class DualAxisChart extends StatelessWidget {
  const DualAxisChart({
    required this.days,
    required this.left,
    required this.right,
    this.height = 280,
    super.key,
  });

  /// Даты по оси X, общие для всех серий.
  final List<String> days;

  /// Серия левой оси.
  final ChartSeries left;

  /// Серии правой оси — они делят одну шкалу между собой.
  final List<ChartSeries> right;

  final double height;

  bool get _isSinglePoint => days.length == 1;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final leftScale = AxisScale.forValues(
      left.points.map((point) => point.value),
    );
    final rightScale = AxisScale.forValues(<double>[
      for (final series in right)
        for (final point in series.points) point.value,
    ]);

    final interval = leftScale.span / 4;

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 16, 8, 12),
        child: Column(
          children: <Widget>[
            _AxisLegend(left: left, right: right),
            const SizedBox(height: 12),
            SizedBox(
              height: height,
              child: LineChart(
                LineChartData(
                  minY: leftScale.min,
                  maxY: leftScale.max,
                  minX: _isSinglePoint ? -0.5 : null,
                  maxX: _isSinglePoint ? 0.5 : null,
                  gridData: FlGridData(
                    drawVerticalLine: false,
                    horizontalInterval: interval,
                    getDrawingHorizontalLine: (value) => FlLine(
                      color: theme.colorScheme.outlineVariant.withValues(
                        alpha: 0.5,
                      ),
                      strokeWidth: 1,
                    ),
                  ),
                  borderData: FlBorderData(show: false),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 60,
                        interval: interval,
                        getTitlesWidget: (value, meta) => SideTitleWidget(
                          meta: meta,
                          child: Text(
                            formatNumber(value.round()),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                    // Правая ось — те же линии сетки, но подписаны значениями
                    // второй величины.
                    rightTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 56,
                        interval: interval,
                        getTitlesWidget: (value, meta) => SideTitleWidget(
                          meta: meta,
                          child: Text(
                            formatNumber(
                              rightScale
                                  .unprojectFrom(value, leftScale)
                                  .round(),
                            ),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 28,
                        interval: (days.length / 6).ceilToDouble(),
                        getTitlesWidget: (value, meta) {
                          final index = value.round();
                          if (index < 0 || index >= days.length) {
                            return const SizedBox.shrink();
                          }
                          return SideTitleWidget(
                            meta: meta,
                            child: Text(
                              formatDateShort(DateTime.parse(days[index])),
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  lineTouchData: LineTouchData(
                    touchTooltipData: LineTouchTooltipData(
                      getTooltipColor: (_) => theme.colorScheme.inverseSurface,
                      tooltipBorderRadius: BorderRadius.circular(8),
                      maxContentWidth: 240,
                      getTooltipItems: (spots) => <LineTooltipItem?>[
                        for (final spot in spots)
                          LineTooltipItem(
                            _tooltipFor(spot, leftScale, rightScale),
                            TextStyle(
                              color: theme.colorScheme.onInverseSurface,
                              fontSize: 12,
                            ),
                          ),
                      ],
                    ),
                  ),
                  lineBarsData: <LineChartBarData>[
                    _bar(context, left, (value) => value),
                    for (final series in right)
                      _bar(
                        context,
                        series,
                        (value) => rightScale.projectTo(value, leftScale),
                      ),
                  ],
                ),
              ),
            ),
            if (_isSinglePoint)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Пока это единственный бэкап за период — линии появятся '
                  'со следующего.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// В подсказке — настоящее значение серии, а не координата на графике.
  String _tooltipFor(
    LineBarSpot spot,
    AxisScale leftScale,
    AxisScale rightScale,
  ) {
    final all = <ChartSeries>[left, ...right];
    final series = all[spot.barIndex];
    final value = spot.barIndex == 0
        ? spot.y
        : rightScale.unprojectFrom(spot.y, leftScale);

    return '${series.label}: ${formatNumber(value.round())}';
  }

  LineChartBarData _bar(
    BuildContext context,
    ChartSeries series,
    double Function(double value) transform,
  ) {
    return LineChartBarData(
      spots: <FlSpot>[
        for (var i = 0; i < series.points.length; i++)
          FlSpot(i.toDouble(), transform(series.points[i].value)),
      ],
      color: series.color,
      barWidth: 2,
      isCurved: false,
      dotData: FlDotData(
        show: _isSinglePoint,
        getDotPainter: (spot, percent, bar, index) => FlDotCirclePainter(
          radius: 5,
          color: series.color,
          strokeColor: Theme.of(context).colorScheme.surface,
          strokeWidth: 2,
        ),
      ),
    );
  }
}

/// Подписи осей: слева одна величина, справа другая, каждая в цвете своей линии.
class _AxisLegend extends StatelessWidget {
  const _AxisLegend({required this.left, required this.right});

  final ChartSeries left;
  final List<ChartSeries> right;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    Widget label(ChartSeries series) => Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 12,
          height: 3,
          decoration: BoxDecoration(
            color: series.color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          series.label,
          style: theme.textTheme.labelSmall?.copyWith(color: series.color),
        ),
      ],
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: <Widget>[
          Row(children: <Widget>[label(left), const SizedBox(width: 6)]),
          Text(
            '← левая ось',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const Spacer(),
          Text(
            'правая ось →',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 6),
          for (final series in right) ...<Widget>[
            label(series),
            const SizedBox(width: 12),
          ],
        ],
      ),
    );
  }
}
