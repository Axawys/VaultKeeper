// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Пути приложения по XDG Base Directory.
///
/// Намеренно не зависит от Flutter (`path_provider`): те же пути нужны
/// CLI-бинарнику, который запускается systemd-таймером без графической сессии.
class AppPaths {
  AppPaths({
    required this.configHome,
    required this.dataHome,
    this.reposRootOverride,
  });

  /// Резолвит пути из окружения. [environment] переопределяется в тестах.
  factory AppPaths.resolve({Map<String, String>? environment}) {
    final env = environment ?? Platform.environment;
    final home = env['HOME'];
    if (home == null || home.isEmpty) {
      throw StateError(
        'Переменная окружения HOME не задана — некуда сохранять данные.',
      );
    }

    String pick(String variable, String fallback) {
      final value = env[variable];
      // XDG требует игнорировать относительные пути в этих переменных.
      if (value == null || value.isEmpty || !p.isAbsolute(value)) {
        return p.join(home, fallback);
      }
      return value;
    }

    return AppPaths(
      configHome: p.join(pick('XDG_CONFIG_HOME', '.config'), 'vaultkeeper'),
      dataHome: p.join(
        pick('XDG_DATA_HOME', p.join('.local', 'share')),
        'vaultkeeper',
      ),
    );
  }

  /// `~/.config/vaultkeeper`
  final String configHome;

  /// `~/.local/share/vaultkeeper`
  final String dataHome;

  /// Нестандартное место хранения бэкап-репозиториев (настраивается
  /// пользователем — например, чтобы держать их на другом диске).
  final String? reposRootOverride;

  /// Те же пути, но с другим корнем для бэкап-репозиториев.
  AppPaths withReposRoot(String? root) => AppPaths(
    configHome: configHome,
    dataHome: dataHome,
    reposRootOverride: root,
  );

  String get configFile => p.join(configHome, 'config.json');

  String get databaseFile => p.join(dataHome, 'vaultkeeper.db');

  String get logsDir => p.join(dataHome, 'logs');

  String get reposDir => reposRootOverride ?? p.join(dataHome, 'repos');

  /// Каталог бэкап-репозитория конкретного хранилища.
  String repoDir(String vaultId) => p.join(reposDir, vaultId);

  /// git-директория. Намеренно называется `git`, а не `.git`, чтобы её нельзя
  /// было спутать с репозиторием пользователя внутри хранилища.
  String gitDir(String vaultId) => p.join(repoDir(vaultId), 'git');

  /// Файл исключений (`core.excludesFile`). Лежит вне хранилища, поэтому
  /// внутри самого хранилища VaultKeeper не создаёт ни одного файла.
  String excludesFile(String vaultId) => p.join(repoDir(vaultId), 'excludes');

  Future<void> ensureDirectories() async {
    for (final dir in <String>[configHome, dataHome, logsDir, reposDir]) {
      await Directory(dir).create(recursive: true);
    }
  }
}

/// Стабильный идентификатор хранилища, производный от его пути.
///
/// Формат: `<читаемое-имя>-<hash>`. Имя нужно, чтобы каталог было видно глазами,
/// хеш — чтобы два разных хранилища с одинаковым именем не столкнулись.
String vaultIdForPath(String vaultPath) {
  final normalized = p.normalize(p.absolute(vaultPath));
  final name = p
      .basename(normalized)
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9._-]+'), '-');
  final trimmed = name.replaceAll(RegExp(r'^-+|-+$'), '');
  final slug = trimmed.isEmpty ? 'vault' : trimmed;
  return '$slug-${_fnv1a64(normalized)}';
}

/// FNV-1a 64-bit. Хеш нужен только для различения путей, не криптографический,
/// поэтому обходимся без зависимости от `crypto`.
String _fnv1a64(String input) {
  var hash = BigInt.parse('cbf29ce484222325', radix: 16);
  final prime = BigInt.parse('100000001b3', radix: 16);
  final mask = BigInt.parse('ffffffffffffffff', radix: 16);

  for (final byte in utf8.encode(input)) {
    hash = (hash ^ BigInt.from(byte)) * prime & mask;
  }
  return hash.toRadixString(16).padLeft(16, '0');
}
