import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'tables.dart';

part 'database.g.dart';

/// Base de datos local del dispositivo (local-first).
///
/// Toda la información del vehículo vive aquí, en el dispositivo del dueño.
/// No hay servidor central de datos — esta DB es la copia autoritativa.
@DriftDatabase(tables: [
  Vehiculos,
  PlanesMantenimiento,
  RegistrosMantenimiento,
  SesionesMecanico,
  LecturasKilometraje,
  PropuestasRecibidas,
  Obligaciones,
])
class AppDatabase extends _$AppDatabase {
  /// [executor] permite inyectar una conexión distinta — en tests, una
  /// base en memoria (`NativeDatabase.memory()`). En producción se usa
  /// el archivo local del dispositivo.
  AppDatabase([QueryExecutor? executor]) : super(executor ?? _openConnection());

  @override
  int get schemaVersion => 8;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) => m.createAll(),
        onUpgrade: (m, from, to) async {
          if (from < 2) {
            await m.createTable(lecturasKilometraje);
            await m.addColumn(
                registrosMantenimiento, registrosMantenimiento.sesionTallerId);
          }
          if (from < 3) {
            await m.addColumn(vehiculos, vehiculos.placa);
            await m.addColumn(vehiculos, vehiculos.fechaMatricula);
            await m.addColumn(
                registrosMantenimiento, registrosMantenimiento.moneda);
          }
          if (from < 4) {
            await m.createTable(propuestasRecibidas);
            await m.addColumn(sesionesMecanico, sesionesMecanico.tokenLargo);
          }
          if (from < 5) {
            await m.addColumn(vehiculos, vehiculos.fotoPath);
          }
          if (from < 6) {
            await m.createIndex(idxPlanesVehiculo);
            await m.createIndex(idxRegistrosVehiculoFecha);
            await m.createIndex(idxSesionesVehiculoActiva);
            await m.createIndex(idxLecturasVehiculoFecha);
            await m.createIndex(idxPropuestasVehiculoEstado);
          }
          if (from < 7) {
            // M-13: archivado de vehículos (se conserva el historial).
            await m.addColumn(vehiculos, vehiculos.archivado);
            // M-5: obligaciones legales (SOAT/RTM/rodamiento).
            await m.createTable(obligaciones);
            await m.createIndex(idxObligacionesVehiculoVence);
          }
          if (from < 8) {
            await m.addColumn(vehiculos, vehiculos.tipoVehiculo);
          }
        },
      );
}

LazyDatabase _openConnection() {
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
