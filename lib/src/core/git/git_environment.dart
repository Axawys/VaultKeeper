// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'git_exceptions.dart';
import 'git_runner.dart';

/// Минимальная версия git.
///
/// 2.32 — из-за `GIT_CONFIG_GLOBAL`, которым бэкап изолируется от
/// пользовательского `~/.gitconfig`.
const String kMinimumGitVersion = '2.32.0';

/// Сведения об установленном git.
class GitInstallation {
  const GitInstallation({required this.version, required this.rawVersion});

  final List<int> version;
  final String rawVersion;

  String get versionString => version.join('.');
}

/// Проверяет, что git установлен и достаточно свежий.
///
/// Вызывается при старте GUI и в начале каждой CLI-операции.
Future<GitInstallation> checkGitInstallation({
  GitRunner runner = const GitRunner(),
}) async {
  final result = await runner.run(
    <String>['--version'],
    timeout: const Duration(seconds: 15),
    allowFailure: true,
    // Версию спрашиваем вне какого-либо репозитория.
    workingDirectory: '.',
  );

  if (!result.isSuccess) {
    throw const GitNotInstalledException();
  }

  final raw = result.stdout.trim();
  final version = _parseVersion(raw);
  if (version == null) {
    throw const GitNotInstalledException();
  }

  if (_compare(version, _parseVersion('git version $kMinimumGitVersion')!) <
      0) {
    throw GitTooOldException(version.join('.'), kMinimumGitVersion);
  }

  return GitInstallation(version: version, rawVersion: raw);
}

/// Разбирает `git version 2.51.0` (и варианты вроде `2.39.3 (Apple Git-145)`).
List<int>? _parseVersion(String raw) {
  final match = RegExp(r'(\d+)\.(\d+)(?:\.(\d+))?').firstMatch(raw);
  if (match == null) {
    return null;
  }
  return <int>[
    int.parse(match.group(1)!),
    int.parse(match.group(2)!),
    int.tryParse(match.group(3) ?? '0') ?? 0,
  ];
}

int _compare(List<int> a, List<int> b) {
  for (var i = 0; i < 3; i++) {
    final diff = a[i] - b[i];
    if (diff != 0) {
      return diff;
    }
  }
  return 0;
}
