// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'dart:convert';
import 'dart:io';

/// Небольшой запасной список на случай, если fontconfig недоступен.
const List<String> kFallbackFontFamilies = <String>[
  'Cantarell',
  'DejaVu Sans',
  'Liberation Sans',
  'Noto Sans',
  'Ubuntu',
];

/// Семейства шрифтов, установленные в системе.
///
/// Берутся из fontconfig: Flutter на Linux рисует текст через него же, поэтому
/// любое имя из этого списка гарантированно будет найдено. Собственные шрифты
/// в приложение не встраиваются — это лишние мегабайты ради того, что в системе
/// уже есть.
Future<List<String>> systemFontFamilies() async {
  final ProcessResult result;
  try {
    result = await Process.run('fc-list', <String>[':', 'family']);
  } on ProcessException {
    return kFallbackFontFamilies;
  }

  if (result.exitCode != 0) {
    return kFallbackFontFamilies;
  }

  final families = <String>{};
  for (final line in const LineSplitter().convert('${result.stdout}')) {
    // Строка содержит все псевдонимы семейства через запятую; берём первый —
    // он же каноническое имя.
    final name = line.split(',').first.trim();
    if (name.isEmpty || name.startsWith('.')) {
      continue;
    }
    families.add(name);
  }

  if (families.isEmpty) {
    return kFallbackFontFamilies;
  }

  final sorted = families.toList()
    ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  return sorted;
}
