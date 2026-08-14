// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/formatting.dart';
import '../../app/providers.dart';
import '../../core/data/app_config.dart';
import '../../core/scheduler/systemd_installer.dart';
import '../../core/vault/exclusions.dart';
import '../shared/widgets.dart';
import 'appearance_section.dart';
import 'autobackup_section.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(configProvider);

    return config.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, stack) => ErrorView(
        message: 'Не удалось прочитать настройки.',
        details: '$error',
        onRetry: () => ref.invalidate(configProvider),
      ),
      data: (data) => _SettingsBody(config: data),
    );
  }
}

class _SettingsBody extends ConsumerWidget {
  const _SettingsBody({required this.config});

  final AppConfig config;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final paths = ref.watch(appPathsProvider);
    final vault = ref.watch(vaultContextProvider);

    return ListView(
      padding: const EdgeInsets.all(24),
      children: <Widget>[
        Text('Настройки', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 24),

        const SectionHeader('Хранилище'),
        Card(
          child: Column(
            children: <Widget>[
              ListTile(
                leading: const Icon(Icons.folder_outlined),
                title: const Text('Папка хранилища Obsidian'),
                subtitle: Text(
                  config.vaultPath ??
                      'не выбрана — VaultKeeper пока ничего не бэкапит',
                ),
                trailing: FilledButton.tonal(
                  onPressed: () => _pickVault(context, ref),
                  child: const Text('Выбрать'),
                ),
              ),
              if (config.vaultPath != null &&
                  !Directory(config.vaultPath!).existsSync())
                ListTile(
                  leading: Icon(
                    Icons.error_outline,
                    color: theme.colorScheme.error,
                  ),
                  title: Text(
                    'Папка не существует',
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                  subtitle: const Text(
                    'Проверьте путь или выберите папку заново.',
                  ),
                ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.inventory_2_outlined),
                title: const Text('Где хранятся бэкапы'),
                subtitle: Text(
                  vault == null ? paths.reposDir : paths.gitDir(vault.vaultId),
                ),
                trailing: Wrap(
                  spacing: 8,
                  children: <Widget>[
                    if (config.backupRootOverride != null)
                      TextButton(
                        onPressed: () => ref
                            .read(configProvider.notifier)
                            .setBackupRoot(null),
                        child: const Text('По умолчанию'),
                      ),
                    FilledButton.tonal(
                      onPressed: () => _pickBackupRoot(context, ref),
                      child: const Text('Изменить'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 24),
        const SectionHeader('Автоматический бэкап'),
        const AutoBackupSection(),

        const SizedBox(height: 24),
        const SectionHeader('Исключения'),
        _ExclusionsCard(patterns: config.exclusionPatterns),

        const SizedBox(height: 24),
        AppearanceSection(config: config),

        const SizedBox(height: 24),
        const SectionHeader('О программе'),
        Card(
          child: Column(
            children: <Widget>[
              _InfoRow(
                icon: Icons.terminal,
                label: 'git',
                value: ref
                    .watch(gitInstallationProvider)
                    .when(
                      loading: () => 'проверяю…',
                      error: (error, stack) => 'не найден',
                      data: (installation) => installation.versionString,
                    ),
              ),
              _InfoRow(
                icon: Icons.description_outlined,
                label: 'Логи',
                value: paths.logsDir,
              ),
              _InfoRow(
                icon: Icons.storage_outlined,
                label: 'Кэш статистики',
                value: paths.databaseFile,
              ),
              if (config.lastBackupAt != null)
                _InfoRow(
                  icon: Icons.schedule,
                  label: 'Последний бэкап',
                  value: formatDateTime(config.lastBackupAt!),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _pickVault(BuildContext context, WidgetRef ref) async {
    final path = await getDirectoryPath(
      confirmButtonText: 'Выбрать',
      initialDirectory: ref.read(configProvider).value?.vaultPath,
    );
    if (path == null) {
      return;
    }
    await ref.read(configProvider.notifier).setVaultPath(path);
    ref
      ..invalidate(dashboardProvider)
      ..invalidate(commitsProvider)
      ..invalidate(metricsProvider);
  }

  Future<void> _pickBackupRoot(BuildContext context, WidgetRef ref) async {
    final path = await getDirectoryPath(confirmButtonText: 'Выбрать');
    if (path == null) {
      return;
    }
    await ref.read(configProvider.notifier).setBackupRoot(path);
    ref.invalidate(dashboardProvider);
  }
}

/// Редактор списка исключений.
class _ExclusionsCard extends ConsumerStatefulWidget {
  const _ExclusionsCard({required this.patterns});

  final List<String> patterns;

  @override
  ConsumerState<_ExclusionsCard> createState() => _ExclusionsCardState();
}

class _ExclusionsCardState extends ConsumerState<_ExclusionsCard> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.patterns.join('\n'),
  );
  bool _dirty = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Пути и маски, которые не попадают в бэкап — по одному в строке, '
              'синтаксис как в .gitignore. Файл исключений хранится вне хранилища, '
              'поэтому внутри папки Obsidian ничего не появляется.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _controller,
              maxLines: 10,
              minLines: 5,
              style: theme.textTheme.bodySmall?.copyWith(
                fontFamily: 'monospace',
              ),
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (_) => setState(() => _dirty = true),
            ),
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                TextButton(
                  onPressed: () {
                    _controller.text = kDefaultExclusionPatterns.join('\n');
                    setState(() => _dirty = true);
                  },
                  child: const Text('Вернуть стандартные'),
                ),
                const Spacer(),
                FilledButton(
                  onPressed: _dirty ? _save : null,
                  child: const Text('Сохранить'),
                ),
              ],
            ),
            Text(
              'Изменения применятся при следующем бэкапе.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _save() async {
    final patterns = _controller.text
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList(growable: false);

    await ref.read(configProvider.notifier).setExclusions(patterns);
    if (mounted) {
      setState(() => _dirty = false);
    }
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      dense: true,
      leading: Icon(icon, size: 20),
      title: Text(label),
      subtitle: SelectableText(
        value,
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
  }
}

/// Каталог юнитов systemd текущего пользователя.
String systemdUnitDirectory(String configHome) =>
    '${Directory(configHome).parent.path}/systemd/user';

/// Имена юнитов, чтобы настройки могли о них рассказать.
const String timerUnitName = kTimerUnit;
