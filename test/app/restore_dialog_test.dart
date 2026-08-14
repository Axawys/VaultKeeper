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
import 'package:vaultkeeper/src/app/operations.dart';
import 'package:vaultkeeper/src/app/theme.dart';
import 'package:vaultkeeper/src/core/backup/restore_service.dart';
import 'package:vaultkeeper/src/core/git/backup_repo.dart';
import 'package:vaultkeeper/src/features/timeline/restore_dialog.dart';

void main() {
  setUpAll(() => initializeDateFormatting('ru'));

  final commit = BackupCommit(
    sha: 'a' * 40,
    timestamp: DateTime(2026, 8, 13, 10),
    subject: 'backup: 2026-08-13 10:00',
  );

  RestorePreview preview(int fileCount) => RestorePreview(
    targetSha: commit.sha,
    targetCommit: commit,
    changes: <FileChange>[
      for (var i = 0; i < fileCount; i++)
        FileChange(
          kind: FileChangeKind.values[i % 3],
          path: 'Заметки/подпапка/заметка-$i.md',
        ),
    ],
    hasUncommittedChanges: false,
  );

  Future<void> openDialog(WidgetTester tester, RestorePreview data) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          restorePreviewProvider(commit.sha).overrideWith((ref) async => data),
        ],
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => showRestoreDialog(context, ref, commit),
                  child: const Text('Откатиться'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Откатиться'));
    await tester.pumpAndSettle();
  }

  testWidgets('превью отката показывается, а не подвешивает окно', (
    tester,
  ) async {
    await openDialog(tester, preview(3));

    expect(find.text('Откатить хранилище?'), findsOneWidget);
    expect(find.textContaining('Будет удалено'), findsOneWidget);
    expect(find.text('Заметки/подпапка/заметка-0.md'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('длинный список файлов не ломает раскладку диалога', (
    tester,
  ) async {
    await openDialog(tester, preview(3000));

    expect(find.text('Откатить хранилище?'), findsOneWidget);
    expect(find.textContaining('Затронутые файлы'), findsOneWidget);
    // Список ленивый: три тысячи путей не превращаются в три тысячи виджетов.
    expect(
      find.textContaining('Заметки/подпапка/заметка-').evaluate().length,
      lessThan(200),
    );
    expect(tester.takeException(), isNull);
  });
}
