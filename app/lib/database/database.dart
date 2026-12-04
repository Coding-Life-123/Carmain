import 'package:drift/drift.dart';

import 'connection.dart';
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
  /// el almacenamiento local de la plataforma (SQLite nativo o Wasm en Web).
  AppDatabase([QueryExecutor? executor]) : super(executor ?? openConnection());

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

  /// Vacía todas las tablas locales (usado al cerrar sesión en navegadores Web
  /// para evitar dejar datos residuales en dispositivos compartidos).
  Future<void> limpiarTodo() => transaction(() async {
        for (final table in allTables) {
          await delete(table).go();
        }
      });
}
