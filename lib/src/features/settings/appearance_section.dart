// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/data/app_config.dart';
import '../../core/system/font_catalog.dart';
import '../shared/widgets.dart';

/// Шрифты, установленные в системе.
final FutureProvider<List<String>> systemFontsProvider =
    FutureProvider<List<String>>((ref) => systemFontFamilies());

/// Настройки внешнего вида: оформление, цвет, схема, масштаб и шрифт.
class AppearanceSection extends ConsumerWidget {
  const AppearanceSection({required this.config, super.key});

  final AppConfig config;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const SectionHeader('Оформление'),
        _ThemeCard(config: config),
        if (config.themeMode == AppThemeMode.custom) ...<Widget>[
          const SizedBox(height: 16),
          _AccentCard(config: config),
        ],
        const SizedBox(height: 24),
        const SectionHeader('Масштаб и шрифт'),
        _ScaleCard(config: config),
      ],
    );
  }
}

class _ThemeCard extends ConsumerWidget {
  const _ThemeCard({required this.config});

  final AppConfig config;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Icon(Icons.palette_outlined),
                const SizedBox(width: 16),
                Text(
                  'Тема оформления',
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
              ],
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: <Widget>[
                for (final mode in AppThemeMode.values)
                  _ThemeChoice(
                    mode: mode,
                    accent: Color(config.accentColor),
                    variant: config.schemeVariant,
                    selected: config.themeMode == mode,
                    onSelected: () =>
                        ref.read(configProvider.notifier).setThemeMode(mode),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Подбор цвета акцента и способа построения схемы.
class _AccentCard extends ConsumerWidget {
  const _AccentCard({required this.config});

  final AppConfig config;

  /// Готовые оттенки: с них удобно начать, дальше — ползунки.
  static const List<Color> _presets = <Color>[
    Color(0xFF6750A4),
    Color(0xFF0969DA),
    Color(0xFF1A7F37),
    Color(0xFFE95420),
    Color(0xFFCF222E),
    Color(0xFF8250DF),
    Color(0xFF00838F),
    Color(0xFFB58900),
    Color(0xFF546E7A),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final accent = Color(config.accentColor);
    final hsv = HSVColor.fromColor(accent);

    void update(HSVColor value) =>
        ref.read(configProvider.notifier).setAccentColor(value.toColor());

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('Цвет акцента', style: theme.textTheme.bodyLarge),
            const SizedBox(height: 4),
            Text(
              'Из этого цвета Material выводит всю палитру — фон, контуры, '
              'цвета кнопок и графиков.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),

            Row(
              children: <Widget>[
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: accent,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: theme.colorScheme.outlineVariant),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      for (final preset in _presets)
                        _Swatch(
                          color: preset,
                          selected: preset.toARGB32() == config.accentColor,
                          onTap: () => ref
                              .read(configProvider.notifier)
                              .setAccentColor(preset),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),

            _ColorSlider(
              label: 'Оттенок',
              value: hsv.hue,
              max: 360,
              // Полоса всех оттенков: так видно, что именно выбираешь.
              gradient: const <Color>[
                Color(0xFFFF0000),
                Color(0xFFFFFF00),
                Color(0xFF00FF00),
                Color(0xFF00FFFF),
                Color(0xFF0000FF),
                Color(0xFFFF00FF),
                Color(0xFFFF0000),
              ],
              onChanged: (value) => update(hsv.withHue(value)),
            ),
            _ColorSlider(
              label: 'Насыщенность',
              value: hsv.saturation,
              max: 1,
              gradient: <Color>[
                HSVColor.fromAHSV(1, hsv.hue, 0, hsv.value).toColor(),
                HSVColor.fromAHSV(1, hsv.hue, 1, hsv.value).toColor(),
              ],
              onChanged: (value) => update(hsv.withSaturation(value)),
            ),
            _ColorSlider(
              label: 'Яркость',
              value: hsv.value,
              max: 1,
              gradient: <Color>[
                Colors.black,
                HSVColor.fromAHSV(1, hsv.hue, hsv.saturation, 1).toColor(),
              ],
              onChanged: (value) => update(hsv.withValue(value)),
            ),

            const SizedBox(height: 20),
            Text('Способ построения схемы', style: theme.textTheme.bodyLarge),
            const SizedBox(height: 4),
            Text(
              'Один и тот же цвет можно развернуть в палитру по-разному: '
              'от приглушённой до контрастной.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                for (final variant in AppSchemeVariant.values)
                  ChoiceChip(
                    label: Text(variant.label),
                    selected: config.schemeVariant == variant,
                    onSelected: (_) => ref
                        .read(configProvider.notifier)
                        .setSchemeVariant(variant),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Масштаб интерфейса и шрифт.
class _ScaleCard extends ConsumerWidget {
  const _ScaleCard({required this.config});

  final AppConfig config;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final fonts = ref.watch(systemFontsProvider);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Icon(Icons.format_size),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    'Масштаб интерфейса',
                    style: theme.textTheme.bodyLarge,
                  ),
                ),
                Text(
                  '${(config.uiScale * 100).round()}%',
                  style: theme.textTheme.titleMedium,
                ),
              ],
            ),
            Slider(
              value: config.uiScale.clamp(0.8, 1.6),
              min: 0.8,
              max: 1.6,
              // Шаг в пять процентов: мельче на глаз уже не отличить.
              divisions: 16,
              label: '${(config.uiScale * 100).round()}%',
              onChanged: (value) =>
                  ref.read(configProvider.notifier).setUiScale(value),
            ),
            Text(
              'Меняется размер текста и плотность элементов. '
              'Применяется сразу, ко всему приложению.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),

            const Divider(height: 32),

            Row(
              children: <Widget>[
                const Icon(Icons.font_download_outlined),
                const SizedBox(width: 16),
                Expanded(
                  child: Text('Шрифт', style: theme.textTheme.bodyLarge),
                ),
              ],
            ),
            const SizedBox(height: 12),
            fonts.when(
              loading: () => const LinearProgressIndicator(),
              error: (error, stack) => Text(
                'Не удалось получить список шрифтов системы.',
                style: theme.textTheme.bodySmall,
              ),
              data: (families) => DropdownButtonFormField<String>(
                initialValue: families.contains(config.fontFamily)
                    ? config.fontFamily
                    : null,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                hint: const Text('Системный по умолчанию'),
                items: <DropdownMenuItem<String>>[
                  const DropdownMenuItem<String>(
                    child: Text('Системный по умолчанию'),
                  ),
                  for (final family in families)
                    DropdownMenuItem<String>(
                      value: family,
                      child: Text(family, style: TextStyle(fontFamily: family)),
                    ),
                ],
                onChanged: (family) =>
                    ref.read(configProvider.notifier).setFontFamily(family),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Список берётся из шрифтов, установленных в системе. '
              'В сравнении изменений всегда используется моноширинный шрифт — '
              'иначе строки не выровнять.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ColorSlider extends StatelessWidget {
  const _ColorSlider({
    required this.label,
    required this.value,
    required this.max,
    required this.gradient,
    required this.onChanged,
  });

  final String label;
  final double value;
  final double max;
  final List<Color> gradient;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 120,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: Stack(
              alignment: Alignment.center,
              children: <Widget>[
                Container(
                  height: 10,
                  margin: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(5),
                    gradient: LinearGradient(colors: gradient),
                    border: Border.all(color: theme.colorScheme.outlineVariant),
                  ),
                ),
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    activeTrackColor: Colors.transparent,
                    inactiveTrackColor: Colors.transparent,
                    trackHeight: 10,
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 14,
                    ),
                  ),
                  child: Slider(
                    value: value.clamp(0, max),
                    max: max,
                    onChanged: onChanged,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(
            color: selected
                ? theme.colorScheme.onSurface
                : theme.colorScheme.outlineVariant,
            width: selected ? 2.5 : 1,
          ),
        ),
      ),
    );
  }
}

/// Чип выбора темы с кружком-превью её основных цветов.
class _ThemeChoice extends StatelessWidget {
  const _ThemeChoice({
    required this.mode,
    required this.accent,
    required this.variant,
    required this.selected,
    required this.onSelected,
  });

  final AppThemeMode mode;
  final Color accent;
  final AppSchemeVariant variant;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    // Кружок показывает палитру в той светлости, в которой она включится.
    final brightness = mode.isDarkOnly
        ? Brightness.dark
        : mode.followsSystem
        ? MediaQuery.platformBrightnessOf(context)
        : Brightness.light;

    final preview = buildTheme(
      brightness,
      mode,
      ThemeCustomization(
        accentColor: accent,
        variant: schemeVariantOf(variant),
      ),
    ).colorScheme;

    return ChoiceChip(
      selected: selected,
      onSelected: (_) => onSelected(),
      showCheckmark: false,
      avatar: _Preview(background: preview.surface, accent: preview.primary),
      label: Text(mode.label),
    );
  }
}

/// Кружок: фон темы и её акцентный цвет.
class _Preview extends StatelessWidget {
  const _Preview({required this.background, required this.accent});

  final Color background;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        color: background,
        shape: BoxShape.circle,
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: Center(
        child: Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
        ),
      ),
    );
  }
}
