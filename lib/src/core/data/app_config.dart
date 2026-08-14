// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../vault/exclusions.dart';

/// Цвет акцента по умолчанию для темы «Свой цвет».
const int kDefaultAccentColor = 0xFF6750A4;

/// Оформление интерфейса.
///
/// monokai, oled, github и yaru — самостоятельные палитры, а не оттенки
/// стандартных светлой и тёмной тем, поэтому они стоят в одном ряду с ними,
/// а не отдельной настройкой поверх.
enum AppThemeMode {
  system('Как в системе'),
  light('Светлая'),
  dark('Тёмная'),
  monokai('Monokai'),
  oled('OLED'),
  github('GitHub'),
  yaru('Yaru'),

  /// Схема строится из выбранного пользователем цвета.
  custom('Свой цвет');

  const AppThemeMode(this.label);

  /// Подпись для настроек.
  final String label;

  /// Палитра существует только в тёмном варианте: тёмный режим включается
  /// принудительно, независимо от системной темы.
  bool get isDarkOnly => this == dark || this == monokai || this == oled;

  /// Палитра есть и светлая, и тёмная — светлость берётся из системы.
  bool get followsSystem =>
      this == system || this == github || this == yaru || this == custom;
}

/// Как из выбранного цвета выводится вся палитра.
///
/// Значения соответствуют вариантам Material 3: они по-разному распоряжаются
/// насыщенностью и контрастом, и разница хорошо видна глазом.
enum AppSchemeVariant {
  tonalSpot('Сбалансированная'),
  vibrant('Насыщенная'),
  expressive('Выразительная'),
  content('По цвету как есть'),
  fidelity('Точная'),
  neutral('Приглушённая'),
  monochrome('Монохромная'),
  rainbow('Радужная'),
  fruitSalad('Контрастная');

  const AppSchemeVariant(this.label);

  final String label;
}

/// Настройки приложения.
///
/// Хранятся отдельным JSON, а не в базе: файл маленький, редко меняется, его
/// удобно править руками и переносить, и он не должен зависеть от целостности
/// кэша статистики — кэш всегда пересчитывается из git, а настройки нет.
class AppConfig {
  const AppConfig({
    this.vaultPath,
    this.themeMode = AppThemeMode.system,
    this.exclusionPatterns = kDefaultExclusionPatterns,
    this.autoBackupEnabled = false,
    this.backupRootOverride,
    this.lastBackupAt,
    this.accentColor = kDefaultAccentColor,
    this.schemeVariant = AppSchemeVariant.tonalSpot,
    this.uiScale = 1,
    this.fontFamily,
  });

  factory AppConfig.fromJson(Map<String, Object?> json) {
    final patterns = json['exclusionPatterns'];
    final theme = json['themeMode'];
    final lastBackup = json['lastBackupAt'];

    return AppConfig(
      vaultPath: json['vaultPath'] as String?,
      themeMode: AppThemeMode.values.firstWhere(
        (mode) => mode.name == theme,
        orElse: () => AppThemeMode.system,
      ),
      exclusionPatterns: patterns is List
          ? patterns.whereType<String>().toList(growable: false)
          : kDefaultExclusionPatterns,
      autoBackupEnabled: json['autoBackupEnabled'] as bool? ?? false,
      backupRootOverride: json['backupRootOverride'] as String?,
      lastBackupAt: lastBackup is String ? DateTime.tryParse(lastBackup) : null,
      accentColor: json['accentColor'] as int? ?? kDefaultAccentColor,
      schemeVariant: AppSchemeVariant.values.firstWhere(
        (variant) => variant.name == json['schemeVariant'],
        orElse: () => AppSchemeVariant.tonalSpot,
      ),
      // Диапазон ограничен: за его пределами интерфейс либо нечитаем,
      // либо перестаёт помещаться в окно.
      uiScale: ((json['uiScale'] as num?)?.toDouble() ?? 1).clamp(0.8, 1.6),
      fontFamily: json['fontFamily'] as String?,
    );
  }

  /// Путь к папке хранилища Obsidian. `null` — приложение ещё не настроено.
  final String? vaultPath;

  final AppThemeMode themeMode;

  /// Пользовательский список исключений (паттерны gitignore).
  final List<String> exclusionPatterns;

  /// Включён ли systemd-таймер ежедневного бэкапа.
  final bool autoBackupEnabled;

  /// Нестандартное место хранения бэкап-репозиториев.
  final String? backupRootOverride;

  final DateTime? lastBackupAt;

  /// Цвет, из которого выводится схема темы «Свой цвет». Хранится как ARGB.
  final int accentColor;

  final AppSchemeVariant schemeVariant;

  /// Общий масштаб интерфейса, 1 — обычный.
  final double uiScale;

  /// Семейство шрифта; `null` — системный по умолчанию.
  final String? fontFamily;

  /// Путь по умолчанию, который предлагается при первом запуске.
  static String defaultVaultPath({Map<String, String>? environment}) {
    final home = (environment ?? Platform.environment)['HOME'] ?? '';
    return p.join(home, 'Documents', 'Obsidian');
  }

  bool get isConfigured => vaultPath != null && vaultPath!.isNotEmpty;

  Map<String, Object?> toJson() => <String, Object?>{
    'vaultPath': vaultPath,
    'themeMode': themeMode.name,
    'exclusionPatterns': exclusionPatterns,
    'autoBackupEnabled': autoBackupEnabled,
    'backupRootOverride': backupRootOverride,
    'lastBackupAt': lastBackupAt?.toIso8601String(),
    'accentColor': accentColor,
    'schemeVariant': schemeVariant.name,
    'uiScale': uiScale,
    'fontFamily': fontFamily,
  };

  AppConfig copyWith({
    String? vaultPath,
    AppThemeMode? themeMode,
    List<String>? exclusionPatterns,
    bool? autoBackupEnabled,
    String? backupRootOverride,
    DateTime? lastBackupAt,
    int? accentColor,
    AppSchemeVariant? schemeVariant,
    double? uiScale,
    String? fontFamily,
    bool clearBackupRootOverride = false,
    bool clearFontFamily = false,
  }) => AppConfig(
    vaultPath: vaultPath ?? this.vaultPath,
    themeMode: themeMode ?? this.themeMode,
    exclusionPatterns: exclusionPatterns ?? this.exclusionPatterns,
    autoBackupEnabled: autoBackupEnabled ?? this.autoBackupEnabled,
    backupRootOverride: clearBackupRootOverride
        ? null
        : backupRootOverride ?? this.backupRootOverride,
    lastBackupAt: lastBackupAt ?? this.lastBackupAt,
    accentColor: accentColor ?? this.accentColor,
    schemeVariant: schemeVariant ?? this.schemeVariant,
    uiScale: uiScale ?? this.uiScale,
    fontFamily: clearFontFamily ? null : fontFamily ?? this.fontFamily,
  );
}

/// Чтение и запись `~/.config/vaultkeeper/config.json`.
class ConfigStore {
  const ConfigStore(this.filePath);

  final String filePath;

  /// Читает настройки. Повреждённый или отсутствующий файл — не ошибка:
  /// приложение стартует с настройками по умолчанию, а битый файл сохраняется
  /// рядом как `.broken`, чтобы пользователь мог в него заглянуть.
  Future<AppConfig> load() async {
    final file = File(filePath);
    if (!file.existsSync()) {
      return const AppConfig();
    }

    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, Object?>) {
        throw const FormatException('ожидался JSON-объект');
      }
      return AppConfig.fromJson(decoded);
    } on Object {
      final broken = File('$filePath.broken');
      if (broken.existsSync()) {
        await broken.delete();
      }
      await file.rename(broken.path);
      return const AppConfig();
    }
  }

  /// Атомарная запись: сначала во временный файл, затем `rename`.
  ///
  /// Иначе выключение питания посреди записи оставило бы обрезанный конфиг —
  /// а в нём путь к хранилищу, который пользователь настраивал руками.
  Future<void> save(AppConfig config) async {
    final file = File(filePath);
    await file.parent.create(recursive: true);

    final temporary = File('$filePath.tmp');
    await temporary.writeAsString(
      const JsonEncoder.withIndent('  ').convert(config.toJson()),
      flush: true,
    );
    await temporary.rename(filePath);
  }
}
