// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/formatting.dart';
import '../../app/providers.dart';
import '../../core/scheduler/cli_locator.dart';
import '../../core/scheduler/systemd_installer.dart';

/// Установщик таймера для текущего хранилища.
final Provider<SystemdInstaller?> systemdInstallerProvider =
    Provider<SystemdInstaller?>((ref) {
      final vault = ref.watch(vaultContextProvider);
      final executable = findCliExecutable();
      if (vault == null || executable == null) {
        return null;
      }

      final paths = ref.watch(appPathsProvider);
      return SystemdInstaller(
        unitDirectory:
            '${Directory(paths.configHome).parent.path}/systemd/user',
        executablePath: executable,
        vaultPath: vault.vaultPath,
      );
    });

final FutureProvider<TimerStatus> timerStatusProvider =
    FutureProvider<TimerStatus>((ref) async {
      final installer = ref.watch(systemdInstallerProvider);
      if (installer == null) {
        return const TimerStatus(
          installed: false,
          enabled: false,
          active: false,
        );
      }
      return installer.status();
    });

/// Переключатель ежедневного автобэкапа через systemd.
class AutoBackupSection extends ConsumerWidget {
  const AutoBackupSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final vault = ref.watch(vaultContextProvider);
    final installer = ref.watch(systemdInstallerProvider);

    if (vault == null) {
      return Card(
        child: ListTile(
          leading: const Icon(Icons.schedule),
          title: const Text('Ежедневный бэкап'),
          subtitle: const Text('Сначала выберите папку хранилища.'),
        ),
      );
    }

    if (installer == null) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(Icons.build_outlined, color: theme.colorScheme.tertiary),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      'Не найден консольный бинарник',
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                'Автобэкап работает без запущенного приложения, поэтому systemd '
                'запускает отдельный консольный бинарник. Соберите его командой:',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 8),
              SelectableText(
                'dart build cli -o build/cli',
                style: theme.textTheme.bodySmall?.copyWith(
                  fontFamily: 'monospace',
                ),
              ),
            ],
          ),
        ),
      );
    }

    final status = ref.watch(timerStatusProvider);

    return Card(
      child: Column(
        children: <Widget>[
          SwitchListTile(
            secondary: const Icon(Icons.schedule),
            title: const Text('Делать бэкап автоматически раз в день'),
            subtitle: Text(
              status.when(
                loading: () => 'проверяю состояние таймера…',
                error: (error, stack) =>
                    'не удалось прочитать состояние: $error',
                data: (data) => switch (data) {
                  TimerStatus(isWorking: true, nextRun: final DateTime next) =>
                    'Включён. Следующий запуск — ${formatDateTime(next)}',
                  TimerStatus(isWorking: true) => 'Включён.',
                  TimerStatus(installed: true) =>
                    'Юниты установлены, но таймер не активен.',
                  _ => 'Выключен. Бэкап делается только вручную.',
                },
              ),
            ),
            value: status.value?.isWorking ?? false,
            onChanged: status.isLoading
                ? null
                : (enabled) =>
                      _toggle(context, ref, installer, enabled: enabled),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            child: Text(
              'Пропущенный запуск догоняется: если компьютер был выключен в назначенное '
              'время, бэкап сделается после включения.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _toggle(
    BuildContext context,
    WidgetRef ref,
    SystemdInstaller installer, {
    required bool enabled,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      if (enabled) {
        await installer.install();
      } else {
        await installer.uninstall();
      }
      await ref
          .read(configProvider.notifier)
          .setAutoBackupEnabled(enabled: enabled);
      messenger.showSnackBar(
        SnackBar(
          content: Text(enabled ? 'Автобэкап включён.' : 'Автобэкап выключен.'),
        ),
      );
    } on SystemdUnavailableException catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(error.userMessage)));
    } finally {
      ref.invalidate(timerStatusProvider);
    }
  }
}
