import 'package:drift/drift.dart';

/// Tabla de vehículos. Los campos complejos anidados (motor, transmisión,
/// componentes extra) se guardan como JSON porque se cargan completos
/// y no se consultan por subcampo.
@DataClassName('VehiculoRow')
class Vehiculos extends Table {
  TextColumn get id => text()();
  TextColumn get propietarioId => text()();
  IntColumn get tipoVehiculo => integer().withDefault(const Constant(0))(); // TipoVehiculo.index
  TextColumn get marca => text()();
  TextColumn get modelo => text()();
  IntColumn get anio => integer()();
  TextColumn get trim => text().nullable()();
  TextColumn get vin => text().nullable()();
  IntColumn get drivetrain => integer()(); // Drivetrain.index
  TextColumn get motorJson => text()(); // JSON serializado
  TextColumn get transmisionJson => text()(); // JSON serializado
  TextColumn get componentesExtraJson => text().withDefault(const Constant('[]'))();
  IntColumn get kilometrajeActual => integer().withDefault(const Constant(0))();
  IntColumn get tipoUso => integer().withDefault(const Constant(0))();
  TextColumn get notasUso => text().nullable()();
  TextColumn get planMantenimientoId => text().nullable()();
  TextColumn get fotoPath => text().nullable()();
  TextColumn get placa => text().nullable()();
  DateTimeColumn get fechaMatricula => dateTime().nullable()();

  /// M-13: vehículo archivado (vendido/retirado). Se conserva TODO el
  /// historial — es valor de reventa (pasaporte digital) — pero sale del
  /// flujo activo del garaje.
  BoolColumn get archivado => boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}

/// Tabla de planes de mantenimiento. Los items se guardan como JSON.
@TableIndex(name: 'idx_planes_vehiculo', columns: {#vehiculoId})
@DataClassName('PlanMantenimientoRow')
class PlanesMantenimiento extends Table {
  TextColumn get id => text()();
  TextColumn get vehiculoId => text()();
  IntColumn get version => integer().withDefault(const Constant(1))();
  DateTimeColumn get fechaGeneracion => dateTime()();
  TextColumn get itemsJson => text().withDefault(const Constant('[]'))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}

/// Tabla de registros de mantenimiento realizado.
@TableIndex(
  name: 'idx_registros_vehiculo_fecha',
  columns: {#vehiculoId, #fecha},
)
@DataClassName('RegistroMantenimientoRow')
class RegistrosMantenimiento extends Table {
  TextColumn get id => text()();
  TextColumn get vehiculoId => text()();
  DateTimeColumn get fecha => dateTime()();
  IntColumn get kilometraje => integer()();
  TextColumn get itemsRealizadosJson => text().withDefault(const Constant('[]'))();
  RealColumn get costo => real().nullable()();
  TextColumn get moneda => text().withDefault(const Constant('COP'))();
  TextColumn get taller => text().nullable()();
  TextColumn get sesionTallerId => text().nullable()();
  TextColumn get notas => text().nullable()();
  TextColumn get evidenciaJson => text().withDefault(const Constant('[]'))();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}

/// Tabla de sesiones de compartido con mecánico.
@TableIndex(
  name: 'idx_sesiones_vehiculo_activa',
  columns: {#vehiculoId, #activa, #expiresAt},
)
@DataClassName('SesionMecanicoRow')
class SesionesMecanico extends Table {
  TextColumn get id => text()(); // código/invite corto de sesión (ej: A7F9K2)
  TextColumn get tokenLargo => text().nullable()(); // token seguro de alta entropía
  TextColumn get vehiculoId => text()();
  TextColumn get duenoDeviceId => text()();
  TextColumn get mecanicoDeviceId => text().nullable()();
  BoolColumn get activa => boolean().withDefault(const Constant(true))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get expiresAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Tabla de lecturas periódicas de kilometraje para proyectar km/día y predicción de desgaste.
@TableIndex(
  name: 'idx_lecturas_vehiculo_fecha',
  columns: {#vehiculoId, #fecha},
)
@DataClassName('LecturaKilometrajeRow')
class LecturasKilometraje extends Table {
  TextColumn get id => text()();
  TextColumn get vehiculoId => text()();
  IntColumn get kilometraje => integer()();
  DateTimeColumn get fecha => dateTime()();
  TextColumn get fuente => text()(); // 'creacion' | 'odometro' | 'mantenimiento'

  @override
  Set<Column> get primaryKey => {id};
}

/// Tabla de propuestas de servicio recibidas desde la web del mecánico.
@TableIndex(
  name: 'idx_propuestas_vehiculo_estado',
  columns: {#vehiculoId, #estado},
)
@DataClassName('PropuestaRecibidaRow')
class PropuestasRecibidas extends Table {
  TextColumn get id => text()(); // UUID de la propuesta
  TextColumn get sesionId => text()(); // código o token de sesión
  TextColumn get vehiculoId => text()();
  TextColumn get jsonCrudo => text()(); // Payload completo de PropuestaV1 en JSON
  TextColumn get estado => text().withDefault(const Constant('pendiente'))(); // 'pendiente' | 'aceptada' | 'rechazada'
  DateTimeColumn get recibidaEn => dateTime()();
  DateTimeColumn get procesadaEn => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Obligaciones legales del vehículo con vencimiento por fecha (M-5):
/// SOAT, RTM (revisión técnico-mecánica), rodamiento, etc. Colombia:
/// multas reales por dejarlos vencer — el recordatorio con más dientes
/// del mercado local.
@TableIndex(
  name: 'idx_obligaciones_vehiculo_vence',
  columns: {#vehiculoId, #venceEn},
)
@DataClassName('ObligacionRow')
class Obligaciones extends Table {
  TextColumn get id => text()();
  TextColumn get vehiculoId => text()();

  /// 'soat' | 'rtm' | 'rodamiento' | 'otro'
  TextColumn get tipo => text()();

  /// Fecha de vencimiento de la obligación.
  DateTimeColumn get venceEn => dateTime()();

  /// Nota opcional (p. ej. aseguradora, número de póliza).
  TextColumn get notas => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}
