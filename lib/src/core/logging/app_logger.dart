// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'dart:async';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

/// Файловый лог операций бэкапа и отката.
///
/// Пишет и в файл, и в stdout (последнее видно при запуске из терминала и
/// попадает в journal, когда приложение запущено systemd-таймером).
class AppLogger {
  AppLogger._(this._file, this._subscription);

  static const int _maxBytes = 2 * 1024 * 1024;
  static const int _keepRotated = 3;

  final File _file;
  final StreamSubscription<LogRecord> _subscription;

  /// Подключает запись логов в `<logsDir>/vaultkeeper.log`.
  ///
  /// [source] различает, откуда пришла операция: `gui` или `cli`.
  static Future<AppLogger> attach({
    required String logsDir,
    required String source,
    Level level = Level.INFO,
    bool alsoStdout = true,
  }) async {
    await Directory(logsDir).create(recursive: true);
    final file = File(p.join(logsDir, 'vaultkeeper.log'));

    Logger.root.level = level;
    // Подписка живёт столько же, сколько сам логгер, и снимается в detach().
    // ignore: cancel_subscriptions
    final subscription = Logger.root.onRecord.listen((record) {
      final line = _format(record, source);
      try {
        _rotateIfNeeded(file);
        file.writeAsStringSync('$line\n', mode: FileMode.append, flush: true);
      } on FileSystemException {
        // Логирование не должно ронять бэкап: если писать некуда, продолжаем.
      }
      if (alsoStdout) {
        stdout.writeln(line);
      }
    });

    return AppLogger._(file, subscription);
  }

  String get logFilePath => _file.path;

  Future<void> detach() => _subscription.cancel();

  static String _format(LogRecord record, String source) {
    final buffer = StringBuffer()
      ..write(record.time.toIso8601String())
      ..write(' [')
      ..write(record.level.name)
      ..write('] [')
      ..write(source)
      ..write('] ')
      ..write(record.loggerName)
      ..write(': ')
      ..write(record.message);

    if (record.error != null) {
      buffer.write('\n  ошибка: ${record.error}');
    }
    if (record.stackTrace != null) {
      buffer.write('\n${record.stackTrace}');
    }
    return buffer.toString();
  }

  /// Простая ротация по размеру: `.log` → `.log.1` → … → `.log.3`.
  static void _rotateIfNeeded(File file) {
    if (!file.existsSync() || file.lengthSync() < _maxBytes) {
      return;
    }
    final oldest = File('${file.path}.$_keepRotated');
    if (oldest.existsSync()) {
      oldest.deleteSync();
    }
    for (var index = _keepRotated - 1; index >= 1; index--) {
      final source = File('${file.path}.$index');
      if (source.existsSync()) {
        source.renameSync('${file.path}.${index + 1}');
      }
    }
    file.renameSync('${file.path}.1');
  }
}
