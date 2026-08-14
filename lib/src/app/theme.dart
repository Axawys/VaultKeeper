// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'package:flutter/material.dart';

import '../core/data/app_config.dart';

/// Базовый цвет, из которого Material 3 выводит стандартные схемы.
const Color kSeedColor = Color(0xFF6750A4);

/// Пользовательские настройки внешнего вида, влияющие на тему.
class ThemeCustomization {
  const ThemeCustomization({
    this.accentColor = kSeedColor,
    this.variant = DynamicSchemeVariant.tonalSpot,
    this.fontFamily,
    this.scale = 1,
  });

  /// Цвет, из которого выводится схема темы «Свой цвет».
  final Color accentColor;

  /// Как из этого цвета получается вся палитра.
  final DynamicSchemeVariant variant;

  /// Семейство шрифта; `null` — системный по умолчанию.
  final String? fontFamily;

  /// Общий масштаб интерфейса.
  final double scale;

  /// Поправка к плотности Material: от −2 (плотно) до 2 (просторно).
  double get densityStep => ((scale - 1) * 4).clamp(-2.0, 2.0);
}

/// Перевод варианта схемы из настроек в понятия Material.
DynamicSchemeVariant schemeVariantOf(AppSchemeVariant variant) =>
    switch (variant) {
      AppSchemeVariant.tonalSpot => DynamicSchemeVariant.tonalSpot,
      AppSchemeVariant.vibrant => DynamicSchemeVariant.vibrant,
      AppSchemeVariant.expressive => DynamicSchemeVariant.expressive,
      AppSchemeVariant.content => DynamicSchemeVariant.content,
      AppSchemeVariant.fidelity => DynamicSchemeVariant.fidelity,
      AppSchemeVariant.neutral => DynamicSchemeVariant.neutral,
      AppSchemeVariant.monochrome => DynamicSchemeVariant.monochrome,
      AppSchemeVariant.rainbow => DynamicSchemeVariant.rainbow,
      AppSchemeVariant.fruitSalad => DynamicSchemeVariant.fruitSalad,
    };

/// Тема приложения для выбранного оформления.
///
/// [mode] влияет не только на светлость: monokai, oled, github и yaru — это
/// самостоятельные палитры со своей семантикой цветов, а не оттенки одной.
/// Monokai и OLED существуют только в тёмном варианте; github и yaru — в обоих
/// и следуют системной светлости.
ThemeData buildTheme(
  Brightness brightness, [
  AppThemeMode mode = AppThemeMode.system,
  ThemeCustomization customization = const ThemeCustomization(),
]) {
  final dark = brightness == Brightness.dark;

  final scheme = switch (mode) {
    AppThemeMode.monokai => _monokai,
    AppThemeMode.oled => _oled(),
    AppThemeMode.github => dark ? _githubDark : _githubLight,
    AppThemeMode.yaru => dark ? _yaruDark : _yaruLight,
    AppThemeMode.custom => ColorScheme.fromSeed(
      seedColor: customization.accentColor,
      brightness: brightness,
      dynamicSchemeVariant: customization.variant,
    ),
    _ => ColorScheme.fromSeed(seedColor: kSeedColor, brightness: brightness),
  };

  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    fontFamily: customization.fontFamily,
    // Плотность идёт за масштабом: увеличенный текст в прежних отступах
    // выглядит зажатым, а уменьшенный — потерянным.
    visualDensity: VisualDensity(
      horizontal: customization.densityStep,
      vertical: customization.densityStep,
    ),
    scaffoldBackgroundColor: scheme.surface,
    cardTheme: CardThemeData(
      elevation: 0,
      // У палитр с плоским фоном карточка должна отличаться от подложки сама,
      // без теней: иначе на чёрном или почти белом фоне её просто не видно.
      color: switch (mode) {
        AppThemeMode.oled ||
        AppThemeMode.github ||
        AppThemeMode.yaru => scheme.surfaceContainerLow,
        _ => null,
      },
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
  );
}

/// Monokai — палитра классической темы редактора: тёплый тёмно-серый фон,
/// зелёный как основной акцент, розовый как цвет ошибки.
const ColorScheme _monokai = ColorScheme.dark(
  primary: Color(0xFFA6E22E),
  onPrimary: Color(0xFF272822),
  primaryContainer: Color(0xFF3F5417),
  onPrimaryContainer: Color(0xFFDCF5A5),
  secondary: Color(0xFF66D9EF),
  onSecondary: Color(0xFF272822),
  secondaryContainer: Color(0xFF1F4A52),
  onSecondaryContainer: Color(0xFFC7F2F9),
  tertiary: Color(0xFFAE81FF),
  onTertiary: Color(0xFF272822),
  tertiaryContainer: Color(0xFF43307A),
  onTertiaryContainer: Color(0xFFE2D4FF),
  error: Color(0xFFF92672),
  onError: Color(0xFFF8F8F2),
  errorContainer: Color(0xFF6B1234),
  onErrorContainer: Color(0xFFFFD5E2),
  surface: Color(0xFF272822),
  onSurface: Color(0xFFF8F8F2),
  surfaceContainerLowest: Color(0xFF1F201B),
  surfaceContainerLow: Color(0xFF2F302A),
  surfaceContainer: Color(0xFF34352E),
  surfaceContainerHigh: Color(0xFF3E3D32),
  surfaceContainerHighest: Color(0xFF49483E),
  onSurfaceVariant: Color(0xFFBFBFB2),
  outline: Color(0xFF75715E),
  outlineVariant: Color(0xFF49483E),
  inverseSurface: Color(0xFFF8F8F2),
  onInverseSurface: Color(0xFF272822),
  inversePrimary: Color(0xFF4C6B1B),
);

/// OLED: настоящий чёрный фон — на OLED-экранах такие пиксели просто не горят.
ColorScheme _oled() {
  final base = ColorScheme.fromSeed(
    seedColor: kSeedColor,
    brightness: Brightness.dark,
  );

  return base.copyWith(
    surface: Colors.black,
    surfaceContainerLowest: Colors.black,
    surfaceContainerLow: const Color(0xFF0A0A0C),
    surfaceContainer: const Color(0xFF101014),
    surfaceContainerHigh: const Color(0xFF16161B),
    surfaceContainerHighest: const Color(0xFF1D1D23),
    // Контуры заметнее обычного: на чёрном фоне карточки иначе сливаются.
    outlineVariant: const Color(0xFF2A2A31),
  );
}

/// GitHub Light — палитра веб-интерфейса GitHub.
const ColorScheme _githubLight = ColorScheme.light(
  primary: Color(0xFF0969DA),
  onPrimary: Color(0xFFFFFFFF),
  primaryContainer: Color(0xFFDDF4FF),
  onPrimaryContainer: Color(0xFF0A3069),
  secondary: Color(0xFF1A7F37),
  onSecondary: Color(0xFFFFFFFF),
  secondaryContainer: Color(0xFFDAFBE1),
  onSecondaryContainer: Color(0xFF04260F),
  tertiary: Color(0xFF8250DF),
  onTertiary: Color(0xFFFFFFFF),
  tertiaryContainer: Color(0xFFFBEFFF),
  onTertiaryContainer: Color(0xFF3A1D6E),
  error: Color(0xFFCF222E),
  onError: Color(0xFFFFFFFF),
  errorContainer: Color(0xFFFFEBE9),
  onErrorContainer: Color(0xFF82071E),
  surface: Color(0xFFFFFFFF),
  onSurface: Color(0xFF1F2328),
  surfaceContainerLowest: Color(0xFFFFFFFF),
  surfaceContainerLow: Color(0xFFF6F8FA),
  surfaceContainer: Color(0xFFF0F3F6),
  surfaceContainerHigh: Color(0xFFEAEEF2),
  surfaceContainerHighest: Color(0xFFE1E7ED),
  onSurfaceVariant: Color(0xFF59636E),
  outline: Color(0xFF8C959F),
  outlineVariant: Color(0xFFD0D7DE),
  inverseSurface: Color(0xFF1F2328),
  onInverseSurface: Color(0xFFF6F8FA),
  inversePrimary: Color(0xFF58A6FF),
);

/// GitHub Dark — тёмная тема GitHub.
const ColorScheme _githubDark = ColorScheme.dark(
  primary: Color(0xFF58A6FF),
  onPrimary: Color(0xFF0D1117),
  primaryContainer: Color(0xFF0C2D6B),
  onPrimaryContainer: Color(0xFFCAE8FF),
  secondary: Color(0xFF3FB950),
  onSecondary: Color(0xFF0D1117),
  secondaryContainer: Color(0xFF0F5323),
  onSecondaryContainer: Color(0xFFAFF5B4),
  tertiary: Color(0xFFBC8CFF),
  onTertiary: Color(0xFF0D1117),
  tertiaryContainer: Color(0xFF3C1E70),
  onTertiaryContainer: Color(0xFFEDDEFF),
  error: Color(0xFFF85149),
  onError: Color(0xFF0D1117),
  errorContainer: Color(0xFF67060C),
  onErrorContainer: Color(0xFFFFDCD7),
  surface: Color(0xFF0D1117),
  onSurface: Color(0xFFE6EDF3),
  surfaceContainerLowest: Color(0xFF010409),
  surfaceContainerLow: Color(0xFF161B22),
  surfaceContainer: Color(0xFF1C2128),
  surfaceContainerHigh: Color(0xFF21262D),
  surfaceContainerHighest: Color(0xFF262C36),
  onSurfaceVariant: Color(0xFF9198A1),
  outline: Color(0xFF6E7681),
  outlineVariant: Color(0xFF30363D),
  inverseSurface: Color(0xFFE6EDF3),
  onInverseSurface: Color(0xFF0D1117),
  inversePrimary: Color(0xFF0969DA),
);

/// Yaru — оформление Ubuntu: оранжевый акцент и баклажановые оттенки.
const ColorScheme _yaruLight = ColorScheme.light(
  primary: Color(0xFFE95420),
  onPrimary: Color(0xFFFFFFFF),
  primaryContainer: Color(0xFFFFDBCF),
  onPrimaryContainer: Color(0xFF5A1B06),
  secondary: Color(0xFF77216F),
  onSecondary: Color(0xFFFFFFFF),
  secondaryContainer: Color(0xFFFFD6F6),
  onSecondaryContainer: Color(0xFF33062D),
  tertiary: Color(0xFF0E8420),
  onTertiary: Color(0xFFFFFFFF),
  tertiaryContainer: Color(0xFFCFF3D0),
  onTertiaryContainer: Color(0xFF04290B),
  error: Color(0xFFC7162B),
  onError: Color(0xFFFFFFFF),
  errorContainer: Color(0xFFFFDAD8),
  onErrorContainer: Color(0xFF5C0710),
  surface: Color(0xFFFAFAFA),
  onSurface: Color(0xFF111111),
  surfaceContainerLowest: Color(0xFFFFFFFF),
  surfaceContainerLow: Color(0xFFF5F5F5),
  surfaceContainer: Color(0xFFEFEFEF),
  surfaceContainerHigh: Color(0xFFE8E8E8),
  surfaceContainerHighest: Color(0xFFE0E0E0),
  onSurfaceVariant: Color(0xFF5E5C64),
  outline: Color(0xFF8E8D93),
  outlineVariant: Color(0xFFD3D2D5),
  inverseSurface: Color(0xFF2C001E),
  onInverseSurface: Color(0xFFF5F5F5),
  inversePrimary: Color(0xFFFF7043),
);

/// Yaru Dark — тёмный вариант оформления Ubuntu.
const ColorScheme _yaruDark = ColorScheme.dark(
  primary: Color(0xFFF07746),
  onPrimary: Color(0xFF3A0F02),
  primaryContainer: Color(0xFF7A2A0E),
  onPrimaryContainer: Color(0xFFFFDBCF),
  secondary: Color(0xFFD68BC9),
  onSecondary: Color(0xFF3F0D38),
  secondaryContainer: Color(0xFF5C1A54),
  onSecondaryContainer: Color(0xFFFFD6F6),
  tertiary: Color(0xFF5FCF6B),
  onTertiary: Color(0xFF04290B),
  tertiaryContainer: Color(0xFF0D5A1B),
  onTertiaryContainer: Color(0xFFCFF3D0),
  error: Color(0xFFFF6B6B),
  onError: Color(0xFF450A0F),
  errorContainer: Color(0xFF8B1220),
  onErrorContainer: Color(0xFFFFDAD8),
  surface: Color(0xFF1E1E1E),
  onSurface: Color(0xFFEDEDED),
  surfaceContainerLowest: Color(0xFF161616),
  surfaceContainerLow: Color(0xFF242424),
  surfaceContainer: Color(0xFF2A2A2A),
  surfaceContainerHigh: Color(0xFF323232),
  surfaceContainerHighest: Color(0xFF3B3B3B),
  onSurfaceVariant: Color(0xFFC0BEC3),
  outline: Color(0xFF8E8D93),
  outlineVariant: Color(0xFF444444),
  inverseSurface: Color(0xFFEDEDED),
  onInverseSurface: Color(0xFF2C001E),
  inversePrimary: Color(0xFFE95420),
);
