// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/dashboard/dashboard_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/statistics/statistics_screen.dart';
import '../features/timeline/timeline_screen.dart';
import 'operations.dart';
import 'providers.dart';
import 'theme.dart';
import 'window_chrome.dart';

class VaultKeeperApp extends ConsumerWidget {
  const VaultKeeperApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final variant = ref.watch(appThemeProvider);
    final customization = ref.watch(themeCustomizationProvider);

    return MaterialApp(
      title: 'VaultKeeper',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light, variant, customization),
      darkTheme: buildTheme(Brightness.dark, variant, customization),
      themeMode: ref.watch(themeModeProvider),
      locale: const Locale('ru'),
      supportedLocales: const <Locale>[Locale('ru'), Locale('en')],
      localizationsDelegates: const <LocalizationsDelegate<Object>>[
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, child) {
        // Масштаб применяется здесь, а не в теме: так он действует и на текст
        // внутри диалогов и подсказок, которые живут вне дерева экрана.
        final media = MediaQuery.of(context);

        return MediaQuery(
          data: media.copyWith(
            textScaler: TextScaler.linear(customization.scale),
          ),
          // Рамку окна рисует GTK, поэтому её светлость выставляется отдельно —
          // иначе при тёмной теме заголовок оставался бы светлым.
          child: WindowChromeSync(child: child ?? const SizedBox.shrink()),
        );
      },
      home: const _HomeShell(),
    );
  }
}

/// Разделы приложения.
enum AppSection {
  dashboard('Обзор', Icons.dashboard_outlined, Icons.dashboard),
  timeline('История', Icons.history_outlined, Icons.history),
  statistics('Статистика', Icons.insights_outlined, Icons.insights),
  settings('Настройки', Icons.settings_outlined, Icons.settings);

  const AppSection(this.label, this.icon, this.selectedIcon);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

class _HomeShell extends ConsumerStatefulWidget {
  const _HomeShell();

  @override
  ConsumerState<_HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<_HomeShell> {
  AppSection _section = AppSection.dashboard;

  @override
  void initState() {
    super.initState();
    // Досчитываем статистику при запуске: если бэкапы делал systemd-таймер,
    // новых коммитов может накопиться много.
    WidgetsBinding.instance.addPostFrameCallback((_) => _synchronizeIfNeeded());
  }

  Future<void> _synchronizeIfNeeded() async {
    final vault = ref.read(vaultContextProvider);
    if (vault != null && vault.repository.isInitialized) {
      await ref.read(operationsProvider.notifier).synchronizeStats();
    }
  }

  @override
  Widget build(BuildContext context) {
    final git = ref.watch(gitInstallationProvider);

    return Scaffold(
      body: git.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stack) => _GitMissing(error: error),
        data: (_) => Row(
          children: <Widget>[
            NavigationRail(
              selectedIndex: _section.index,
              onDestinationSelected: (index) =>
                  setState(() => _section = AppSection.values[index]),
              labelType: NavigationRailLabelType.all,
              leading: const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Icon(Icons.shield_moon_outlined, size: 28),
              ),
              destinations: <NavigationRailDestination>[
                for (final section in AppSection.values)
                  NavigationRailDestination(
                    icon: Icon(section.icon),
                    selectedIcon: Icon(section.selectedIcon),
                    label: Text(section.label),
                  ),
              ],
            ),
            const VerticalDivider(width: 1),
            Expanded(
              child: switch (_section) {
                AppSection.dashboard => DashboardScreen(
                  onOpenSettings: () =>
                      setState(() => _section = AppSection.settings),
                ),
                AppSection.timeline => const TimelineScreen(),
                AppSection.statistics => const StatisticsScreen(),
                AppSection.settings => const SettingsScreen(),
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Без git приложение работать не может — объясняем это сразу и понятно.
class _GitMissing extends StatelessWidget {
  const _GitMissing({required this.error});

  final Object error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(
                Icons.extension_off_outlined,
                size: 56,
                color: theme.colorScheme.error,
              ),
              const SizedBox(height: 20),
              Text('Не найден git', style: theme.textTheme.titleLarge),
              const SizedBox(height: 12),
              Text(
                'VaultKeeper хранит бэкапы в git-репозитории, поэтому без него '
                'работать не может.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 20),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: SelectableText(
                    'sudo dnf install git      # Fedora\n'
                    'sudo apt install git      # Debian, Ubuntu\n'
                    'sudo pacman -S git        # Arch',
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
