// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'dart:io';

import 'package:path/path.dart' as p;

import '../git/git_exceptions.dart';

/// Результат обхода хранилища.
class VaultScanResult {
  const VaultScanResult({
    required this.fileCount,
    required this.totalBytes,
    required this.nestedRepositories,
    required this.symlinks,
    required this.hasOwnGitAtRoot,
    required this.unreadablePaths,
  });

  final int fileCount;
  final int totalBytes;

  /// Относительные пути каталогов, которые сами являются git-репозиториями.
  final List<String> nestedRepositories;

  /// Относительные пути символических ссылок.
  final List<String> symlinks;

  /// В корне хранилища есть собственный `.git` пользователя.
  final bool hasOwnGitAtRoot;

  /// Пути, которые не удалось прочитать (нет прав, битая ссылка).
  final List<String> unreadablePaths;

  bool get hasWarnings =>
      nestedRepositories.isNotEmpty || unreadablePaths.isNotEmpty;
}

/// Обходит хранилище: считает файлы и находит то, что требует особого
/// обращения при бэкапе.
///
/// Символические ссылки не разыменовываются — так исключены циклы и выход за
/// пределы хранилища. Git сохранит их как ссылки, а не как содержимое.
///
/// Операция тяжёлая для больших хранилищ и рассчитана на запуск в изоляте.
Future<VaultScanResult> scanVault(String vaultPath) async {
  final root = Directory(vaultPath);
  if (!root.existsSync()) {
    throw VaultNotFoundException(vaultPath);
  }

  var fileCount = 0;
  var totalBytes = 0;
  final nestedRepositories = <String>[];
  final symlinks = <String>[];
  final unreadable = <String>[];
  var hasOwnGitAtRoot = false;

  final rootPath = p.normalize(root.absolute.path);
  final queue = <String>[rootPath];
  while (queue.isNotEmpty) {
    final currentPath = queue.removeLast();
    final isRoot = currentPath == rootPath;

    final List<FileSystemEntity> entries;
    try {
      entries = Directory(currentPath).listSync(followLinks: false);
    } on FileSystemException {
      unreadable.add(p.relative(currentPath, from: rootPath));
      continue;
    }

    // Каталог, содержащий `.git`, — самостоятельный репозиторий. В корне это
    // репозиторий пользователя (например, для синхронизации), глубже — вложенный
    // репозиторий, который git попытался бы записать как подмодуль.
    final isRepository = entries.any(
      (entity) => p.basename(entity.path) == '.git',
    );
    if (isRepository && !isRoot) {
      nestedRepositories.add(p.relative(currentPath, from: rootPath));
      continue;
    }
    if (isRepository && isRoot) {
      hasOwnGitAtRoot = true;
    }

    for (final entity in entries) {
      final name = p.basename(entity.path);
      if (entity is Link) {
        symlinks.add(p.relative(entity.path, from: rootPath));
        continue;
      }
      if (entity is Directory) {
        // Собственную git-директорию пользователя не обходим: она не бэкапится.
        if (name == '.git') {
          continue;
        }
        queue.add(entity.path);
        continue;
      }
      if (entity is File) {
        try {
          totalBytes += entity.lengthSync();
          fileCount++;
        } on FileSystemException {
          unreadable.add(p.relative(entity.path, from: rootPath));
        }
      }
    }
  }

  nestedRepositories.sort();
  symlinks.sort();
  unreadable.sort();

  return VaultScanResult(
    fileCount: fileCount,
    totalBytes: totalBytes,
    nestedRepositories: nestedRepositories,
    symlinks: symlinks,
    hasOwnGitAtRoot: hasOwnGitAtRoot,
    unreadablePaths: unreadable,
  );
}
