// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Управление рамкой окна.
///
/// Заголовок окна и его кнопки рисует GTK, а не Flutter, поэтому сами по себе
/// они не темнеют вместе с темой приложения. Этот канал сообщает нативной части
/// выбранную светлость, и GTK перерисовывает рамку в тон.
class WindowChrome {
  const WindowChrome._();

  static const MethodChannel _channel = MethodChannel(
    'dev.axawys.vaultkeeper/window',
  );

  static Brightness? _applied;

  /// Приводит рамку окна к [brightness]. Повторные вызовы с тем же значением
  /// ничего не делают — виджеты перестраиваются часто, а канал дёргать незачем.
  static Future<void> setBrightness(Brightness brightness) async {
    if (_applied == brightness) {
      return;
    }
    _applied = brightness;

    try {
      await _channel.invokeMethod<bool>('setBrightness', brightness.name);
    } on MissingPluginException {
      // Другая платформа или запуск в тестах — рамкой управлять нечем.
    } on PlatformException {
      // Оформление окна — не то, ради чего стоит ронять приложение.
    }
  }
}

/// Следит за темой и держит рамку окна в тон содержимому.
class WindowChromeSync extends StatelessWidget {
  const WindowChromeSync({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    // Берётся светлость уже вычисленной темы, а не настройка: при режиме
    // «как в системе» именно она говорит, что получилось на самом деле.
    WindowChrome.setBrightness(Theme.of(context).brightness);
    return child;
  }
}
