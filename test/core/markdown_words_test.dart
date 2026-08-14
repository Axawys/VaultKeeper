// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'package:test/test.dart';
import 'package:vaultkeeper/src/core/vault/markdown_words.dart';

void main() {
  test('обычный текст считается по словам', () {
    expect(countMarkdownWords('Привет мир, это заметка.'), 4);
  });

  test('пустой файл — ноль слов', () {
    expect(countMarkdownWords(''), 0);
    expect(countMarkdownWords('   \n\n  '), 0);
  });

  test('разметка заголовков и списков не считается', () {
    const source = '''
# Заголовок

- пункт один
- пункт два

1. первый
2. второй
''';
    expect(countMarkdownWords(source), 7);
  });

  test('YAML-фронтматтер исключается', () {
    const source = '''
---
tags: [идеи, проекты]
created: 2026-08-14
---

Текст заметки.
''';
    expect(countMarkdownWords(source), 2);
  });

  test('блоки кода не считаются', () {
    const source = '''
Вот пример:

```dart
void main() {
  print('очень много слов внутри кода');
}
```

Конец.
''';
    expect(countMarkdownWords(source), 3);
  });

  test('инлайн-код не считается', () {
    expect(countMarkdownWords('Используй `flutter build linux` для сборки'), 3);
  });

  test('в ссылке считается только текст, но не URL', () {
    expect(
      countMarkdownWords(
        'Смотри [документацию](https://docs.flutter.dev/get-started)',
      ),
      2,
    );
  });

  test('вики-ссылка считается по отображаемому тексту', () {
    expect(countMarkdownWords('См. [[Заметка о проекте]]'), 4);
    expect(countMarkdownWords('См. [[длинное-имя-файла|краткий алиас]]'), 3);
  });

  test('вложения и изображения не считаются', () {
    expect(countMarkdownWords('Схема: ![[architecture.png]] понятна'), 2);
    expect(countMarkdownWords('Скрин ![подпись картинки](img/a.png) тут'), 2);
  });

  test('выделение не разрывает и не удваивает слова', () {
    expect(countMarkdownWords('Это **важное** и *нужное* слово'), 5);
    expect(countMarkdownWords('Это ==выделено== и ~~зачёркнуто~~'), 4);
  });

  test('теги Obsidian не считаются словами', () {
    expect(countMarkdownWords('Заметка про отпуск #путешествия/лето #идеи'), 3);
  });

  test('таблица считается по содержимому ячеек', () {
    const source = '''
| Колонка | Значение |
|---------|----------|
| первая  | сто      |
''';
    expect(countMarkdownWords(source), 4);
  });

  test('цитаты и HTML-комментарии обрабатываются', () {
    expect(
      countMarkdownWords(
        '> Цитата из книги\n\n<!-- скрытый комментарий -->\nТекст',
      ),
      4,
    );
  });

  test('формулы не считаются', () {
    expect(countMarkdownWords(r'Формула $E = mc^2$ известна всем'), 3);
  });

  test('текст вложенных списков не теряется', () {
    // Вложенные пункты в Obsidian выглядят как отступ в четыре пробела —
    // их нельзя принимать за блок кода.
    const source = '''
- верхний пункт
    - вложенный пункт списка
        - совсем глубокий пункт
''';
    expect(countMarkdownWords(source), 8);
  });

  test('незакрытый блок кода не считается до конца файла', () {
    expect(
      countMarkdownWords('Начало текста\n\n```\nкод без закрытия\nещё код\n'),
      2,
    );
  });

  test('число считается словом, а одинокая пунктуация — нет', () {
    expect(countMarkdownWords('Осталось 5 дней — точно.'), 4);
  });
}
