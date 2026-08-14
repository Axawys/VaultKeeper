// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

final Logger _log = Logger('systemd');

/// Имена юнитов пользовательского systemd.
const String kServiceUnit = 'vaultkeeper-backup.service';
const String kTimerUnit = 'vaultkeeper-backup.timer';

/// Как запускать внешнюю команду. Подменяется в тестах, чтобы они не трогали
/// systemd пользователя.
typedef CommandRunner =
    Future<ProcessResult> Function(String executable, List<String> arguments);

Future<ProcessResult> _defaultRunner(
  String executable,
  List<String> arguments,
) => Process.run(executable, arguments);

/// Состояние автоматического бэкапа.
class TimerStatus {
  const TimerStatus({
    required this.installed,
    required this.enabled,
    required this.active,
    this.nextRun,
    this.lastRun,
    this.details = '',
  });

  /// Файлы юнитов лежат на месте.
  final bool installed;

  /// Таймер включён и переживёт перезагрузку.
  final bool enabled;

  /// Таймер сейчас загружен в systemd.
  final bool active;

  final DateTime? nextRun;
  final DateTime? lastRun;

  /// Сырой вывод для показа в настройках, если что-то пошло не так.
  final String details;

  bool get isWorking => installed && enabled && active;
}

/// systemd в системе отсутствует или недоступен.
class SystemdUnavailableException implements Exception {
  const SystemdUnavailableException(this.userMessage);

  final String userMessage;

  @override
  String toString() => 'SystemdUnavailableException: $userMessage';
}

/// Устанавливает и снимает пользовательский таймер ежедневного бэкапа.
///
/// Работает только с `systemctl --user`: пользовательские юниты не требуют
/// root и живут в `~/.config/systemd/user/`.
class SystemdInstaller {
  SystemdInstaller({
    required this.unitDirectory,
    required this.executablePath,
    required this.vaultPath,
    this.runCommand = _defaultRunner,
  });

  /// `~/.config/systemd/user`
  final String unitDirectory;

  /// Путь к CLI-бинарнику, который вызывает таймер.
  final String executablePath;

  final String vaultPath;
  final CommandRunner runCommand;

  String get servicePath => p.join(unitDirectory, kServiceUnit);

  String get timerPath => p.join(unitDirectory, kTimerUnit);

  /// Содержимое `.service`.
  ///
  /// `Type=oneshot`: задача отработала и завершилась, systemd не считает это
  /// сбоем и не пытается перезапускать.
  String renderService() =>
      '''
[Unit]
Description=VaultKeeper — резервное копирование хранилища Obsidian
Documentation=https://github.com/Axawys/VaultKeeper
# Бэкап бессмысленен, если домашний каталог ещё не примонтирован.
After=local-fs.target

[Service]
Type=oneshot
ExecStart=${_quote(executablePath)} --backup-now --vault=${_quote(vaultPath)}
# Бэкап не должен мешать работе: он фоновый и не срочный.
Nice=10
IOSchedulingClass=idle
# Если git завис, лучше пропустить день, чем держать процесс вечно.
TimeoutStartSec=30min
''';

  /// Содержимое `.timer`.
  String renderTimer() =>
      '''
[Unit]
Description=Ежедневный бэкап VaultKeeper
Documentation=https://github.com/Axawys/VaultKeeper

[Timer]
Unit=$kServiceUnit
OnCalendar=daily
# Догнать пропущенный запуск, если компьютер был выключен в назначенное время.
Persistent=true
# Разброс, чтобы бэкап не стартовал ровно в полночь вместе со всем остальным.
RandomizedDelaySec=30min
AccuracySec=1min

[Install]
WantedBy=timers.target
''';

  /// Записывает юниты и включает таймер.
  Future<void> install() async {
    await _ensureSystemd();

    if (!File(executablePath).existsSync()) {
      throw SystemdUnavailableException(
        'Не найден исполняемый файл для автобэкапа: $executablePath. '
        'Соберите его командой dart build cli -o build/cli',
      );
    }

    await Directory(unitDirectory).create(recursive: true);
    await File(servicePath).writeAsString(renderService(), flush: true);
    await File(timerPath).writeAsString(renderTimer(), flush: true);

    await _systemctl(<String>['daemon-reload']);
    await _systemctl(<String>['enable', '--now', kTimerUnit]);
    _log.info('Автобэкап включён: $kTimerUnit');
  }

  /// Выключает таймер и удаляет юниты.
  Future<void> uninstall() async {
    await _ensureSystemd();

    // Ошибки игнорируются: юнита может уже не быть, и это не повод падать.
    await _systemctl(<String>[
      'disable',
      '--now',
      kTimerUnit,
    ], allowFailure: true);

    for (final path in <String>[timerPath, servicePath]) {
      final file = File(path);
      if (file.existsSync()) {
        await file.delete();
      }
    }
    await _systemctl(<String>['daemon-reload'], allowFailure: true);
    _log.info('Автобэкап выключен.');
  }

  /// Текущее состояние таймера.
  Future<TimerStatus> status() async {
    final installed =
        File(timerPath).existsSync() && File(servicePath).existsSync();
    if (!installed) {
      return const TimerStatus(installed: false, enabled: false, active: false);
    }

    final enabled = await _systemctl(<String>[
      'is-enabled',
      kTimerUnit,
    ], allowFailure: true);
    final active = await _systemctl(<String>[
      'is-active',
      kTimerUnit,
    ], allowFailure: true);
    final timers = await _systemctl(<String>[
      'list-timers',
      kTimerUnit,
      '--all',
      '--output=json',
    ], allowFailure: true);

    final schedule = _parseTimerSchedule('${timers.stdout}');

    return TimerStatus(
      installed: true,
      enabled: '${enabled.stdout}'.trim() == 'enabled',
      active: '${active.stdout}'.trim() == 'active',
      nextRun: schedule.next,
      lastRun: schedule.last,
      details: '${timers.stdout}'.trim(),
    );
  }

  Future<void> _ensureSystemd() async {
    try {
      final result = await runCommand('systemctl', <String>[
        '--user',
        '--version',
      ]);
      if (result.exitCode != 0) {
        throw SystemdUnavailableException(
          'systemd не отвечает, автоматический бэкап включить нельзя: '
          '${'${result.stderr}'.trim()}',
        );
      }
    } on ProcessException {
      throw const SystemdUnavailableException(
        'В системе не найден systemd (systemctl). Автоматический бэкап '
        'недоступен — запускайте бэкап вручную или настройте свой планировщик.',
      );
    }
  }

  Future<ProcessResult> _systemctl(
    List<String> arguments, {
    bool allowFailure = false,
  }) async {
    final result = await runCommand('systemctl', <String>[
      '--user',
      ...arguments,
    ]);
    if (result.exitCode != 0 && !allowFailure) {
      throw SystemdUnavailableException(
        'Команда systemctl --user ${arguments.join(' ')} завершилась с ошибкой: '
        '${'${result.stderr}'.trim()}',
      );
    }
    return result;
  }
}

/// Расписание таймера из вывода `systemctl list-timers --output=json`.
({DateTime? next, DateTime? last}) _parseTimerSchedule(String json) {
  // Разбираем только два числа, поэтому полноценный парсер JSON тут избыточен,
  // а формат вывода systemd стабилен.
  DateTime? read(String key) {
    final match = RegExp('"$key"\\s*:\\s*(\\d+)').firstMatch(json);
    final microseconds = match == null ? null : int.tryParse(match.group(1)!);
    if (microseconds == null || microseconds == 0) {
      return null;
    }
    return DateTime.fromMicrosecondsSinceEpoch(microseconds);
  }

  return (next: read('next'), last: read('last'));
}

/// Экранирует путь для строки `ExecStart`.
String _quote(String value) =>
    '"${value.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';
