import 'dart:convert';
import 'enums.dart';

class PropuestaItemModel {
  final String? itemId;
  final CategoriaMantenimiento categoria;
  final TipoComponente componenteAplica;
  final String descripcion;

  const PropuestaItemModel({
    this.itemId,
    required this.categoria,
    required this.componenteAplica,
    required this.descripcion,
  });

  factory PropuestaItemModel.fromJson(Map<String, dynamic> json) {
    final descRaw = json['descripcion'];
    final descLimpia = descRaw is String && descRaw.trim().isNotEmpty
        ? descRaw.trim()
        : 'Mantenimiento realizado';
    return PropuestaItemModel(
      itemId: json['itemId'] is String ? json['itemId'] as String : null,
      categoria: CategoriaMantenimiento.values.firstWhere(
        (c) => c.name == json['categoria'],
        orElse: () => CategoriaMantenimiento.inspeccion,
      ),
      componenteAplica: TipoComponente.values.firstWhere(
        (c) => c.name == json['componenteAplica'],
        orElse: () => TipoComponente.otro,
      ),
      descripcion: descLimpia,
    );
  }

  Map<String, dynamic> toJson() => {
        'itemId': itemId,
        'categoria': categoria.name,
        'componenteAplica': componenteAplica.name,
        'descripcion': descripcion,
      };
}

class PropuestaAdjuntoModel {
  final String id;
  final String nombre;
  final String mime;
  final int bytes;

  const PropuestaAdjuntoModel({
    required this.id,
    required this.nombre,
    required this.mime,
    required this.bytes,
  });

  factory PropuestaAdjuntoModel.fromJson(Map<String, dynamic> json) {
    final rawBytes = json['bytes'];
    final parsedBytes =
        rawBytes is num && rawBytes.isFinite && rawBytes >= 0 ? rawBytes.toInt() : 0;
    return PropuestaAdjuntoModel(
      id: json['id'] is String ? json['id'] as String : '',
      nombre: json['nombre'] is String ? json['nombre'] as String : 'adjunto',
      mime: json['mime'] is String ? json['mime'] as String : 'image/jpeg',
      bytes: parsedBytes,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'nombre': nombre,
        'mime': mime,
        'bytes': bytes,
      };
}

class PropuestaMecanicoModel {
  final String id;
  final String sesionId;
  final String vehiculoId;
  final DateTime creadaEn;
  final DateTime recibidaEn;
  final String? taller;
  final String? mecanicoNombre;
  final int kilometraje;
  final String fecha;
  final double? costo;
  final String moneda;
  final String? notas;
  final List<PropuestaItemModel> itemsRealizados;
  final List<PropuestaAdjuntoModel> adjuntos;
  final String estado; // 'pendiente' | 'aceptada' | 'rechazada'

  const PropuestaMecanicoModel({
    required this.id,
    required this.sesionId,
    required this.vehiculoId,
    required this.creadaEn,
    required this.recibidaEn,
    this.taller,
    this.mecanicoNombre,
    required this.kilometraje,
    required this.fecha,
    this.costo,
    this.moneda = 'COP',
    this.notas,
    required this.itemsRealizados,
    this.adjuntos = const [],
    this.estado = 'pendiente',
  });

  factory PropuestaMecanicoModel.fromJson(
    Map<String, dynamic> json, {
    required String sesionId,
    required String vehiculoId,
    String estado = 'pendiente',
    DateTime? recibidaEn,
  }) {
    String? taller;
    String? mecanicoNombre;
    final mecanicoRaw = json['mecanico'];
    if (mecanicoRaw is Map) {
      taller = mecanicoRaw['taller'] is String ? mecanicoRaw['taller'] as String : null;
      mecanicoNombre =
          mecanicoRaw['nombre'] is String ? mecanicoRaw['nombre'] as String : null;
    } else if (mecanicoRaw is String) {
      taller = mecanicoRaw;
    }

    final rawItemsField = json['itemsRealizados'] ?? json['items'];
    final itemsRaw = rawItemsField is List ? rawItemsField : const [];
    final items = itemsRaw
        .whereType<Map>()
        .map((e) => PropuestaItemModel.fromJson(Map<String, dynamic>.from(e)))
        .toList();

    final rawAdjuntosField = json['adjuntos'];
    final adjuntosRaw = rawAdjuntosField is List ? rawAdjuntosField : const [];
    final adjuntos = adjuntosRaw
        .whereType<Map>()
        .map((e) => PropuestaAdjuntoModel.fromJson(Map<String, dynamic>.from(e)))
        .toList();

    DateTime parsedCreadaEn;
    try {
      final cr = json['creadaEn'];
      parsedCreadaEn = cr is String ? DateTime.parse(cr) : DateTime.now();
    } catch (_) {
      parsedCreadaEn = DateTime.now();
    }

    final kmRaw = json['kilometraje'];
    final km = kmRaw is num && kmRaw.isFinite && kmRaw >= 0 && kmRaw <= 5000000
        ? kmRaw.toInt()
        : 0;
    final costoRaw = json['costo'];
    final double? costo =
        costoRaw is num && costoRaw.isFinite && costoRaw >= 0 ? costoRaw.toDouble() : null;

    return PropuestaMecanicoModel(
      id: (json['id'] is String && (json['id'] as String).isNotEmpty)
          ? json['id'] as String
          : DateTime.now().millisecondsSinceEpoch.toString(),
      sesionId: sesionId,
      vehiculoId: vehiculoId,
      creadaEn: parsedCreadaEn,
      recibidaEn: recibidaEn ?? DateTime.now(),
      taller: taller,
      mecanicoNombre: mecanicoNombre,
      kilometraje: km,
      fecha: json['fecha'] is String ? json['fecha'] as String : '',
      costo: costo,
      moneda: json['moneda'] is String ? json['moneda'] as String : 'COP',
      notas: json['notas'] is String ? json['notas'] as String : null,
      itemsRealizados: items,
      adjuntos: adjuntos,
      estado: estado,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'sesionId': sesionId,
        'vehiculoId': vehiculoId,
        'creadaEn': creadaEn.toIso8601String(),
        'recibidaEn': recibidaEn.toIso8601String(),
        'mecanico': {
          'taller': taller,
          'nombre': mecanicoNombre,
        },
        'kilometraje': kilometraje,
        'fecha': fecha,
        'costo': costo,
        'moneda': moneda,
        'notas': notas,
        'itemsRealizados': itemsRealizados.map((e) => e.toJson()).toList(),
        'adjuntos': adjuntos.map((e) => e.toJson()).toList(),
        'estado': estado,
      };

  String get jsonCrudo => jsonEncode(toJson());
}

