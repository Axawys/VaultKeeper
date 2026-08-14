// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:vaultkeeper/src/core/scheduler/systemd_installer.dart';

void main() {
  late Directory sandbox;
  late String unitDirectory;
  late String executable;
  late List<List<String>> executed;

  /// Подменяет systemctl: тесты не должны трогать реальные юниты пользователя.
  Future<ProcessResult> fakeSystemctl(
    String command,
    List<String> arguments,
  ) async {
    executed.add(<String>[command, ...arguments]);
    if (arguments.contains('is-enabled')) {
      return ProcessResult(0, 0, 'enabled\n', '');
    }
    if (arguments.contains('is-active')) {
      return ProcessResult(0, 0, 'active\n', '');
    }
    if (arguments.contains('list-timers')) {
      return ProcessResult(
        0,
        0,
        '[{"next":1786000000000000,"last":1785900000000000}]',
        '',
      );
    }
    return ProcessResult(0, 0, '', '');
  }

  SystemdInstaller installer({CommandRunner? runner, String? vault}) =>
      SystemdInstaller(
        unitDirectory: unitDirectory,
        executablePath: executable,
        vaultPath: vault ?? p.join(sandbox.path, 'Мои заметки'),
        runCommand: runner ?? fakeSystemctl,
      );

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('vaultkeeper_systemd_');
    unitDirectory = p.join(sandbox.path, 'systemd', 'user');
    executable = p.join(sandbox.path, 'vaultkeeper-cli');
    File(executable).writeAsStringSync('#!/bin/sh\n');
    executed = <List<String>>[];
  });

  tearDown(() async {
    if (sandbox.existsSync()) {
      await sandbox.delete(recursive: true);
    }
  });

  group('содержимое юнитов', () {
    test('service вызывает бинарник с путём к хранилищу', () {
      final content = installer().renderService();

      expect(content, contains('Type=oneshot'));
      expect(content, contains('--backup-now'));
      expect(content, contains('"${p.join(sandbox.path, 'Мои заметки')}"'));
    });

    test('путь с пробелами берётся в кавычки', () {
      final content = installer(
        vault: '/home/u/Мои заметки/vault',
      ).renderService();

      expect(content, contains('--vault="/home/u/Мои заметки/vault"'));
    });

    test('timer догоняет пропущенный запуск и имеет разброс', () {
      final content = installer().renderTimer();

      expect(content, contains('OnCalendar=daily'));
      // Без Persistent бэкап терялся бы каждый раз, когда компьютер был
      // выключен в назначенное время.
      expect(content, contains('Persistent=true'));
      expect(content, contains('RandomizedDelaySec'));
      expect(content, contains('WantedBy=timers.target'));
    });
  });

  group('установка', () {
    test('пишет оба юнита и включает таймер', () async {
      await installer().install();

      expect(File(p.join(unitDirectory, kServiceUnit)).existsSync(), isTrue);
      expect(File(p.join(unitDirectory, kTimerUnit)).existsSync(), isTrue);
      expect(executed.map((c) => c.join(' ')), <String>[
        'systemctl --user --version',
        'systemctl --user daemon-reload',
        'systemctl --user enable --now $kTimerUnit',
      ]);
    });

    test('без бинарника отказывается с понятным сообщением', () async {
      File(executable).deleteSync();

      await expectLater(
        installer().install(),
        throwsA(
          isA<SystemdUnavailableException>().having(
            (e) => e.userMessage,
            'сообщение',
            contains('dart build cli'),
          ),
        ),
      );
    });

    test('без systemd в системе — понятная ошибка, а не падение', () async {
      Future<ProcessResult> noSystemd(String command, List<String> arguments) =>
          throw const ProcessException(
            'systemctl',
            <String>[],
            'нет такого файла',
            2,
          );

      await expectLater(
        installer(runner: noSystemd).install(),
        throwsA(
          isA<SystemdUnavailableException>().having(
            (e) => e.userMessage,
            'сообщение',
            contains('не найден systemd'),
          ),
        ),
      );
    });
  });

  group('удаление', () {
    test('выключает таймер и убирает файлы', () async {
      await installer().install();
      executed.clear();

      await installer().uninstall();

      expect(File(p.join(unitDirectory, kTimerUnit)).existsSync(), isFalse);
      expect(File(p.join(unitDirectory, kServiceUnit)).existsSync(), isFalse);
      expect(executed.any((c) => c.contains('disable')), isTrue);
    });

    test('повторное удаление не считается ошибкой', () async {
      await installer().uninstall();

      expect(installer().uninstall(), completes);
    });
  });

  group('состояние', () {
    test('без установленных юнитов — выключено', () async {
      final status = await installer().status();

      expect(status.installed, isFalse);
      expect(status.isWorking, isFalse);
    });

    test('после установки читает расписание', () async {
      await installer().install();

      final status = await installer().status();

      expect(status.isWorking, isTrue);
      expect(
        status.nextRun,
        DateTime.fromMicrosecondsSinceEpoch(1786000000000000),
      );
      expect(
        status.lastRun,
        DateTime.fromMicrosecondsSinceEpoch(1785900000000000),
      );
    });
  });
}
