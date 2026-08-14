// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'package:drift/drift.dart';

/// Проиндексированные коммиты бэкапа.
///
/// Таблица отвечает на главный вопрос инкрементального кэша: какие коммиты уже
/// посчитаны. Всё остальное считается только для новых.
///
/// Имя строки задано явно: по умолчанию drift назвал бы её `BackupCommit`, а
/// так уже называется коммит в git-слое.
@DataClassName('IndexedCommit')
class BackupCommits extends Table {
  TextColumn get sha => text()();

  /// Позволяет держать в одной базе кэш нескольких хранилищ.
  TextColumn get vaultId => text()();

  DateTimeColumn get committedAt => dateTime()();
  TextColumn get subject => text()();

  /// Спасательный коммит, сделанный перед откатом.
  BoolColumn get isRescue => boolean().withDefault(const Constant(false))();

  @override
  Set<Column<Object>> get primaryKey => <Column<Object>>{sha};
}

/// Сводные метрики состояния хранилища на момент коммита.
class DailyMetrics extends Table {
  TextColumn get commitSha =>
      text().references(BackupCommits, #sha, onDelete: KeyAction.cascade)();
  TextColumn get vaultId => text()();

  /// Локальная дата коммита в виде `YYYY-MM-DD`.
  ///
  /// Хранится строкой, а не датой: выборки идут по календарным дням в местной
  /// зоне пользователя, и сравнение строк здесь и точнее, и быстрее.
  TextColumn get day => text()();

  IntColumn get totalBytes => integer()();
  IntColumn get fileCount => integer()();

  /// Слова во всех `.md`-файлах.
  IntColumn get wordCount => integer()();
  IntColumn get markdownFileCount => integer()();

  @override
  Set<Column<Object>> get primaryKey => <Column<Object>>{commitSha};
}

/// Разбивка по расширениям файлов на момент коммита.
class ExtensionMetrics extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get commitSha =>
      text().references(BackupCommits, #sha, onDelete: KeyAction.cascade)();
  TextColumn get vaultId => text()();

  /// Расширение без точки, в нижнем регистре. Пустая строка — файлы без него.
  TextColumn get extension => text()();

  IntColumn get fileCount => integer()();
  IntColumn get totalBytes => integer()();
}

/// Разбивка по каталогам первого уровня на момент коммита.
class DirectoryMetrics extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get commitSha =>
      text().references(BackupCommits, #sha, onDelete: KeyAction.cascade)();
  TextColumn get vaultId => text()();

  /// Имя папки первого уровня. Пустая строка — файлы в корне хранилища.
  TextColumn get directory => text()();

  IntColumn get fileCount => integer()();
  IntColumn get totalBytes => integer()();
  IntColumn get wordCount => integer()();
}
