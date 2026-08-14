// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

/// Подсчёт слов в markdown-заметке.
///
/// Цель — считать текст, который пользователь написал, а не байты файла:
/// разметка, код и служебные блоки из счёта исключаются. Идеальный разбор
/// markdown здесь не нужен и не окупается — важно, чтобы число было устойчивым
/// и сопоставимым день ко дню.
library;

/// YAML-фронтматтер в начале файла.
final RegExp _frontMatter = RegExp(r'^---\r?\n.*?\r?\n---\r?\n', dotAll: true);

/// Закрытый блок кода: от строки с ``` или ~~~ до парной закрывающей.
final RegExp _fencedCode = RegExp(
  r'^[ \t]*(`{3,}|~{3,})[^\n]*\n[\s\S]*?^[ \t]*\1[ \t]*$',
  multiLine: true,
);

/// Незакрытый блок кода — считаем кодом всё до конца файла.
final RegExp _unterminatedFence = RegExp(
  r'^[ \t]*(?:`{3,}|~{3,})[\s\S]*$',
  multiLine: true,
);

// Отступные блоки кода (четыре пробела) намеренно не вырезаются: в Obsidian
// так почти никто не пишет код, зато ровно так выглядит текст вложенных
// списков. Потерять содержимое вложенных списков хуже, чем изредка посчитать
// пару строк кода.

final RegExp _htmlComment = RegExp(r'<!--.*?-->', dotAll: true);
final RegExp _htmlTag = RegExp(r'</?[A-Za-z][^>]*>');

/// Формулы `$$...$$` и `$...$`.
final RegExp _mathBlock = RegExp(r'\$\$.*?\$\$', dotAll: true);
final RegExp _mathInline = RegExp(r'\$[^\$\n]+\$');

final RegExp _inlineCode = RegExp(r'`[^`\n]*`');

/// Встроенные вложения Obsidian: `![[картинка.png]]`.
final RegExp _embed = RegExp(r'!\[\[[^\]]*\]\]');

/// Вики-ссылки: `[[Заметка]]`, `[[Заметка|текст]]`, `[[Заметка#Раздел]]`.
final RegExp _wikiLink = RegExp(r'\[\[([^\]|]*)(?:\|([^\]]*))?\]\]');

/// Изображения `![alt](url)` — считать нечего.
final RegExp _image = RegExp(r'!\[[^\]]*\]\([^)]*\)');

/// Ссылки `[текст](url)` — остаётся текст.
final RegExp _link = RegExp(r'\[([^\]]*)\]\([^)]*\)');

/// Голые URL.
final RegExp _bareUrl = RegExp(r'https?://\S+');

/// Ссылки-сноски `[текст][метка]` и определения `[метка]: url`.
final RegExp _referenceDefinition = RegExp(
  r'^\s*\[[^\]]+\]:\s*\S+.*$',
  multiLine: true,
);

/// Горизонтальные линейки.
final RegExp _thematicBreak = RegExp(r'^\s*(?:[-*_]\s*){3,}$', multiLine: true);

/// Служебные символы в начале строки: заголовки, цитаты, маркеры списков.
final RegExp _lineMarkers = RegExp(
  r'^[ \t]*(?:#{1,6}\s+|>+\s*|[-*+]\s+(?:\[[ xX]\]\s*)?|\d+[.)]\s+)',
  multiLine: true,
);

/// Разметка выделения и разделители таблиц.
final RegExp _inlineMarkup = RegExp(r'(\*\*|__|\*|_|~~|==|\|)');

/// Строка-разделитель шапки таблицы.
final RegExp _tableDelimiter = RegExp(
  r'^\s*\|?[\s:-]*\|[\s|:-]*$',
  multiLine: true,
);

/// Тег Obsidian `#заметки/идеи` — это метка, а не слово текста.
final RegExp _tag = RegExp(r'(?<=^|\s)#[\w/\-А-Яа-яЁё]+');

/// Токен считается словом, если содержит хотя бы одну букву или цифру.
final RegExp _wordish = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// Возвращает количество слов в тексте markdown-заметки.
int countMarkdownWords(String source) =>
    extractPlainText(source).where(_isWord).length;

/// Очищает markdown до простого текста и разбивает его на токены.
Iterable<String> extractPlainText(String source) {
  var text = source
      .replaceFirst(_frontMatter, ' ')
      .replaceAll(_htmlComment, ' ')
      .replaceAll(_fencedCode, ' ')
      .replaceAll(_unterminatedFence, ' ')
      .replaceAll(_mathBlock, ' ')
      .replaceAll(_referenceDefinition, ' ')
      .replaceAll(_embed, ' ')
      .replaceAll(_image, ' ')
      .replaceAll(_inlineCode, ' ')
      .replaceAll(_mathInline, ' ');

  // У вики-ссылки отображается alias, если он задан, иначе имя заметки.
  text = text.replaceAllMapped(_wikiLink, (match) {
    final alias = match.group(2);
    return ' ${alias == null || alias.isEmpty ? match.group(1) ?? '' : alias} ';
  });

  text = text
      .replaceAllMapped(_link, (match) => ' ${match.group(1) ?? ''} ')
      .replaceAll(_bareUrl, ' ')
      .replaceAll(_htmlTag, ' ')
      .replaceAll(_thematicBreak, ' ')
      .replaceAll(_tableDelimiter, ' ')
      .replaceAll(_lineMarkers, ' ')
      .replaceAll(_tag, ' ')
      .replaceAll(_inlineMarkup, ' ');

  return text.split(RegExp(r'\s+'));
}

bool _isWord(String token) {
  if (token.isEmpty) {
    return false;
  }
  return _wordish.hasMatch(token);
}
