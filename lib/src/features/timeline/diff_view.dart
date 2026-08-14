// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'package:flutter/material.dart';

import '../../core/git/diff_parser.dart';

/// Цвета построчного сравнения.
///
/// Зелёный, красный и жёлтый здесь — не украшение, а устоявшийся язык: любой,
/// кто видел diff, читает их без легенды. Задаются полупрозрачными поверх фона,
/// поэтому одинаково работают во всех темах, включая Monokai и OLED.
class DiffColors {
  const DiffColors._();

  static const Color added = Color(0xFF3FB950);
  static const Color removed = Color(0xFFF85149);

  /// Изменённая строка — не добавление и не удаление, поэтому и цвет третий.
  static const Color modified = Color(0xFFD29922);

  static Color accentFor(DiffLine line) {
    if (line.modified) {
      return modified;
    }
    return switch (line.kind) {
      DiffLineKind.added => added,
      DiffLineKind.removed => removed,
      DiffLineKind.context => Colors.transparent,
    };
  }

  static Color backgroundFor(DiffLine line) => line.kind == DiffLineKind.context
      ? Colors.transparent
      : accentFor(line).withValues(alpha: 0.16);
}

/// Строка списка: либо заголовок куска, либо строка файла.
class _Row {
  const _Row.header(this.header) : line = null;

  const _Row.line(this.line) : header = null;

  final String? header;
  final DiffLine? line;
}

/// Построчное сравнение файла — как в IDE.
///
/// Слева номера строк прежней и новой версии, затем знак изменения и сама
/// строка: зелёная у добавленных, красная у удалённых, жёлтая у изменённых.
///
/// Строки строятся лениво: заметка на несколько тысяч строк иначе разом
/// создавала бы тысячи виджетов, и открытие файла подвешивало интерфейс.
class DiffView extends StatelessWidget {
  const DiffView({required this.diff, super.key});

  final FileDiff diff;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (diff.isBinary) {
      return const _Notice(
        icon: Icons.image_outlined,
        text:
            'Бинарный файл — построчно его сравнить нельзя. '
            'В бэкапе он сохранён целиком.',
      );
    }
    if (diff.isEmpty) {
      return const _Notice(
        icon: Icons.check_circle_outline,
        text: 'Содержимое файла не изменилось.',
      );
    }

    final rows = <_Row>[
      for (final hunk in diff.hunks) ...<_Row>[
        _Row.header(hunk.header),
        for (final line in hunk.lines) _Row.line(line),
      ],
    ];

    // Сравнение читают глазами построчно, поэтому текст здесь крупнее
    // мелкого служебного: bodyMedium вместо bodySmall. Общий масштаб
    // интерфейса действует и на него.
    final monospace = theme.textTheme.bodyMedium?.copyWith(
      fontFamily: 'monospace',
      height: 1.5,
    );

    // Выделение на всём списке сразу: SelectableText на каждой строке — это
    // отдельный распознаватель жестов и своя раскладка текста на строку, что
    // и делало открытие большого файла таким тяжёлым.
    return SelectionArea(
      child: ListView.builder(
        primary: false,
        itemCount: rows.length,
        itemBuilder: (context, index) {
          final row = rows[index];
          return row.header != null
              ? _HunkHeader(header: row.header!)
              : _DiffRow(line: row.line!, style: monospace);
        },
      ),
    );
  }
}

class _HunkHeader extends StatelessWidget {
  const _HunkHeader({required this.header});

  final String header;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      width: double.infinity,
      color: theme.colorScheme.surfaceContainerHighest,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Text(
        header,
        style: theme.textTheme.bodySmall?.copyWith(
          fontFamily: 'monospace',
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _DiffRow extends StatelessWidget {
  const _DiffRow({required this.line, required this.style});

  final DiffLine line;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final marker = switch (line.kind) {
      DiffLineKind.added => '+',
      DiffLineKind.removed => '−',
      DiffLineKind.context => ' ',
    };

    final numberStyle = theme.textTheme.bodySmall?.copyWith(
      fontFamily: 'monospace',
      color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
    );

    return Container(
      color: DiffColors.backgroundFor(line),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 48,
            child: Text(
              line.oldNumber?.toString() ?? '',
              textAlign: TextAlign.right,
              style: numberStyle,
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 48,
            child: Text(
              line.newNumber?.toString() ?? '',
              textAlign: TextAlign.right,
              style: numberStyle,
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 16,
            child: Text(
              marker,
              style: style?.copyWith(
                color: DiffColors.accentFor(line),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          // Длинные строки переносятся, а не уезжают за край: горизонтальная
          // прокрутка на весь файл ломала бы разметку строк.
          Expanded(
            child: Text(line.text.isEmpty ? ' ' : line.text, style: style),
          ),
        ],
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.all(24),
      child: Row(
        children: <Widget>[
          Icon(icon, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 12),
          Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
        ],
      ),
    );
  }
}
