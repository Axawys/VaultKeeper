// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'dart:io';

import 'package:path/path.dart' as p;

/// Межпроцессная блокировка на файле.
///
/// Нужна потому, что бэкап одного и того же хранилища могут одновременно
/// запустить два процесса: GUI (кнопкой «Сделать бэкап сейчас») и CLI-бинарник,
/// поднятый systemd-таймером. Одновременная работа с одним индексом git
/// приводит к ошибкам `index.lock` и частично записанным коммитам.
class ProcessLock {
  ProcessLock._(this._handle, this.path);

  final RandomAccessFile _handle;
  final String path;

  /// Блокировки, удерживаемые этим процессом.
  ///
  /// Одной блокировки ОС мало: POSIX-локи принадлежат процессу, а не файловому
  /// дескриптору, поэтому второй захват изнутри того же процесса прошёл бы
  /// успешно. На практике это двойной клик по «Сделать бэкап сейчас».
  static final Set<String> _heldByThisProcess = <String>{};

  /// Пытается взять эксклюзивную блокировку.
  ///
  /// Возвращает `null`, если её удерживает другой процесс — вызывающий код сам
  /// решает, подождать или сообщить пользователю, что бэкап уже идёт.
  static Future<ProcessLock?> tryAcquire(String path) async {
    final file = File(path);
    await file.parent.create(recursive: true);

    final key = p.normalize(file.absolute.path);
    if (!_heldByThisProcess.add(key)) {
      return null;
    }
    // append, а не write: файл нельзя обрезать до того, как блокировка взята,
    // иначе можно затереть содержимое, записанное живым владельцем.
    final handle = await file.open(mode: FileMode.append);

    try {
      // Блокировка операционной системы, а не «файл-флаг»: она снимается
      // автоматически, если процесс упал или был убит. `FileLock.exclusive`
      // не ждёт освобождения, а сразу сообщает, что файл занят.
      await handle.lock(FileLock.exclusive);
    } on FileSystemException {
      _heldByThisProcess.remove(key);
      await handle.close();
      return null;
    }

    final lock = ProcessLock._(handle, key);
    await lock._writeOwner();
    return lock;
  }

  /// Кто держит блокировку — для диагностики по логам.
  Future<void> _writeOwner() async {
    await _handle.truncate(0);
    // Файл открыт в режиме дописывания, и позиция после открытия стоит в конце
    // прежнего содержимого. Без явного возврата в начало запись уходит за
    // обрезанный конец, оставляя перед собой дыру из нулей, — и файл рос бы на
    // длину записи при каждом захвате.
    await _handle.setPosition(0);
    await _handle.writeString('$pid\n${DateTime.now().toIso8601String()}\n');
    await _handle.flush();
  }

  Future<void> release() async {
    _heldByThisProcess.remove(path);
    try {
      await _handle.unlock();
    } on FileSystemException {
      // Файл мог быть удалён извне — блокировка всё равно снимется с закрытием.
    }
    await _handle.close();
  }

  /// Выполняет [action] под блокировкой, гарантированно снимая её после.
  static Future<T?> withLock<T>(
    String path,
    Future<T> Function() action,
  ) async {
    final lock = await tryAcquire(path);
    if (lock == null) {
      return null;
    }
    try {
      return await action();
    } finally {
      await lock.release();
    }
  }
}
