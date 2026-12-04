import 'package:drift/drift.dart';

/// Respaldo para plataformas sin implementación de base de datos soportada.
QueryExecutor openConnection() {
  throw UnsupportedError(
    'No se pudo abrir AppDatabase en esta plataforma.',
  );
}
