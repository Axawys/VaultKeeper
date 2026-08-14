// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

/// Базовая ошибка слоя git. [userMessage] пригоден для показа в интерфейсе,
/// [toString] — для лога.
sealed class GitException implements Exception {
  const GitException(this.userMessage);

  final String userMessage;

  @override
  String toString() => '$runtimeType: $userMessage';
}

/// В системе не найден исполняемый файл `git`.
class GitNotInstalledException extends GitException {
  const GitNotInstalledException()
    : super(
        'Не найден исполняемый файл git. Установите его: '
        'sudo dnf install git (Fedora) или sudo apt install git (Debian/Ubuntu).',
      );
}

/// Версия git слишком старая.
class GitTooOldException extends GitException {
  const GitTooOldException(this.found, this.required)
    : super('Установлен git $found, а нужен как минимум $required.');

  final String found;
  final String required;
}

/// Команда git завершилась с ненулевым кодом.
class GitCommandException extends GitException {
  GitCommandException({
    required this.arguments,
    required this.exitCode,
    required this.stderr,
    String? message,
  }) : super(message ?? 'Команда git завершилась с ошибкой: ${stderr.trim()}');

  final List<String> arguments;
  final int exitCode;
  final String stderr;

  @override
  String toString() =>
      'GitCommandException(exitCode: $exitCode, args: ${arguments.join(' ')})\n${stderr.trim()}';
}

/// Команда git не уложилась в отведённое время и была прервана.
class GitTimeoutException extends GitException {
  GitTimeoutException({required this.arguments, required this.timeout})
    : super(
        'Команда git не ответила за ${timeout.inSeconds} с и была прервана.',
      );

  final List<String> arguments;
  final Duration timeout;

  @override
  String toString() =>
      'GitTimeoutException(${arguments.join(' ')}, timeout: $timeout)';
}

/// Бэкап-репозиторий отсутствует или повреждён.
class BackupRepositoryDamagedException extends GitException {
  const BackupRepositoryDamagedException(this.gitDir, String details)
    : super('Бэкап-репозиторий повреждён ($gitDir): $details');

  final String gitDir;
}

/// Операция над репозиторием уже выполняется другим процессом.
class RepositoryBusyException extends GitException {
  const RepositoryBusyException()
    : super('Сейчас выполняется бэкап или откат — дождитесь окончания.');
}

/// На диске не хватает места для записи бэкапа.
class OutOfDiskSpaceException extends GitException {
  const OutOfDiskSpaceException(this.target)
    : super('Недостаточно места на диске для записи бэкапа ($target).');

  final String target;
}

/// Путь к хранилищу не существует или не является каталогом.
class VaultNotFoundException extends GitException {
  const VaultNotFoundException(this.vaultPath)
    : super('Папка хранилища не найдена: $vaultPath');

  final String vaultPath;
}
