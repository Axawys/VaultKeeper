// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:vaultkeeper/src/app/theme.dart';
import 'package:vaultkeeper/src/features/statistics/charts.dart';

void main() {
  setUpAll(() => initializeDateFormatting('ru'));

  group('шкалы двухосевого графика', () {
    test('диапазон берётся по значениям с запасом', () {
      final scale = AxisScale.forValues(<double>[100, 200]);

      expect(scale.min, lessThan(100));
      expect(scale.max, greaterThan(200));
      // Запас не уводит шкалу ниже нуля: отрицательных слов не бывает.
      expect(AxisScale.forValues(<double>[1, 2]).min, greaterThanOrEqualTo(0));
    });

    test('перенос значения и обратно даёт то же число', () {
      final words = AxisScale.forValues(<double>[1000, 50000]);
      final notes = AxisScale.forValues(<double>[10, 300]);

      for (final value in <double>[10, 42, 155, 300]) {
        final projected = notes.projectTo(value, words);
        expect(
          notes.unprojectFrom(projected, words),
          closeTo(value, 0.000001),
          reason: 'значение $value должно вернуться к себе',
        );
      }
    });

    test('края шкалы совпадают с краями чужой шкалы', () {
      final words = AxisScale.forValues(<double>[0, 1000]);
      final notes = AxisScale.forValues(<double>[5, 25]);

      expect(notes.projectTo(notes.min, words), closeTo(words.min, 0.000001));
      expect(notes.projectTo(notes.max, words), closeTo(words.max, 0.000001));
    });

    test('постоянная величина не делит на ноль', () {
      final flat = AxisScale.forValues(<double>[7, 7, 7]);
      final other = AxisScale.forValues(<double>[100, 500]);

      expect(flat.span, greaterThan(0), reason: 'запас разводит края');
      expect(flat.projectTo(7, other).isFinite, isTrue);
      expect(other.unprojectFrom(other.min, other).isFinite, isTrue);
    });

    test('пустой набор значений не ломает шкалу', () {
      final empty = AxisScale.forValues(const <double>[]);

      expect(empty.span, greaterThan(0));
    });
  });

  group('двухосевой график', () {
    testWidgets('обе оси подписаны своими величинами', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(Brightness.light),
          home: Scaffold(
            body: DualAxisChart(
              days: const <String>['2026-08-12', '2026-08-13', '2026-08-14'],
              left: const ChartSeries(
                label: 'слов',
                color: Colors.purple,
                points: <ChartPoint>[
                  ChartPoint(day: '2026-08-12', value: 10000),
                  ChartPoint(day: '2026-08-13', value: 12000),
                  ChartPoint(day: '2026-08-14', value: 15000),
                ],
              ),
              right: const <ChartSeries>[
                ChartSeries(
                  label: 'заметок',
                  color: Colors.teal,
                  points: <ChartPoint>[
                    ChartPoint(day: '2026-08-12', value: 100),
                    ChartPoint(day: '2026-08-13', value: 104),
                    ChartPoint(day: '2026-08-14', value: 110),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('слов'), findsOneWidget);
      expect(find.text('заметок'), findsOneWidget);
      // Какая линия к какой оси относится, должно быть сказано словами,
      // а не только цветом.
      expect(find.textContaining('левая ось'), findsOneWidget);
      expect(find.textContaining('правая ось'), findsOneWidget);
    });
  });
}
