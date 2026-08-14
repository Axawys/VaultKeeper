// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'dart:io';

import 'package:path/path.dart' as p;

/// Имя CLI-бинарника, который вызывает systemd-таймер.
const String kCliExecutableName = 'vaultkeeper_cli';

/// Ищет CLI-бинарник для systemd-таймера.
///
/// Брать `Platform.resolvedExecutable` нельзя: в GUI это бинарник Flutter-
/// приложения, который не понимает `--backup-now`. Нужен именно отдельный
/// консольный бинарник из `dart build cli`.
///
/// Возвращает `null`, если найти не удалось — интерфейс тогда объясняет, как
/// его собрать, и предлагает указать путь вручную.
String? findCliExecutable({
  String? appExecutable,
  Directory? workingDirectory,
}) {
  final appDir = p.dirname(appExecutable ?? Platform.resolvedExecutable);
  final cwd = (workingDirectory ?? Directory.current).path;

  final candidates = <String>[
    // Рядом с приложением — так выглядит собранный дистрибутив.
    p.join(appDir, kCliExecutableName),
    p.join(appDir, 'cli', kCliExecutableName),
    p.join(appDir, 'lib', kCliExecutableName),
    // Результат `dart build cli` при запуске из исходников.
    p.join(cwd, 'build', 'cli', 'bundle', 'bin', kCliExecutableName),
    p.join(
      appDir,
      '..',
      '..',
      '..',
      '..',
      'cli',
      'bundle',
      'bin',
      kCliExecutableName,
    ),
    // Установлен в систему.
    '/usr/local/bin/$kCliExecutableName',
    '/usr/bin/$kCliExecutableName',
  ];

  for (final candidate in candidates) {
    final normalized = p.normalize(candidate);
    if (File(normalized).existsSync()) {
      return normalized;
    }
  }
  return null;
}
