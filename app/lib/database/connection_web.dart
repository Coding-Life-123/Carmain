import 'package:drift/drift.dart';
import 'package:drift/wasm.dart';
import 'package:flutter/foundation.dart';

/// Abre la base Drift sobre SQLite Wasm (OPFS/IndexedDB) en Web.
QueryExecutor openConnection() {
  return LazyDatabase(() async {
    final result = await WasmDatabase.open(
      databaseName: 'carmain_db',
      sqlite3Uri: Uri.parse('sqlite3.wasm'),
      driftWorkerUri: Uri.parse('drift_worker.js'),
    );
    if (result.missingFeatures.isNotEmpty) {
      debugPrint(
        '[db-web] usando ${result.chosenImplementation.name}; '
        'capacidades ausentes: ${result.missingFeatures}',
      );
    }
    return result.resolvedExecutor;
  });
}
