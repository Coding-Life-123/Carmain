import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Abre la base SQLite nativa en disco (Android, iOS, desktop).
QueryExecutor openConnection() {
  return LazyDatabase(() async {
    final dbFolder = await getApplicationDocumentsDirectory();
    final file = File(p.join(dbFolder.path, 'carmain.sqlite'));
    return NativeDatabase.createInBackground(
      file,
      setup: (db) {
        // Optimización para SQLite en móvil.
        db.execute('PRAGMA journal_mode = WAL;');
        db.execute('PRAGMA synchronous = NORMAL;');
        db.execute('PRAGMA cache_size = -4000;');
        db.execute('PRAGMA foreign_keys = ON;');
      },
    );
  });
}
