import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../data/vehiculo_repository.dart';
import '../database/database.dart';
import '../models/plan_mantenimiento.dart';
import '../models/registro_mantenimiento.dart';
import '../models/vehiculo.dart';
import 'api_client.dart';

/// Exportación e importación de datos locales (M-2, fase 1).
///
/// Todo vive en SQLite del dispositivo: sin esto, perder el teléfono pierde
/// años de historial. El formato es un JSON autocontenido por vehículo que
/// se comparte como archivo (WhatsApp, correo, Drive) y se re-importa en
/// cualquier instalación — incluida la migración a un teléfono nuevo.
class BackupService {
  static const schema = 'carmain-backup';
  static const version = 1;

  final VehiculoRepository _repo;
  final AppDatabase _db;

  BackupService(this._repo, this._db);

  // ─────────────────────────── Exportar ───────────────────────────

  /// Construye el JSON de respaldo de un vehículo (config + plan +
  /// registros + lecturas de odómetro).
  Future<Map<String, dynamic>> construirBackupVehiculo(String vehiculoId) async {
    final vehiculo = await _repo.getVehiculo(vehiculoId);
    if (vehiculo == null) {
      throw StateError('Vehículo no encontrado: $vehiculoId');
    }
    final plan = await _repo.getPlan(vehiculoId);
    final registros = await _repo.getRegistros(vehiculoId);
    final lecturas = await _repo.getLecturasKilometraje(vehiculoId);

    return {
      'schema': schema,
      'version': version,
      'exportadoEn': DateTime.now().toUtc().toIso8601String(),
      'vehiculo': vehiculo.toJson(),
      'plan': plan?.toJson(),
      'registros': registros.map((r) => r.toJson()).toList(),
      'lecturas': lecturas
          .map((l) => {
                'id': l.id,
                'vehiculoId': l.vehiculoId,
                'kilometraje': l.kilometraje,
                'fecha': l.fecha.toIso8601String(),
                'fuente': l.fuente,
              })
          .toList(),
    };
  }

  /// Exporta un vehículo y abre el share sheet con el archivo .json.
  /// Retorna la ruta del archivo generado (null si el usuario no comparte).
  Future<String?> exportarVehiculo(String vehiculoId) async {
    final data = await construirBackupVehiculo(vehiculoId);
    final vehiculo = await _repo.getVehiculo(vehiculoId);
    final nombre = _nombreArchivo(
        '${vehiculo?.marca}-${vehiculo?.modelo}-${vehiculo?.anio}');
    final ruta = await _escribirArchivo(nombre, data);
    await Share.shareXFiles(
      [XFile(ruta, mimeType: 'application/json')],
      subject: 'Backup CarMain · ${vehiculo?.nombreCompleto}',
    );
    return ruta;
  }

  /// Exporta TODO el garaje en un solo archivo.
  Future<String?> exportarTodo() async {
    final vehiculos = await _repo.getAllVehiculos();
    final data = <String, dynamic>{
      'schema': schema,
      'version': version,
      'exportadoEn': DateTime.now().toUtc().toIso8601String(),
      'vehiculos': <String, dynamic>{},
    };
    for (final v in vehiculos) {
      data['vehiculos'][v.id] = await construirBackupVehiculo(v.id);
    }
    final ruta =
        await _escribirArchivo(_nombreArchivo('garaje-completo'), data);
    await Share.shareXFiles(
      [XFile(ruta, mimeType: 'application/json')],
      subject: 'Backup CarMain · garaje completo',
    );
    return ruta;
  }

  String _nombreArchivo(String base) {
    final limpio = base
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9-]+'), '-')
        .replaceAll(RegExp(r'-+'), '-')
        .replaceAll(RegExp(r'^-|-$'), '');
    final fecha = DateTime.now().toIso8601String().substring(0, 10);
    return 'carmain-$limpio-$fecha.json';
  }

  Future<String> _escribirArchivo(String nombre, Map<String, dynamic> data) async {
    final tempDir = await getTemporaryDirectory();
    final ruta = p.join(tempDir.path, nombre);
    final file = File(ruta);
    await file.writeAsString(const JsonEncoder.withIndent('  ').convert(data));
    return ruta;
  }

  // ─────────────────── Nube (M-2 fase Plus) ───────────────────

  /// Construye el JSON del garaje completo (sin share sheet) para subirlo.
  Future<Map<String, dynamic>> construirBackupGaraje() async {
    final vehiculos = await _repo.getAllVehiculos();
    final data = <String, dynamic>{
      'schema': schema,
      'version': version,
      'exportadoEn': DateTime.now().toUtc().toIso8601String(),
      'vehiculos': <String, dynamic>{},
    };
    for (final v in vehiculos) {
      data['vehiculos'][v.id] = await construirBackupVehiculo(v.id);
    }
    return data;
  }

  /// Sube el backup del garaje a la cuenta (Plus). Retorna los bytes subidos.
  Future<int> respaldarEnNube(ApiClient api) async {
    final data = await construirBackupGaraje();
    final json = jsonEncode(data);
    await api.guardarBackupNube(json);
    return json.length;
  }

  /// Restaura el backup de la nube en este dispositivo. Retorna el número
  /// de vehículos importados (null si no hay backup guardado).
  Future<int?> restaurarDeNube(ApiClient api) async {
    final json = await api.obtenerBackupNube();
    if (json == null || json.isEmpty) return null;
    return importarJson(jsonDecode(json) as Map<String, dynamic>);
  }

  // ─────────────────────────── Importar ───────────────────────────

  /// Lee un archivo de backup (desde un path elegido con file_picker) e
  /// importa sus datos. Retorna el número de vehículos importados.
  Future<int> importarArchivo(String ruta) async {
    final raw = await File(ruta).readAsString();
    return importarJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  /// Importa el JSON de backup: un vehículo individual o un garaje completo.
  /// Upsert por id — re-importar sobre los mismos datos no duplica.
  Future<int> importarJson(Map<String, dynamic> data) async {
    if (data['schema'] != schema) {
      throw const FormatException(
          'Este archivo no es un backup de CarMain (schema desconocido).');
    }
    if ((data['version'] as int? ?? 0) > version) {
      throw const FormatException(
          'El backup es de una versión más nueva de la app. '
          'Actualiza CarMain antes de importarlo.');
    }

    final vehiculosData = <Map<String, dynamic>>[];
    if (data['vehiculos'] is Map) {
      // Garaje completo: cada valor es un backup individual.
      for (final v in (data['vehiculos'] as Map).values) {
        if (v is Map<String, dynamic>) vehiculosData.add(v);
      }
    } else if (data['vehiculo'] is Map<String, dynamic>) {
      vehiculosData.add(data);
    }

    if (vehiculosData.isEmpty) {
      throw const FormatException('El backup no contiene vehículos.');
    }

    var importados = 0;
    for (final backup in vehiculosData) {
      final vehiculoJson = backup['vehiculo'];
      if (vehiculoJson is! Map<String, dynamic>) continue;
      final vehiculo = Vehiculo.fromJson(vehiculoJson);
      await _repo.saveVehiculo(vehiculo);

      final planJson = backup['plan'];
      if (planJson is Map<String, dynamic>) {
        await _repo.savePlan(PlanMantenimiento.fromJson(planJson));
      }

      for (final rJson in (backup['registros'] as List? ?? const [])) {
        if (rJson is Map<String, dynamic>) {
          await _repo.saveRegistro(RegistroMantenimiento.fromJson(rJson));
        }
      }

      for (final lJson in (backup['lecturas'] as List? ?? const [])) {
        if (lJson is Map<String, dynamic>) {
          final fecha = DateTime.tryParse(lJson['fecha'] as String? ?? '');
          final km = lJson['kilometraje'] as int?;
          if (fecha == null || km == null) continue;
          final idRaw = (lJson['id'] as String?) ?? '';
          await _db.into(_db.lecturasKilometraje).insert(
                LecturasKilometrajeCompanion(
                  id: Value(idRaw.isNotEmpty
                      ? idRaw
                      : VehiculoRepository.newId()),
                  vehiculoId: Value(vehiculo.id),
                  kilometraje: Value(km),
                  fecha: Value(fecha),
                  fuente: Value((lJson['fuente'] as String?) ?? 'import'),
                ),
              );
        }
      }
      importados++;
    }
    debugPrint('[backup] importados $importados vehículo(s)');
    return importados;
  }
}
