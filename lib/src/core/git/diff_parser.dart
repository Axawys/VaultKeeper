// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

/// Тип строки в построчном сравнении.
enum DiffLineKind {
  /// Строка не менялась, показана для контекста.
  context,

  /// Строка добавлена.
  added,

  /// Строка удалена.
  removed,
}

/// Одна строка сравнения.
class DiffLine {
  const DiffLine({
    required this.kind,
    required this.text,
    this.oldNumber,
    this.newNumber,
    this.modified = false,
  });

  final DiffLineKind kind;
  final String text;

  /// Строка не появилась и не исчезла, а изменилась: удаление, за которым
  /// сразу идёт добавление. Git такого понятия не знает и печатает пару
  /// «минус, плюс», но для чтения важно отличать правку от вставки.
  final bool modified;

  DiffLine _asModified() => DiffLine(
    kind: kind,
    text: text,
    oldNumber: oldNumber,
    newNumber: newNumber,
    modified: true,
  );

  /// Номер строки в прежней версии; `null` у добавленных строк.
  final int? oldNumber;

  /// Номер строки в новой версии; `null` у удалённых строк.
  final int? newNumber;
}

/// Кусок сравнения — участок файла вокруг изменений.
class DiffHunk {
  const DiffHunk({required this.header, required this.lines});

  /// Строка вида `@@ -12,7 +12,9 @@`, как её печатает git.
  final String header;

  final List<DiffLine> lines;
}

/// Построчное сравнение одного файла.
class FileDiff {
  const FileDiff({
    required this.path,
    required this.hunks,
    this.previousPath,
    this.isBinary = false,
  });

  /// Пустое сравнение: файл не изменился либо изменений нечего показывать.
  const FileDiff.empty(this.path)
    : hunks = const <DiffHunk>[],
      previousPath = null,
      isBinary = false;

  final String path;
  final String? previousPath;
  final List<DiffHunk> hunks;

  /// Бинарный файл — построчно его сравнивать бессмысленно.
  final bool isBinary;

  bool get isEmpty => hunks.isEmpty && !isBinary;

  int get addedLines => _count(DiffLineKind.added);

  int get removedLines => _count(DiffLineKind.removed);

  /// Сколько строк изменено (пары «удалено плюс добавлено»).
  int get modifiedLines => hunks
      .expand((hunk) => hunk.lines)
      .where((line) => line.modified && line.kind == DiffLineKind.added)
      .length;

  int _count(DiffLineKind kind) => hunks
      .expand((hunk) => hunk.lines)
      .where((line) => line.kind == kind)
      .length;
}

final RegExp _hunkHeader = RegExp(
  r'^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@',
);

/// Помечает пары «удалённая строка → добавленная строка» как изменение.
///
/// Подряд идут столько удалений и столько добавлений, сколько есть; в пары
/// складывается ровно совпавшее количество, остальное остаётся чистым
/// удалением или чистым добавлением.
List<DiffLine> _markModified(List<DiffLine> lines) {
  final result = <DiffLine>[...lines];

  var index = 0;
  while (index < result.length) {
    if (result[index].kind != DiffLineKind.removed) {
      index++;
      continue;
    }

    var removedEnd = index;
    while (removedEnd < result.length &&
        result[removedEnd].kind == DiffLineKind.removed) {
      removedEnd++;
    }

    var addedEnd = removedEnd;
    while (addedEnd < result.length &&
        result[addedEnd].kind == DiffLineKind.added) {
      addedEnd++;
    }

    final removedCount = removedEnd - index;
    final addedCount = addedEnd - removedEnd;
    final pairs = removedCount < addedCount ? removedCount : addedCount;

    for (var offset = 0; offset < pairs; offset++) {
      result[index + offset] = result[index + offset]._asModified();
      result[removedEnd + offset] = result[removedEnd + offset]._asModified();
    }

    index = addedEnd > index ? addedEnd : index + 1;
  }

  return result;
}

/// Разбирает вывод `git diff` в унифицированном формате.
///
/// Формат стабилен и прост, поэтому собственный разбор надёжнее зависимости:
/// нужны только номера строк и признак добавления или удаления.
FileDiff parseUnifiedDiff(String raw, {required String path}) {
  if (raw.trim().isEmpty) {
    return FileDiff.empty(path);
  }

  final hunks = <DiffHunk>[];
  var isBinary = false;
  String? previousPath;

  List<DiffLine>? currentLines;
  var currentHeader = '';
  var oldNumber = 0;
  var newNumber = 0;

  void closeHunk() {
    if (currentLines != null && currentLines!.isNotEmpty) {
      hunks.add(
        DiffHunk(header: currentHeader, lines: _markModified(currentLines!)),
      );
    }
    currentLines = null;
  }

  final rawLines = raw.split('\n');
  // Вывод git заканчивается переводом строки, из-за которого split даёт лишний
  // пустой элемент. Без этого в конце каждого сравнения появлялась бы
  // несуществующая пустая строка.
  if (rawLines.isNotEmpty && rawLines.last.isEmpty) {
    rawLines.removeLast();
  }

  for (final line in rawLines) {
    if (line.startsWith('Binary files') ||
        line.startsWith('GIT binary patch')) {
      isBinary = true;
      continue;
    }
    if (line.startsWith('rename from ')) {
      previousPath = line.substring('rename from '.length);
      continue;
    }

    final hunkMatch = _hunkHeader.firstMatch(line);
    if (hunkMatch != null) {
      closeHunk();
      oldNumber = int.parse(hunkMatch.group(1)!);
      newNumber = int.parse(hunkMatch.group(3)!);
      currentHeader = line;
      currentLines = <DiffLine>[];
      continue;
    }

    // Всё до первого `@@` — служебные строки заголовка файла.
    if (currentLines == null) {
      continue;
    }

    if (line.startsWith('\\')) {
      // `\ No newline at end of file` — к содержимому не относится.
      continue;
    }
    if (line.isEmpty) {
      // Пустая строка внутри куска — это неизменившаяся пустая строка.
      currentLines!.add(
        DiffLine(
          kind: DiffLineKind.context,
          text: '',
          oldNumber: oldNumber++,
          newNumber: newNumber++,
        ),
      );
      continue;
    }

    final text = line.substring(1);
    switch (line[0]) {
      case '+':
        currentLines!.add(
          DiffLine(
            kind: DiffLineKind.added,
            text: text,
            newNumber: newNumber++,
          ),
        );
      case '-':
        currentLines!.add(
          DiffLine(
            kind: DiffLineKind.removed,
            text: text,
            oldNumber: oldNumber++,
          ),
        );
      case ' ':
        currentLines!.add(
          DiffLine(
            kind: DiffLineKind.context,
            text: text,
            oldNumber: oldNumber++,
            newNumber: newNumber++,
          ),
        );
      default:
        // `diff --git`, `index`, `---`, `+++` и прочее — не содержимое.
        break;
    }
  }

  closeHunk();

  return FileDiff(
    path: path,
    previousPath: previousPath,
    hunks: hunks,
    isBinary: isBinary,
  );
}
