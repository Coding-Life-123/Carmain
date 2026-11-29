import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show Color;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../models/enums.dart';
import '../models/plan_mantenimiento.dart';
import '../models/registro_mantenimiento.dart';
import '../models/vehiculo.dart';
import '../utils/analitica_vehiculo.dart';
import '../utils/formato.dart';
import '../widgets/estado_plan.dart';

/// Genera el "Pasaporte Digital" del vehículo como PDF (M-9) — el beneficio
/// Plus prometido en el pricing: historial verificado exportable con QR.
///
/// Una página (MultiPage por si el historial desborda): configuración,
/// porcentaje de verificación, resumen del plan e historial con niveles
/// de confianza. Si hay sesión de taller activa, incluye el QR público.
class PasaportePdfService {
  static const _accent = PdfColor.fromInt(0xFF1C6E54);

  Future<String> generarYCompartir({
    required Vehiculo vehiculo,
    required ResumenAnaliticaVehiculo analitica,
    required List<RegistroMantenimiento> registros,
    required PlanMantenimiento? plan,
    String? urlCompartido,
  }) async {
    final doc = pw.Document();

    final qrImage = await _generarQr(urlCompartido);

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(36, 40, 36, 40),
        header: (context) => pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              'PASAPORTE DIGITAL DE MANTENIMIENTO',
              style: pw.TextStyle(
                fontSize: 10,
                fontWeight: pw.FontWeight.bold,
                color: _accent,
                letterSpacing: 1.2,
              ),
            ),
            pw.Text(
              'CarMain · ${vehiculo.nombreCompleto}',
              style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey),
            ),
          ],
        ),
        footer: (context) => pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            'Generado el ${formatearFecha(DateTime.now())} · CarMain',
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey),
          ),
        ),
        build: (context) => [
          _titulo(vehiculo),
          pw.SizedBox(height: 14),
          _seccionConfiguracion(vehiculo, analitica, qrImage),
          pw.SizedBox(height: 16),
          _seccionVerificacion(analitica),
          pw.SizedBox(height: 16),
          _seccionPlan(plan, vehiculo),
          pw.SizedBox(height: 16),
          _seccionHistorial(registros),
        ],
      ),
    );

    final bytes = await doc.save();
    final tempDir = await getTemporaryDirectory();
    final nombre = 'pasaporte-'
        '${vehiculo.marca}-${vehiculo.modelo}-${vehiculo.anio}'
        '.pdf'
        .toLowerCase()
        .replaceAll(' ', '-');
    final ruta = p.join(tempDir.path, nombre);
    await File(ruta).writeAsBytes(bytes, flush: true);

    await Share.shareXFiles(
      [XFile(ruta, mimeType: 'application/pdf')],
      subject: 'Pasaporte Digital · ${vehiculo.nombreCompleto}',
    );
    return ruta;
  }

  // ─────────────────────────── Secciones ───────────────────────────

  pw.Widget _titulo(Vehiculo vehiculo) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          '${vehiculo.marca} ${vehiculo.modelo} ${vehiculo.anio}',
          style: pw.TextStyle(
            fontSize: 22,
            fontWeight: pw.FontWeight.bold,
            color: PdfColors.black,
          ),
        ),
        if (vehiculo.trim != null && vehiculo.trim!.isNotEmpty)
          pw.Text(
            vehiculo.trim!,
            style: const pw.TextStyle(fontSize: 11, color: PdfColors.grey),
          ),
      ],
    );
  }

  pw.Widget _seccionConfiguracion(
    Vehiculo vehiculo,
    ResumenAnaliticaVehiculo analitica,
    pw.Image? qrImage,
  ) {
    pw.Widget fila(String etiqueta, String valor) => pw.Container(
          padding: const pw.EdgeInsets.symmetric(vertical: 4),
          decoration: const pw.BoxDecoration(
            border: pw.Border(
              bottom: pw.BorderSide(color: PdfColors.grey300, width: 0.5),
            ),
          ),
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.SizedBox(
                width: 130,
                child: pw.Text(
                  etiqueta,
                  style: const pw.TextStyle(
                    fontSize: 9,
                    color: PdfColors.grey700,
                  ),
                ),
              ),
              pw.Expanded(
                child: pw.Text(
                  valor,
                  style: pw.TextStyle(
                    fontSize: 9,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
        );

    final motor = vehiculo.motor;
    return pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Expanded(
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              _encabezadoSeccion('Configuración del vehículo'),
              fila('Kilometraje actual', '${formatearKm(vehiculo.kilometrajeActual)} km'),
              if (vehiculo.vin != null && vehiculo.vin!.isNotEmpty)
                fila('VIN / Chasis', vehiculo.vin!),
              if (vehiculo.placa != null && vehiculo.placa!.isNotEmpty)
                fila('Placa', vehiculo.placa!),
              fila(
                'Motor',
                '${motor.codigo}${motor.esOriginal ? '' : ' (swap${motor.originalCodigo != null ? ', orig. ${motor.originalCodigo}' : ''})'}',
              ),
              fila(
                'Transmisión',
                '${vehiculo.transmision.codigo}${vehiculo.transmision.esOriginal ? '' : ' (swap)'}',
              ),
              fila('Tracción', vehiculo.drivetrain.label),
              fila('Tipo de uso', vehiculo.tipoUso.label),
            ],
          ),
        ),
        if (qrImage != null) ...[
          pw.SizedBox(width: 18),
          pw.Column(
            children: [
              pw.Container(
                padding: const pw.EdgeInsets.all(6),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: PdfColors.grey300),
                ),
                child: qrImage,
              ),
              pw.SizedBox(height: 4),
              pw.SizedBox(
                width: 110,
                child: pw.Text(
                  'Ficha técnica en vivo (vigente mientras la sesión '
                  'de taller esté activa)',
                  textAlign: pw.TextAlign.center,
                  style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  pw.Widget _seccionVerificacion(ResumenAnaliticaVehiculo analitica) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        _encabezadoSeccion('Verificación del historial'),
        pw.Row(
          children: [
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(
                  horizontal: 14, vertical: 8),
              decoration: pw.BoxDecoration(
                color: _accent.withAlpha(0.12),
                borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
              ),
              child: pw.Text(
                '${analitica.porcentajeHistorialVerificado.toStringAsFixed(0)}% verificado',
                style: pw.TextStyle(
                  fontSize: 14,
                  fontWeight: pw.FontWeight.bold,
                  color: _accent,
                ),
              ),
            ),
            pw.SizedBox(width: 12),
            pw.Expanded(
              child: pw.Text(
                '${analitica.totalRegistros} registros · '
                '${analitica.registrosSelladosTaller} sellados por taller · '
                '${analitica.registrosConEvidencia} con evidencia documental',
                style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
              ),
            ),
          ],
        ),
      ],
    );
  }

  pw.Widget _seccionPlan(PlanMantenimiento? plan, Vehiculo vehiculo) {
    if (plan == null) {
      return pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          _encabezadoSeccion('Plan de mantenimiento'),
          pw.Text('Sin plan asignado.',
              style: pw.TextStyle(fontSize: 9, color: PdfColors.grey)),
        ],
      );
    }
    final resumen = ResumenPlan.de(plan, vehiculo.kilometrajeActual, vehiculo.tipoUso);
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        _encabezadoSeccion('Plan de mantenimiento'),
        pw.Text(
          '${resumen.total} ítems · ${resumen.vencidos} vencidos · '
          '${resumen.proximos} próximos · ${resumen.alDia} al día · '
          '${resumen.desconocidos} sin registro',
          style: pw.TextStyle(
            fontSize: 9,
            fontWeight: pw.FontWeight.bold,
            color: resumen.vencidos > 0 ? PdfColors.red700 : PdfColors.black,
          ),
        ),
      ],
    );
  }

  pw.Widget _seccionHistorial(List<RegistroMantenimiento> registros) {
    if (registros.isEmpty) {
      return pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          _encabezadoSeccion('Historial de mantenimiento'),
          pw.Text('Sin registros aún.',
              style: pw.TextStyle(fontSize: 9, color: PdfColors.grey)),
        ],
      );
    }

    // Más reciente primero.
    final ordenados = [...registros]
      ..sort((a, b) => b.fecha.compareTo(a.fecha));

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        _encabezadoSeccion('Historial de mantenimiento'),
        pw.Table.fromTextArray(
          border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
          headerStyle: pw.TextStyle(
            fontSize: 8,
            fontWeight: pw.FontWeight.bold,
            color: PdfColors.white,
          ),
          headerDecoration: const pw.BoxDecoration(color: PdfColors.black),
          headerAlignment: pw.Alignment.centerLeft,
          cellAlignment: pw.Alignment.centerLeft,
          cellStyle: const pw.TextStyle(fontSize: 8),
          headers: ['Fecha', 'Km', 'Servicios', 'Costo', 'Verificación'],
          data: [
            for (final r in ordenados)
              [
                formatearFecha(r.fecha),
                formatearKm(r.kilometraje),
                r.itemsRealizados.map((i) => i.descripcion).join(', '),
                r.costo != null ? formatearCop(r.costo!) : '—',
                switch (r.nivelVerificacion) {
                  NivelVerificacionHistorial.selladoTaller => 'Nivel 3 · Taller',
                  NivelVerificacionHistorial.conEvidencia => 'Nivel 2 · Evidencia',
                  _ => 'Nivel 1 · Declarado',
                },
              ],
          ],
        ),
      ],
    );
  }

  pw.Widget _encabezadoSeccion(String titulo) {
    return pw.Container(
      margin: const pw.EdgeInsets.only(bottom: 6),
      child: pw.Text(
        titulo.toUpperCase(),
        style: pw.TextStyle(
          fontSize: 9,
          fontWeight: pw.FontWeight.bold,
          color: _accent,
          letterSpacing: 1,
        ),
      ),
    );
  }

  /// QR con la URL pública de la sesión de taller (si hay una activa).
  Future<pw.Image?> _generarQr(String? url) async {
    if (url == null || url.isEmpty) return null;
    try {
      final byteData = await QrPainter(
        data: url,
        version: QrVersions.auto,
        gapless: true,
        color: const Color(0xFF000000),
      ).toImageData(200);
      if (byteData == null) return null;
      final Uint8List datos = byteData.buffer.asUint8List();
      return pw.Image(pw.MemoryImage(datos));
    } catch (e) {
      debugPrint('[pasaporte_pdf] error generando QR: $e');
      return null;
    }
  }
}
