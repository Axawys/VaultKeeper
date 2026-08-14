// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'package:intl/intl.dart';

/// Размер в байтах, человекочитаемо.
String formatSize(int bytes) {
  const units = <String>['Б', 'КБ', 'МБ', 'ГБ', 'ТБ'];
  var value = bytes.abs().toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final sign = bytes < 0 ? '−' : '';
  return '$sign${value.toStringAsFixed(unit == 0 ? 0 : 1)} ${units[unit]}';
}

/// Размер со знаком: `+1,2 МБ`, `−340 КБ`, `без изменений`.
String formatSizeDelta(int bytes) {
  if (bytes == 0) {
    return 'без изменений';
  }
  return '${bytes > 0 ? '+' : '−'}${formatSize(bytes.abs())}';
}

/// Число со знаком: `+128`, `−17`, `0`.
String formatDelta(int value) {
  if (value == 0) {
    return '0';
  }
  return '${value > 0 ? '+' : '−'}${_numbers.format(value.abs())}';
}

String formatNumber(int value) => _numbers.format(value);

final NumberFormat _numbers = NumberFormat.decimalPattern('ru');

final DateFormat _dayFormat = DateFormat('d MMMM y', 'ru');
final DateFormat _monthFormat = DateFormat('LLLL y', 'ru');
final DateFormat _dayShortFormat = DateFormat('d MMM', 'ru');
final DateFormat _timeFormat = DateFormat('HH:mm', 'ru');

/// `14 августа 2026`.
String formatDate(DateTime date) => _dayFormat.format(date);

/// `14 авг`.
String formatDateShort(DateTime date) => _dayShortFormat.format(date);

/// `14 августа 2026, 09:30`.
String formatDateTime(DateTime date) =>
    '${_dayFormat.format(date)}, ${_timeFormat.format(date)}';

/// `сегодня`, `вчера`, `3 дня назад`, иначе дата.
String formatRelativeDay(DateTime date) {
  final today = DateTime.now();
  final days = DateTime(
    today.year,
    today.month,
    today.day,
  ).difference(DateTime(date.year, date.month, date.day)).inDays;

  return switch (days) {
    0 => 'сегодня',
    1 => 'вчера',
    2 => 'позавчера',
    < 7 => '$days ${plural(days, 'день', 'дня', 'дней')} назад',
    _ => formatDate(date),
  };
}

/// `Август 2026` — заголовок месяца в календаре.
String formatMonth(DateTime date) {
  final raw = _monthFormat.format(date);
  return raw.isEmpty ? raw : raw[0].toUpperCase() + raw.substring(1);
}

/// Сокращения дней недели, начиная с понедельника.
const List<String> weekdayLabels = <String>[
  'пн',
  'вт',
  'ср',
  'чт',
  'пт',
  'сб',
  'вс',
];

/// Календарный день без времени — им удобно сравнивать даты.
DateTime dateOnly(DateTime value) =>
    DateTime(value.year, value.month, value.day);

/// Ключ дня `YYYY-MM-DD`, тот же формат, что и в кэше статистики.
String dayKey(DateTime value) {
  String two(int number) => number.toString().padLeft(2, '0');
  return '${value.year}-${two(value.month)}-${two(value.day)}';
}

/// Русское склонение по числу: 1 файл, 2 файла, 5 файлов.
String plural(int count, String one, String few, String many) {
  final mod100 = count.abs() % 100;
  if (mod100 >= 11 && mod100 <= 14) {
    return many;
  }
  return switch (count.abs() % 10) {
    1 => one,
    2 || 3 || 4 => few,
    _ => many,
  };
}

/// `5 файлов`, `1 файл`.
String countOf(int count, String one, String few, String many) =>
    '${formatNumber(count)} ${plural(count, one, few, many)}';

String filesCount(int count) => countOf(count, 'файл', 'файла', 'файлов');

String wordsCount(int count) => countOf(count, 'слово', 'слова', 'слов');

String backupsCount(int count) => countOf(count, 'бэкап', 'бэкапа', 'бэкапов');
