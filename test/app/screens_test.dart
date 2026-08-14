// VaultKeeper — резервное копирование хранилища Obsidian через git.
// Copyright (C) 2026 Axawys
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version. See the LICENSE file for details.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:vaultkeeper/src/app/formatting.dart';
import 'package:vaultkeeper/src/app/providers.dart';
import 'package:vaultkeeper/src/app/theme.dart';
import 'package:vaultkeeper/src/core/backup/backup_service.dart';
import 'package:vaultkeeper/src/core/backup/restore_service.dart';
import 'package:vaultkeeper/src/core/data/app_config.dart';
import 'package:vaultkeeper/src/core/data/database.dart';
import 'package:vaultkeeper/src/core/git/backup_repo.dart';
import 'package:vaultkeeper/src/core/git/diff_parser.dart';
import 'package:vaultkeeper/src/core/paths.dart';
import 'package:vaultkeeper/src/core/stats/stats_repository.dart';
import 'package:vaultkeeper/src/features/dashboard/dashboard_screen.dart';
import 'package:vaultkeeper/src/features/statistics/statistics_screen.dart';
import 'package:vaultkeeper/src/features/timeline/day_screen.dart';
import 'package:vaultkeeper/src/features/timeline/diff_view.dart';
import 'package:vaultkeeper/src/features/timeline/timeline_screen.dart';

/// Некоторым экранам нужен экран побольше стандартных 800x600: `ListView`
/// строит детей лениво, и невидимое содержимое просто не существует для поиска.
bool _useLargeSurface = false;

void main() {
  setUpAll(() => initializeDateFormatting('ru'));

  setUp(() => _useLargeSurface = false);

  tearDown(() => _useLargeSurface = false);

  // Тип Override во flutter_riverpod 3 не экспортируется, поэтому списки
  // подмен строятся по месту, а хелпер оборачивает только сам экран.
  Widget app(Widget child) => MaterialApp(
    theme: buildTheme(Brightness.light),
    home: Scaffold(body: child),
  );

  Future<void> resizeIfNeeded(WidgetTester tester) async {
    if (!_useLargeSurface) {
      return;
    }
    await tester.binding.setSurfaceSize(const Size(1400, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
  }

  group('ненастроенное хранилище', () {
    testWidgets('обзор предлагает выбрать папку', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [vaultContextProvider.overrideWithValue(null)],
          child: app(DashboardScreen(onOpenSettings: () {})),
        ),
      );

      expect(find.text('Хранилище не выбрано'), findsOneWidget);
      expect(find.text('Открыть настройки'), findsOneWidget);
    });

    testWidgets('кнопка настроек действительно вызывает переход', (
      tester,
    ) async {
      var opened = false;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [vaultContextProvider.overrideWithValue(null)],
          child: app(DashboardScreen(onOpenSettings: () => opened = true)),
        ),
      );

      await tester.tap(find.text('Открыть настройки'));
      expect(opened, isTrue);
    });

    testWidgets('история сообщает, что бэкапов ещё нет', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [vaultContextProvider.overrideWithValue(null)],
          child: app(const TimelineScreen()),
        ),
      );

      expect(find.text('Хранилище не выбрано'), findsOneWidget);
    });

    testWidgets('статистика не показывает пустые графики', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [vaultContextProvider.overrideWithValue(null)],
          child: app(const StatisticsScreen()),
        ),
      );

      expect(find.text('Хранилище не выбрано'), findsOneWidget);
    });
  });

  group('темы', () {
    testWidgets('каждое оформление даёт рабочую цветовую схему', (tester) async {
      for (final mode in AppThemeMode.values) {
        for (final brightness in Brightness.values) {
          final theme = buildTheme(brightness, mode);
          expect(
            theme.colorScheme.surface,
            isNot(theme.colorScheme.onSurface),
            reason: 'фон и текст совпали: ${mode.name} / ${brightness.name}',
          );
        }
      }
    });

    test('тёмные палитры не переключаются светлыми', () {
      expect(AppThemeMode.monokai.isDarkOnly, isTrue);
      expect(AppThemeMode.oled.isDarkOnly, isTrue);
      // github и yaru есть в обоих вариантах и следуют системе.
      expect(AppThemeMode.github.followsSystem, isTrue);
      expect(AppThemeMode.yaru.followsSystem, isTrue);
    });

    test('OLED — настоящий чёрный, иначе смысла в нём нет', () {
      final scheme = buildTheme(Brightness.dark, AppThemeMode.oled).colorScheme;
      expect(scheme.surface, const Color(0xFF000000));
    });
  });

  group('внешний вид', () {
    test('свой цвет и схема строят рабочую палитру', () {
      for (final variant in AppSchemeVariant.values) {
        for (final brightness in Brightness.values) {
          final scheme = buildTheme(
            brightness,
            AppThemeMode.custom,
            ThemeCustomization(
              accentColor: const Color(0xFFE95420),
              variant: schemeVariantOf(variant),
            ),
          ).colorScheme;

          expect(
            scheme.surface,
            isNot(scheme.onSurface),
            reason: 'фон и текст совпали: ${variant.name} / ${brightness.name}',
          );
        }
      }
    });

    test('разные цвета акцента дают разные палитры', () {
      Color primaryFor(int argb) => buildTheme(
        Brightness.light,
        AppThemeMode.custom,
        ThemeCustomization(accentColor: Color(argb)),
      ).colorScheme.primary;

      expect(primaryFor(0xFFE95420), isNot(primaryFor(0xFF0969DA)));
    });

    test('масштаб меняет плотность в обе стороны', () {
      expect(const ThemeCustomization(scale: 1).densityStep, 0);
      expect(const ThemeCustomization(scale: 1.4).densityStep, greaterThan(0));
      expect(const ThemeCustomization(scale: 0.8).densityStep, lessThan(0));
      // Material не принимает плотность за пределами ±4, поэтому ограничиваем.
      expect(
        const ThemeCustomization(scale: 5).densityStep,
        lessThanOrEqualTo(2),
      );
    });

    test('шрифт попадает в тему', () {
      final theme = buildTheme(
        Brightness.light,
        AppThemeMode.custom,
        const ThemeCustomization(fontFamily: 'DejaVu Sans'),
      );

      expect(theme.textTheme.bodyMedium?.fontFamily, 'DejaVu Sans');
    });

    test('масштаб из конфига ограничен разумными пределами', () {
      AppConfig parse(Object? value) =>
          AppConfig.fromJson(<String, Object?>{'uiScale': value});

      expect(parse(3).uiScale, lessThanOrEqualTo(1.6));
      expect(parse(0.1).uiScale, greaterThanOrEqualTo(0.8));
      expect(parse(null).uiScale, 1);
    });
  });

  group('история календарём', () {
    setUp(() => _useLargeSurface = true);

    /// Календарь открывается на месяце последнего бэкапа.
    List<BackupCommit> twoDays() => <BackupCommit>[
      BackupCommit(
        sha: 'a' * 40,
        timestamp: DateTime(2026, 8, 14, 10),
        subject: 'rescue: 2026-08-14 10:00',
      ),
      BackupCommit(
        sha: 'b' * 40,
        timestamp: DateTime(2026, 8, 14, 9),
        subject: 'backup: 2026-08-14 09:00',
      ),
      BackupCommit(
        sha: 'c' * 40,
        timestamp: DateTime(2026, 8, 3, 9),
        subject: 'backup: 2026-08-03 09:00',
      ),
    ];

    Future<void> pumpCalendar(WidgetTester tester) async {
      await resizeIfNeeded(tester);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            vaultContextProvider.overrideWithValue(_fakeContext),
            commitsProvider.overrideWith((ref) async => twoDays()),
          ],
          child: app(const TimelineScreen()),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('показывает месяц последнего бэкапа и дни недели', (
      tester,
    ) async {
      await pumpCalendar(tester);

      expect(find.text('Август 2026'), findsOneWidget);
      expect(find.text('пн'), findsOneWidget);
      expect(find.text('вс'), findsOneWidget);
      // Все числа месяца на месте.
      expect(find.text('31'), findsOneWidget);
    });

    testWidgets('открывается на дне последнего бэкапа', (tester) async {
      await pumpCalendar(tester);

      // За 14 августа два бэкапа — оба показаны под календарём.
      expect(find.textContaining('14 августа 2026'), findsWidgets);
      expect(find.text('backup: 2026-08-14 09:00'), findsOneWidget);
      expect(find.text('rescue: 2026-08-14 10:00'), findsOneWidget);
      expect(find.text('спасательный'), findsOneWidget);
      expect(find.text('текущее'), findsOneWidget);
    });

    testWidgets('клик по другому дню показывает его бэкапы', (tester) async {
      await pumpCalendar(tester);

      await tester.tap(find.text('3'));
      await tester.pumpAndSettle();

      expect(find.text('backup: 2026-08-03 09:00'), findsOneWidget);
      expect(find.text('backup: 2026-08-14 09:00'), findsNothing);
    });

    testWidgets('день без бэкапов объясняет, что делать', (tester) async {
      await pumpCalendar(tester);

      await tester.tap(find.text('7'));
      await tester.pumpAndSettle();

      expect(find.text('Бэкапов в этот день не было'), findsOneWidget);
      expect(
        find.textContaining('день, отмеченный точкой'),
        findsOneWidget,
      );
    });

    testWidgets('переключение месяцев работает', (tester) async {
      await pumpCalendar(tester);

      await tester.tap(find.byTooltip('Предыдущий месяц'));
      await tester.pumpAndSettle();
      expect(find.text('Июль 2026'), findsOneWidget);

      await tester.tap(find.byTooltip('Следующий месяц'));
      await tester.pumpAndSettle();
      expect(find.text('Август 2026'), findsOneWidget);
    });

    testWidgets('пустая история объясняет, что делать', (tester) async {
      await resizeIfNeeded(tester);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            vaultContextProvider.overrideWithValue(_fakeContext),
            commitsProvider.overrideWith((ref) async => <BackupCommit>[]),
          ],
          child: app(const TimelineScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Бэкапов пока нет'), findsOneWidget);
    });
  });

  group('просмотр изменений', () {
    testWidgets('строки показаны с номерами и знаками', (tester) async {
      const raw = '''
diff --git a/note.md b/note.md
--- a/note.md
+++ b/note.md
@@ -1,3 +1,3 @@
 первая строка
-старый текст
+новый текст
''';

      await tester.pumpWidget(
        app(DiffView(diff: parseUnifiedDiff(raw, path: 'note.md'))),
      );
      await tester.pumpAndSettle();

      expect(find.text('первая строка'), findsOneWidget);
      expect(find.text('старый текст'), findsOneWidget);
      expect(find.text('новый текст'), findsOneWidget);
      // Знаки изменений и заголовок куска.
      expect(find.text('+'), findsOneWidget);
      expect(find.text('−'), findsOneWidget);
      expect(find.textContaining('@@'), findsOneWidget);
    });

    testWidgets('бинарный файл объясняется словами', (tester) async {
      final diff = parseUnifiedDiff(
        'Binary files a/картинка.png and b/картинка.png differ',
        path: 'картинка.png',
      );

      await tester.pumpWidget(app(DiffView(diff: diff)));
      await tester.pumpAndSettle();

      expect(find.textContaining('Бинарный файл'), findsOneWidget);
    });

    testWidgets('без изменений — понятное сообщение', (tester) async {
      await tester.pumpWidget(
        app(DiffView(diff: parseUnifiedDiff('', path: 'note.md'))),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('не изменилось'), findsOneWidget);
    });
  });

  group('экран изменений за день', () {
    setUp(() => _useLargeSurface = true);

    /// Тот же экран, что открывается кнопкой «Изменения», без подмены вёрстки:
    /// прошлый тест проверял DiffView в своей обёртке и поэтому не заметил,
    /// что в настоящей панели он не помещается.
    Future<void> pumpDay(WidgetTester tester, {int lines = 3}) async {
      await resizeIfNeeded(tester);

      final commit = BackupCommit(
        sha: 'a' * 40,
        timestamp: DateTime(2026, 8, 14, 10),
        subject: 'backup: 2026-08-14 10:00',
      );
      final raw = StringBuffer('@@ -1,$lines +1,$lines @@\n');
      for (var i = 0; i < lines; i++) {
        raw.writeln('+строка номер $i с достаточно длинным текстом, '
            'чтобы проверить перенос и ширину панели');
      }

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            vaultContextProvider.overrideWithValue(_fakeContext),
            databaseProvider.overrideWithValue(_testDatabase),
            commitsProvider.overrideWith((ref) async => <BackupCommit>[commit]),
            dayDetailsProvider.overrideWith(
              (ref, sha) async => DayDetails(
                commit: commit,
                previous: null,
                changes: const <FileChange>[
                  FileChange(kind: FileChangeKind.added, path: 'Заметки/новая.md'),
                  FileChange(kind: FileChangeKind.modified, path: 'note.md'),
                ],
                metric: null,
                previousMetric: null,
                directories: const <DirectoryMetric>[],
              ),
            ),
            fileDiffProvider.overrideWith(
              (ref, args) async =>
                  parseUnifiedDiff('$raw', path: args.path),
            ),
          ],
          child: MaterialApp(
            theme: buildTheme(Brightness.light),
            home: DayScreen(commitSha: commit.sha),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('содержимое файла видно сразу после открытия', (tester) async {
      await pumpDay(tester);

      expect(find.textContaining('строка номер 0'), findsOneWidget);
      expect(find.text('Заметки/новая.md'), findsOneWidget);
    });

    testWidgets('переключение файла показывает его содержимое', (tester) async {
      await pumpDay(tester);

      await tester.tap(find.text('note.md').first);
      await tester.pumpAndSettle();

      expect(find.textContaining('строка номер 0'), findsOneWidget);
    });

    testWidgets('большой файл не строится целиком', (tester) async {
      // Тысячи строк разом — именно на этом приложение подвисало.
      await pumpDay(tester, lines: 4000);

      // Отрисованы только видимые строки, а не весь файл.
      final rendered = tester
          .widgetList(find.textContaining('строка номер'))
          .length;
      expect(rendered, lessThan(200));
    });
  });

  group('статистика', () {
    setUp(() => _useLargeSurface = true);

    testWidgets('с единственным бэкапом показывает текущее состояние', (
      tester,
    ) async {
      await resizeIfNeeded(tester);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            vaultContextProvider.overrideWithValue(_fakeContext),
            // Без этой подмены экран открыл бы настоящую базу пользователя
            // в ~/.local/share/vaultkeeper.
            databaseProvider.overrideWithValue(_testDatabase),
            metricsProvider.overrideWith(
              (ref) async => <DailyMetric>[
                _metric('2026-08-14', 'aaa', words: 1234),
              ],
            ),
          ],
          child: app(const StatisticsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Не заглушка: видны значения, а не сообщение «нужно хотя бы два дня».
      expect(find.text('Слов'), findsOneWidget);
      // Значение встречается и в плитке, и на оси графика — обоим там место.
      // Разделитель разрядов в русской локали неразрывный, поэтому ожидание
      // строится тем же форматтером; его корректность проверяет formatting_test.
      expect(find.text(formatNumber(1234)), findsWidgets);
      expect(find.text('первый бэкап'), findsNWidgets(3));
      expect(
        find.textContaining('линия появится со следующего'),
        findsWidgets,
      );
    });

    testWidgets('каталоги переключаются и возвращают вид всего хранилища', (
      tester,
    ) async {
      await resizeIfNeeded(tester);
      await _seedDirectories(_testDatabase);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            vaultContextProvider.overrideWithValue(_fakeContext),
            databaseProvider.overrideWithValue(_testDatabase),
            metricsProvider.overrideWith(
              (ref) async => <DailyMetric>[
                _metric('2026-08-13', 'aaa', words: 100),
                _metric('2026-08-14', 'bbb', words: 200),
              ],
            ),
          ],
          child: app(const StatisticsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Пока ничего не выбрано — общий вид по всему хранилищу.
      expect(find.text('Слова, заметки и файлы'), findsOneWidget);
      expect(find.text('По типам файлов'), findsOneWidget);
      // Панели с таблицей каталогов больше нет.
      expect(find.text('По каталогам первого уровня'), findsNothing);
      // В корне хранилища каталога нет, поэтому в списке только настоящие.
      expect(find.text('корень хранилища'), findsNothing);

      // Имя каталога встречается и в списке слева, и в заголовке раздела,
      // поэтому жмём именно строку списка.
      final row = find.byKey(const ValueKey<String>('directory-Заметки'));
      await tester.tap(row);
      await tester.pumpAndSettle();

      // Выбран каталог: появились его графики, общий вид ушёл.
      expect(find.text('Заметки и объём текста'), findsOneWidget);
      expect(find.text('По типам файлов'), findsNothing);

      // Повторное нажатие возвращает статистику всего хранилища.
      await tester.tap(row);
      await tester.pumpAndSettle();

      expect(find.text('Заметки и объём текста'), findsNothing);
      expect(find.text('По типам файлов'), findsOneWidget);
    });

    testWidgets('несколько бэкапов за день дают одну точку', (tester) async {
      final container = ProviderContainer(
        overrides: [
          vaultContextProvider.overrideWithValue(_fakeContext),
          metricsProvider.overrideWith(
            (ref) async => <DailyMetric>[
              _metric('2026-08-13', 'aaa', words: 100),
              _metric('2026-08-14', 'bbb', words: 200),
              _metric('2026-08-14', 'ccc', words: 300),
            ],
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(metricsProvider.future);
      final visible = container.read(visibleMetricsProvider);

      expect(visible, hasLength(2));
      // Из двух бэкапов 14-го остаётся последний.
      expect(visible.last.wordCount, 300);
    });
  });
}

/// Контекст-заглушка: сервисы создаются, но в тестах не вызываются, поэтому
/// ни git, ни диск не задействованы — экраны получают данные из подменённых
/// провайдеров.
final BackupService _backupService = BackupService(
  vaultPath: '/tmp/vaultkeeper-test/vault',
  paths: AppPaths(
    configHome: '/tmp/vaultkeeper-test/config',
    dataHome: '/tmp/vaultkeeper-test/data',
  ),
);

/// Кэш в памяти: тесты не должны трогать базу пользователя.
final VaultKeeperDatabase _testDatabase = VaultKeeperDatabase.memory();

final VaultContext _fakeContext = VaultContext(
  vaultPath: _backupService.vaultPath,
  backupService: _backupService,
  restoreService: RestoreService(backupService: _backupService),
  statsRepository: StatsRepository(
    database: _testDatabase,
    repository: _backupService.repository,
    vaultId: _backupService.vaultId,
  ),
);

/// Наполняет кэш метриками двух каталогов за два дня.
Future<void> _seedDirectories(VaultKeeperDatabase database) async {
  for (final (String sha, String day, int notes) in <(String, String, int)>[
    ('aaa', '2026-08-13', 10),
    ('bbb', '2026-08-14', 12),
  ]) {
    await database.saveCommitMetrics(
      commit: BackupCommitsCompanion.insert(
        sha: sha,
        vaultId: _fakeContext.vaultId,
        committedAt: DateTime.parse('${day}T10:00:00'),
        subject: 'backup: $day 10:00',
      ),
      daily: DailyMetricsCompanion.insert(
        commitSha: sha,
        vaultId: _fakeContext.vaultId,
        day: day,
        totalBytes: 2048,
        fileCount: notes + 3,
        wordCount: notes * 100,
        markdownFileCount: notes,
      ),
      extensions: const <ExtensionMetricsCompanion>[],
      directories: <DirectoryMetricsCompanion>[
        DirectoryMetricsCompanion.insert(
          commitSha: sha,
          vaultId: _fakeContext.vaultId,
          directory: 'Заметки',
          fileCount: notes,
          totalBytes: 2048,
          wordCount: notes * 100,
        ),
        DirectoryMetricsCompanion.insert(
          commitSha: sha,
          vaultId: _fakeContext.vaultId,
          directory: 'Архив',
          fileCount: 3,
          totalBytes: 512,
          wordCount: 300,
        ),
        // Файлы в корне — не каталог, в списке появляться не должны.
        DirectoryMetricsCompanion.insert(
          commitSha: sha,
          vaultId: _fakeContext.vaultId,
          directory: '',
          fileCount: 2,
          totalBytes: 128,
          wordCount: 50,
        ),
      ],
    );
  }
}

DailyMetric _metric(String day, String sha, {int words = 100}) => DailyMetric(
  commitSha: sha,
  vaultId: 'vault-1',
  day: day,
  totalBytes: 1024,
  fileCount: 10,
  wordCount: words,
  markdownFileCount: 8,
);
