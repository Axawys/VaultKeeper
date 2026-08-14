// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'dart:io';

import 'package:logging/logging.dart';
import 'package:test/test.dart';
import 'package:vaultkeeper/src/core/logging/app_logger.dart';

void main() {
  late Directory sandbox;
  late AppLogger logger;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('vaultkeeper_log_');
    logger = await AppLogger.attach(
      logsDir: sandbox.path,
      source: 'test',
      alsoStdout: false,
    );
  });

  tearDown(() async {
    await logger.detach();
    if (sandbox.existsSync()) {
      await sandbox.delete(recursive: true);
    }
  });

  test('пишет запись с уровнем, источником и текстом', () {
    Logger('backup').info('бэкап создан');

    final content = File(logger.logFilePath).readAsStringSync();
    expect(content, contains('[INFO]'));
    expect(content, contains('[test]'));
    expect(content, contains('backup: бэкап создан'));
  });

  test('записывает ошибку вместе с сообщением', () {
    Logger('backup').severe('сбой', StateError('репозиторий повреждён'));

    expect(
      File(logger.logFilePath).readAsStringSync(),
      contains('репозиторий повреждён'),
    );
  });

  test('ротация не даёт логу расти бесконечно', () {
    // Порог ротации — 2 МиБ; пишем заведомо больше.
    final chunk = 'x' * 4096;
    for (var i = 0; i < 700; i++) {
      Logger('backup').info(chunk);
    }

    expect(File('${logger.logFilePath}.1').existsSync(), isTrue);
    expect(File(logger.logFilePath).lengthSync(), lessThan(2 * 1024 * 1024));
  });
}
