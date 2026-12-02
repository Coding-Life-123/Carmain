import '../models/enums.dart';
import '../models/plan_mantenimiento.dart';
import '../models/registro_mantenimiento.dart';

/// Ritmo diario de conducción calibrado a partir de lecturas de odómetro o
/// cambios de aceite consecutivos.
class RitmoUso {
  const RitmoUso({
    required this.kmPorDia,
    required this.fuente,
    this.segmentos = 0,
  });

  final double kmPorDia;

  /// Origen de la estimación: `'odometro'` o `'aceite'`.
  final String fuente;

  /// Cantidad de segmentos válidos usados en el cálculo (útil para la UI).
  final int segmentos;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RitmoUso &&
          runtimeType == other.runtimeType &&
          kmPorDia == other.kmPorDia &&
          fuente == other.fuente &&
          segmentos == other.segmentos;

  @override
  int get hashCode => Object.hash(kmPorDia, fuente, segmentos);
}

/// Resultado interno del cálculo por cambios de aceite con conteo de segmentos.
class ResultadoRitmoAceite {
  const ResultadoRitmoAceite({
    required this.kmPorDia,
    required this.segmentos,
  });

  final double kmPorDia;
  final int segmentos;
}

/// Proyección resumida de un ítem del plan (aceite u otro mantenimiento próximo).
class ProyeccionItem {
  const ProyeccionItem({
    required this.item,
    required this.diasRestantes,
    required this.fechaEstimada,
    this.proximoKm,
  });

  final ItemMantenimiento item;
  final int diasRestantes;
  final DateTime fechaEstimada;
  final int? proximoKm;
}

/// Resumen de proyecciones para la tarjeta "Tu uso" y la ficha del garaje.
class ProyeccionServicios {
  const ProyeccionServicios({
    this.aceite,
    this.siguienteGeneral,
    this.proximoCualquiera,
  });

  final ProyeccionItem? aceite;
  final ProyeccionItem? siguienteGeneral;
  final ProyeccionItem? proximoCualquiera;
}

/// Tope máximo de sanidad diaria (km/día), alineado con `calcularKmPorDia`.
const double maxKmPorDiaSanidad = 800.0;

/// Ventana temporal máxima para segmentos válidos de cambios de aceite.
const int ventanaDiasAceite = 365;

/// Detecta ítems de cambio de aceite de motor por categoría y descripción.
///
/// Excluye aceites de transmisión o diferencial aunque mencionen "aceite".
bool esItemAceite(ItemRealizado item) =>
    item.categoria == CategoriaMantenimiento.motor &&
    item.descripcion.trim().toLowerCase().contains('aceite');

/// Detecta el ítem de cambio de aceite de motor dentro del plan vigente.
bool esItemPlanAceite(ItemMantenimiento item) =>
    item.categoria == CategoriaMantenimiento.motor &&
    item.descripcion.trim().toLowerCase().contains('aceite');

/// Estima los km/día usando el intervalo entre cambios de aceite consecutivos.
///
/// Devuelve `null` si hay menos de 2 cambios válidos (1 segmento) en los
/// últimos 365 días.
double? ritmoPorCambiosDeAceite(
  List<RegistroMantenimiento> registros, {
  DateTime? ahora,
}) =>
    calcularRitmoPorCambiosDeAceite(registros, ahora: ahora)?.kmPorDia;

/// Calcula la tasa ponderada por días (`ΣΔkm / ΣΔdías`) y la cantidad de
/// segmentos válidos entre cambios de aceite de motor consecutivos.
ResultadoRitmoAceite? calcularRitmoPorCambiosDeAceite(
  List<RegistroMantenimiento> registros, {
  DateTime? ahora,
}) {
  final conAceite = registros
      .where((r) => r.itemsRealizados.any(esItemAceite))
      .toList()
    ..sort((a, b) {
      final c = a.fecha.compareTo(b.fecha);
      return c != 0 ? c : a.kilometraje.compareTo(b.kilometraje);
    });

  if (conAceite.length < 2) return null;

  final hoy = ahora ?? DateTime.now();
  final limiteVentana = hoy.subtract(const Duration(days: ventanaDiasAceite));

  var sumaKm = 0.0;
  var sumaDias = 0.0;
  var segmentosValidos = 0;

  for (var i = 0; i < conAceite.length - 1; i++) {
    final actual = conAceite[i];
    final siguiente = conAceite[i + 1];

    // Registros cargados sin kilometraje (km = 0 por error) invalidan todo
    // segmento que los toque.
    if (actual.kilometraje <= 0 || siguiente.kilometraje <= 0) continue;

    // Solo segmentos que terminan dentro de la ventana de 365 días.
    if (siguiente.fecha.isBefore(limiteVentana)) continue;

    final deltaKm = siguiente.kilometraje - actual.kilometraje;
    if (deltaKm <= 0) continue;

    final deltaDias = siguiente.fecha.difference(actual.fecha).inSeconds / 86400.0;
    if (deltaDias < 1.0) continue;

    final tasaSegmento = deltaKm / deltaDias;
    if (tasaSegmento > maxKmPorDiaSanidad) continue;

    sumaKm += deltaKm;
    sumaDias += deltaDias;
    segmentosValidos++;
  }

  if (segmentosValidos == 0 || sumaDias <= 0 || sumaKm <= 0) return null;

  final tasaGlobal = sumaKm / sumaDias;
  if (tasaGlobal <= 0 || tasaGlobal > maxKmPorDiaSanidad) return null;

  return ResultadoRitmoAceite(
    kmPorDia: double.parse(tasaGlobal.toStringAsFixed(1)),
    segmentos: segmentosValidos,
  );
}

/// Selecciona el mejor ritmo disponible priorizando odómetro fresco (≤90 días);
/// cuando el odómetro está estancado o ausente, usa el ritmo calibrado por
/// cambios de aceite.
RitmoUso? mejorRitmo({
  double? ritmoOdometro,
  bool odometroFresco = true,
  ResultadoRitmoAceite? ritmoAceite,
}) {
  if (ritmoOdometro != null && ritmoOdometro > 0 && odometroFresco) {
    return RitmoUso(kmPorDia: ritmoOdometro, fuente: 'odometro');
  }
  if (ritmoAceite != null && ritmoAceite.kmPorDia > 0) {
    return RitmoUso(
      kmPorDia: ritmoAceite.kmPorDia,
      fuente: 'aceite',
      segmentos: ritmoAceite.segmentos,
    );
  }
  if (ritmoOdometro != null && ritmoOdometro > 0) {
    return RitmoUso(kmPorDia: ritmoOdometro, fuente: 'odometro');
  }
  return null;
}

/// Calcula las fechas proyectadas del próximo cambio de aceite y del próximo
/// mantenimiento general del plan usando `intervaloEfectivoKm` + `kmPorDia`.
ProyeccionServicios? calcularProyeccionServicios({
  required PlanMantenimiento? plan,
  required int kmActual,
  required TipoUso tipoUso,
  required double? kmPorDia,
  DateTime? ahora,
}) {
  if (plan == null || plan.items.isEmpty || kmPorDia == null || kmPorDia <= 0) {
    return null;
  }

  final hoy = ahora ?? DateTime.now();
  ProyeccionItem? aceite;
  ProyeccionItem? general;
  ProyeccionItem? cualquiera;

  for (final item in plan.items) {
    if (kmActual > 0 &&
        item.ultimaVezKm == null &&
        item.ultimaVezFecha == null) {
      continue;
    }

    final dias = item.diasRestantesEfectivos(
      kmActual,
      tipoUso,
      kmPorDia: kmPorDia,
      ahora: hoy,
    );
    if (dias == null) continue;

    final fechaEstimada = hoy.add(Duration(days: dias > 0 ? dias : 0));
    final proximoKm = item.ultimaVezKm != null
        ? item.ultimaVezKm! + item.intervaloEfectivoKm(tipoUso)
        : (kmActual == 0 ? item.intervaloEfectivoKm(tipoUso) : null);
    final candidato = ProyeccionItem(
      item: item,
      diasRestantes: dias,
      fechaEstimada: fechaEstimada,
      proximoKm: proximoKm,
    );

    if (esItemPlanAceite(item)) {
      if (aceite == null || dias < aceite.diasRestantes) {
        aceite = candidato;
      }
    } else if (dias >= 0 &&
        (general == null || dias < general.diasRestantes)) {
      general = candidato;
    }

    if (dias >= 0 &&
        (cualquiera == null || dias < cualquiera.diasRestantes)) {
      cualquiera = candidato;
    }
  }

  if (aceite == null && general == null && cualquiera == null) return null;
  return ProyeccionServicios(
    aceite: aceite,
    siguienteGeneral: general,
    proximoCualquiera: cualquiera,
  );
}
