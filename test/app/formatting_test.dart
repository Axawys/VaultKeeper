// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'package:intl/date_symbol_data_local.dart';
import 'package:test/test.dart';
import 'package:vaultkeeper/src/app/formatting.dart';

void main() {
  setUpAll(() => initializeDateFormatting('ru'));

  group('размеры', () {
    test('переводит байты в удобные единицы', () {
      expect(formatSize(0), '0 Б');
      expect(formatSize(512), '512 Б');
      expect(formatSize(2048), '2.0 КБ');
      expect(formatSize(5 * 1024 * 1024), '5.0 МБ');
      expect(formatSize(3 * 1024 * 1024 * 1024), '3.0 ГБ');
    });

    test('дельта размера показывается со знаком', () {
      expect(formatSizeDelta(0), 'без изменений');
      expect(formatSizeDelta(2048), '+2.0 КБ');
      expect(formatSizeDelta(-2048), '−2.0 КБ');
    });
  });

  group('числа', () {
    test('дельта со знаком', () {
      expect(formatDelta(0), '0');
      expect(formatDelta(128), '+128');
      expect(formatDelta(-17), '−17');
    });
  });

  group('склонения', () {
    test('файлы склоняются по-русски', () {
      expect(filesCount(1), '1 файл');
      expect(filesCount(2), '2 файла');
      expect(filesCount(4), '4 файла');
      expect(filesCount(5), '5 файлов');
      expect(filesCount(0), '0 файлов');
    });

    test('числа второго десятка — особый случай', () {
      // 11–14 всегда «файлов», хотя оканчиваются на 1, 2, 3, 4.
      expect(filesCount(11), '11 файлов');
      expect(filesCount(12), '12 файлов');
      expect(filesCount(14), '14 файлов');
      expect(filesCount(21), '21 файл');
      expect(filesCount(22), '22 файла');
      expect(filesCount(111), '111 файлов');
    });

    test('слова и бэкапы тоже', () {
      expect(wordsCount(1), '1 слово');
      expect(wordsCount(3), '3 слова');
      expect(wordsCount(8), '8 слов');
      expect(backupsCount(1), '1 бэкап');
      expect(backupsCount(5), '5 бэкапов');
    });
  });

  group('даты', () {
    test('ближайшие дни называются словами', () {
      final now = DateTime.now();
      expect(formatRelativeDay(now), 'сегодня');
      expect(formatRelativeDay(now.subtract(const Duration(days: 1))), 'вчера');
      expect(
        formatRelativeDay(now.subtract(const Duration(days: 2))),
        'позавчера',
      );
      expect(
        formatRelativeDay(now.subtract(const Duration(days: 4))),
        '4 дня назад',
      );
      expect(
        formatRelativeDay(now.subtract(const Duration(days: 5))),
        '5 дней назад',
      );
    });

    test('давние даты показываются как есть', () {
      final long = DateTime.now().subtract(const Duration(days: 40));
      expect(formatRelativeDay(long), formatDate(long));
    });
  });
}
