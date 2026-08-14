// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'package:path/path.dart' as p;

import '../git/backup_repo.dart';
import '../vault/markdown_words.dart';

/// Метрики одной группы (расширения или каталога).
class GroupMetric {
  const GroupMetric({
    required this.name,
    required this.fileCount,
    required this.totalBytes,
    this.wordCount = 0,
  });

  final String name;
  final int fileCount;
  final int totalBytes;
  final int wordCount;
}

/// Состояние хранилища на момент одного коммита.
class CommitStats {
  const CommitStats({
    required this.totalBytes,
    required this.fileCount,
    required this.wordCount,
    required this.markdownFileCount,
    required this.byExtension,
    required this.byDirectory,
  });

  final int totalBytes;
  final int fileCount;
  final int wordCount;
  final int markdownFileCount;

  /// Разбивка по расширениям (без точки, в нижнем регистре).
  final List<GroupMetric> byExtension;

  /// Разбивка по каталогам первого уровня. Пустое имя — корень хранилища.
  final List<GroupMetric> byDirectory;
}

/// Считает метрики состояния хранилища по коммиту бэкапа.
///
/// Между коммитами переиспользует уже посчитанные слова: git адресует объекты
/// по содержимому, поэтому одинаковый SHA блоба означает буквально тот же
/// текст. За год ежедневных бэкапов заново считается лишь то, что менялось.
class StatsCollector {
  StatsCollector(this.repository, {this.maxWordCacheEntries = 200000});

  /// Файлы, для которых считаются слова.
  static const Set<String> markdownExtensions = <String>{'md', 'markdown'};

  final BackupRepository repository;

  /// Ограничение кэша слов, чтобы индексация длинной истории не съела память.
  final int maxWordCacheEntries;

  final Map<String, int> _wordsByBlob = <String, int>{};

  Future<CommitStats> collect(String commitSha) async {
    final entries = await repository.listTree(commitSha);

    final files = entries
        .where((entry) => !entry.isGitlink)
        .toList(growable: false);

    // Символические ссылки — это указатели, а не текст: в размер и число файлов
    // они входят, в подсчёт слов нет.
    final markdown = files
        .where((entry) => !entry.isSymlink && _isMarkdown(entry.path))
        .toList(growable: false);

    final wordsByPath = await _countWords(markdown);

    var totalBytes = 0;
    var totalWords = 0;
    final extensions = <String, _Accumulator>{};
    final directories = <String, _Accumulator>{};

    for (final entry in files) {
      final words = wordsByPath[entry.path] ?? 0;
      totalBytes += entry.sizeBytes;
      totalWords += words;

      extensions
          .putIfAbsent(_extensionOf(entry.path), _Accumulator.new)
          .add(bytes: entry.sizeBytes, words: words);
      directories
          .putIfAbsent(_topLevelDirectoryOf(entry.path), _Accumulator.new)
          .add(bytes: entry.sizeBytes, words: words);
    }

    return CommitStats(
      totalBytes: totalBytes,
      fileCount: files.length,
      wordCount: totalWords,
      markdownFileCount: markdown.length,
      byExtension: _toMetrics(extensions),
      byDirectory: _toMetrics(directories),
    );
  }

  /// Считает слова во всех markdown-файлах коммита.
  Future<Map<String, int>> _countWords(List<TreeEntry> markdown) async {
    final unknown = <String>{
      for (final entry in markdown)
        if (!_wordsByBlob.containsKey(entry.objectSha)) entry.objectSha,
    };

    if (unknown.isNotEmpty) {
      final blobs = await repository.readBlobs(unknown.toList(growable: false));
      for (final blob in blobs.entries) {
        if (_wordsByBlob.length >= maxWordCacheEntries) {
          _wordsByBlob.clear();
        }
        _wordsByBlob[blob.key] = countMarkdownWords(blob.value);
      }
    }

    return <String, int>{
      for (final entry in markdown)
        entry.path: _wordsByBlob[entry.objectSha] ?? 0,
    };
  }

  static bool _isMarkdown(String path) =>
      markdownExtensions.contains(_extensionOf(path));

  static String _extensionOf(String path) {
    final extension = p.extension(path);
    return extension.isEmpty ? '' : extension.substring(1).toLowerCase();
  }

  static String _topLevelDirectoryOf(String path) {
    final separator = path.indexOf('/');
    return separator <= 0 ? '' : path.substring(0, separator);
  }

  static List<GroupMetric> _toMetrics(Map<String, _Accumulator> source) {
    final metrics = source.entries
        .map(
          (entry) => GroupMetric(
            name: entry.key,
            fileCount: entry.value.files,
            totalBytes: entry.value.bytes,
            wordCount: entry.value.words,
          ),
        )
        .toList();
    metrics.sort((a, b) => b.totalBytes.compareTo(a.totalBytes));
    return metrics;
  }
}

class _Accumulator {
  int files = 0;
  int bytes = 0;
  int words = 0;

  void add({required int bytes, required int words}) {
    files++;
    this.bytes += bytes;
    this.words += words;
  }
}
