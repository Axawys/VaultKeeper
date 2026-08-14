// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'dart:io';

/// Паттерны, исключаемые из бэкапа по умолчанию.
///
/// Это временный мусор Obsidian и системы: он меняется при каждом открытии
/// хранилища и раздувал бы историю, не неся полезной информации. Настройки
/// плагинов и темы (`.obsidian/*.json`, `.obsidian/plugins/*`) намеренно
/// бэкапятся — их потеря заметна.
const List<String> kDefaultExclusionPatterns = <String>[
  // Состояние открытых панелей — переписывается постоянно.
  '.obsidian/workspace.json',
  '.obsidian/workspace-mobile.json',
  '.obsidian/workspace.json.bak',
  // Кэши Obsidian и плагинов.
  '.obsidian/cache/',
  '.obsidian/*/cache/',
  '.obsidian/plugins/*/.cache/',
  // Корзина Obsidian.
  '.trash/',
  // Служебные файлы файловых менеджеров и редакторов.
  '.DS_Store',
  'Thumbs.db',
  '*.tmp',
  '*.swp',
  '*~',
];

/// Полный набор исключений бэкап-репозитория.
class ExclusionSet {
  const ExclusionSet({
    this.userPatterns = kDefaultExclusionPatterns,
    this.nestedRepositories = const <String>[],
    this.hasOwnGitAtRoot = false,
  });

  /// Паттерны, которые пользователь редактирует в настройках.
  final List<String> userPatterns;

  /// Относительные пути вложенных git-репозиториев, найденных сканером.
  ///
  /// Их приходится исключать целиком: git записал бы такой каталог как
  /// gitlink-подмодуль, а не как файлы.
  final List<String> nestedRepositories;

  /// В корне хранилища лежит собственный `.git` пользователя (например, для
  /// синхронизации). Исключается только он сам — на содержимое хранилища
  /// это не влияет.
  final bool hasOwnGitAtRoot;

  /// Содержимое файла `core.excludesFile`.
  String render() {
    final buffer = StringBuffer()
      ..writeln('# Файл создаётся VaultKeeper автоматически.')
      ..writeln('# Правьте список исключений в настройках приложения:')
      ..writeln('# ручные изменения будут перезаписаны при следующем бэкапе.')
      ..writeln()
      ..writeln('# --- Исключения пользователя ---');

    for (final pattern in userPatterns) {
      buffer.writeln(pattern);
    }

    if (hasOwnGitAtRoot) {
      buffer
        ..writeln()
        ..writeln('# --- Git-репозиторий пользователя в корне хранилища ---')
        ..writeln('/.git/');
    }

    if (nestedRepositories.isNotEmpty) {
      buffer
        ..writeln()
        ..writeln(
          '# --- Вложенные git-репозитории (обнаружены автоматически) ---',
        )
        ..writeln('# Их содержимое не бэкапится: у них собственная история.');
      for (final repository in nestedRepositories) {
        buffer.writeln('/${_escapePattern(repository)}/');
      }
    }

    return buffer.toString();
  }

  /// Перезаписывает файл исключений, если содержимое изменилось.
  Future<bool> writeTo(String path) async {
    final file = File(path);
    final content = render();
    if (file.existsSync() && await file.readAsString() == content) {
      return false;
    }
    await file.parent.create(recursive: true);
    await file.writeAsString(content, flush: true);
    return true;
  }

  ExclusionSet copyWith({
    List<String>? userPatterns,
    List<String>? nestedRepositories,
    bool? hasOwnGitAtRoot,
  }) => ExclusionSet(
    userPatterns: userPatterns ?? this.userPatterns,
    nestedRepositories: nestedRepositories ?? this.nestedRepositories,
    hasOwnGitAtRoot: hasOwnGitAtRoot ?? this.hasOwnGitAtRoot,
  );
}

/// Экранирует символы, значимые для синтаксиса gitignore, в буквальном пути.
String _escapePattern(String path) => path.replaceAllMapped(
  RegExp(r'[\[\]*?\\ ]'),
  (match) => '\\${match.group(0)}',
);
