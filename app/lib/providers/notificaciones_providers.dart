import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../database/database.dart';
import '../models/plan_mantenimiento.dart';
import '../models/vehiculo.dart';
import '../services/notificaciones_service.dart';
import 'providers.dart';

/// Instancia singleton del servicio de notificaciones (M-1).
final notificacionesServiceProvider =
    Provider<NotificacionesService>((ref) => NotificacionesService());

/// Fecha de la última lectura de odómetro de un vehículo (null si nunca).
final ultimaLecturaFechaProvider =
    FutureProvider.family<DateTime?, String>((ref, vehiculoId) async {
  final lecturas =
      await ref.watch(repositoryProvider).getLecturasKilometraje(vehiculoId);
  if (lecturas.isEmpty) return null;
  // getLecturasKilometraje ordena por fecha ascendente.
  return lecturas.last.fecha;
});

/// Días sin actualizar el odómetro a partir de los cuales se recuerda (M-1).
const diasRecordatorioOdometro = 45;

/// Etiqueta legible del tipo de obligación legal (M-5).
String etiquetaObligacion(String tipo) {
  return switch (tipo) {
    'soat' => 'SOAT',
    'rtm' => 'Revisión técnico-mecánica',
    'rodamiento' => 'Impuesto de rodamiento',
    _ => 'Obligación',
  };
}

/// Evaluación de notificaciones de un vehículo.
class EvaluacionNotificacionesVehiculo {
  const EvaluacionNotificacionesVehiculo({
    required this.vehiculo,
    required this.vencidos,
    required this.urgentes,
    required this.odometroDesactualizado,
    required this.obligacionesVencidas,
    required this.obligacionesProximas,
    this.itemProximo,
    this.fechaProximoVencimiento,
  });

  final Vehiculo vehiculo;

  /// Ítems vencidos — notificación inmediata crítica.
  final List<ItemPlanEvaluado> vencidos;

  /// Ítems próximos con urgencia (≤300 km o ≤15 días) — inmediata suave.
  final List<ItemPlanEvaluado> urgentes;

  /// Última lectura de odómetro con más de 45 días — recordar actualizar.
  final bool odometroDesactualizado;

  /// Obligaciones legales vencidas (SOAT/RTM/rodamiento — M-5): multa real.
  final List<ObligacionRow> obligacionesVencidas;

  /// Obligaciones que vencen en ≤30 días.
  final List<ObligacionRow> obligacionesProximas;

  /// Ítem que vencerá primero (para programar la notificación futura).
  final ItemPlanEvaluado? itemProximo;

  /// Fecha estimada en la que [itemProximo] entra en "próximo".
  final DateTime? fechaProximoVencimiento;
}

/// ID numérico determinista (FNV-1a) para notificaciones: estable entre
/// ejecuciones — re-programar con el mismo id reemplaza la anterior.
int idNotificacionEstable(String clave) {
  var h = 0x811c9dc5;
  for (final c in clave.codeUnits) {
    h ^= c;
    h = (h * 0x01000193) & 0x7FFFFFFF;
  }
  return h & 0x3FFFFFFF;
}

/// Evalúa todos los vehículos del garaje y produce las notificaciones
/// pendientes (M-1): vencidos, urgentes, odómetro desactualizado y el
/// próximo vencimiento programable por vehículo.
final evaluacionNotificacionesProvider =
    Provider<List<EvaluacionNotificacionesVehiculo>>((ref) {
  final garaje = ref.watch(vehiculosGarajeProvider).value;
  if (garaje == null || garaje.isEmpty) return const [];

  final ahora = DateTime.now();
  final resultado = <EvaluacionNotificacionesVehiculo>[];

  for (final entrada in garaje) {
    final vehiculo = entrada.vehiculo;
    final evaluado = ref.watch(planEvaluadoProvider(vehiculo.id)).value;
    final kmPorDia = ref.watch(ritmoUsoProvider(vehiculo.id)).value?.kmPorDia;
    final ultimaLectura = ref.watch(ultimaLecturaFechaProvider(vehiculo.id));
    final obligaciones = ref.watch(obligacionesProvider(vehiculo.id)).value ??
        const <ObligacionRow>[];

    final vencidos = <ItemPlanEvaluado>[];
    final urgentes = <ItemPlanEvaluado>[];
    ItemPlanEvaluado? proximo;
    int diasProximo = -1;

    for (final item in evaluado?.itemsOrdenados ?? const <ItemPlanEvaluado>[]) {
      if (item.estado == EstadoItem.vencido) {
        vencidos.add(item);
        continue;
      }
      if (item.estado == EstadoItem.proximo) {
        if (item.urgente) urgentes.add(item);
        continue;
      }
      // Ítems "ok": candidato a programar el próximo vencimiento.
      final dias = item.item.diasRestantesEfectivos(
        vehiculo.kilometrajeActual,
        vehiculo.tipoUso,
        kmPorDia: kmPorDia,
        ahora: ahora,
      );
      if (dias != null && dias > 0 && (diasProximo < 0 || dias < diasProximo)) {
        diasProximo = dias;
        proximo = item;
      }
    }

    // Fecha en la que el ítem entra en zona "próximo": vencimiento menos
    // el umbral proporcional de días (12% del intervalo, clamp 7–45).
    DateTime? fechaProximo;
    if (proximo != null && evaluado != null) {
      final meses = proximo.item.intervaloEfectivoMeses(vehiculo.tipoUso);
      final umbralDias =
          meses == null ? 35 : (meses * 30.4375 * 0.12).round().clamp(7, 45);
      fechaProximo = ahora.add(Duration(days: diasProximo - umbralDias));
      if (!fechaProximo.isAfter(ahora.add(const Duration(hours: 1)))) {
        fechaProximo = ahora.add(const Duration(hours: 1));
      }
    }

    // Última lectura con más de 45 días → recordar actualizar odómetro.
    final fechaLectura = ultimaLectura.value;
    final odometroViejo = fechaLectura != null &&
        ahora.difference(fechaLectura).inDays >= diasRecordatorioOdometro;

    // M-5: obligaciones legales — vencidas y por vencer (≤30 días).
    final obligVencidas = <ObligacionRow>[];
    final obligProximas = <ObligacionRow>[];
    for (final ob in obligaciones) {
      final dias = ob.venceEn.difference(ahora).inDays;
      if (dias < 0) {
        obligVencidas.add(ob);
      } else if (dias <= 30) {
        obligProximas.add(ob);
      }
    }

    resultado.add(EvaluacionNotificacionesVehiculo(
      vehiculo: vehiculo,
      vencidos: vencidos,
      urgentes: urgentes,
      odometroDesactualizado: odometroViejo,
      obligacionesVencidas: obligVencidas,
      obligacionesProximas: obligProximas,
      itemProximo: proximo,
      fechaProximoVencimiento: fechaProximo,
    ));
  }

  return resultado;
});
