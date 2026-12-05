import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../data/vehiculo_repository.dart';
import '../database/database.dart';
import '../models/enums.dart';
import '../models/motorizacion.dart';
import '../models/plan_mantenimiento.dart';
import '../models/plan_suscripcion.dart';
import '../models/registro_mantenimiento.dart';
import '../models/vehiculo.dart';
import '../services/api_client.dart';
import '../services/api_config.dart';
import '../services/backup_service.dart';
import '../services/pasaporte_pdf_service.dart';
import '../utils/analitica_vehiculo.dart';
import '../utils/proyeccion_uso.dart';
import '../widgets/estado_plan.dart';
import 'suscripcion_providers.dart';

// ─────────────────────────── Infraestructura ───────────────────────────

/// SharedPreferences, inicializados en `main()` antes de `runApp` y
/// sobre-escritos en el ProviderScope. Es **nullable**: si el plugin falla
/// en el dispositivo, la app arranca sin persistencia (ajustes solo en
/// memoria). En tests, sobre-escribir con
/// `SharedPreferences.setMockInitialValues`.
final sharedPreferencesProvider = Provider<SharedPreferences?>((ref) {
  return null;
});

/// URL del backend Go, persistida en el dispositivo.
///
/// Por defecto apunta al servidor del PC vía Tailscale Funnel — la app
/// funciona sin configurar nada en una instalación limpia. El campo de
/// Ajustes es override de desarrollo:
/// - Emulador Android: `http://10.0.2.2:8080` (10.0.2.2 es el host desde el emulador)
/// - Servidor local en la LAN: la IP LAN del PC (ej. `http://192.168.1.50:8080`)
final servidorUrlProvider =
    NotifierProvider<ServidorUrlNotifier, String>(ServidorUrlNotifier.new);

class ServidorUrlNotifier extends Notifier<String> {
  static const _prefKey = 'servidor_url';

  /// El backend público del PC (Funnel de Tailscale, HTTPS con certificado
  /// propio). Cambia solo si el nodo/tailnet cambia.
  static const urlPorDefecto = 'https://desktop-n1r4t4j.tail93c510.ts.net';

  @override
  String build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    final porDefecto = kIsWeb &&
            (Uri.base.scheme == 'http' || Uri.base.scheme == 'https')
        ? Uri.base.origin
        : urlPorDefecto;
    return normalizar(prefs?.getString(_prefKey) ?? porDefecto);
  }

  /// Guarda la URL del backend y la persiste (si hay persistencia).
  Future<void> setUrl(String url) async {
    final prefs = ref.read(sharedPreferencesProvider);
    final normalizada = normalizar(url);
    state = normalizada;
    if (prefs == null) return; // sin persistencia — queda solo en memoria
    await prefs.setString(_prefKey, normalizada);
  }

  /// Normaliza la URL a `scheme://host:puerto`:
  /// - esquema en minúsculas (el relay construye la URL del WebSocket con
  ///   `replaceFirst('http', 'ws')`, que es case-sensitive — 'HTTP://'
  ///   rompería el compartido con el mecánico),
  /// - sin path ('http://host:8080/api' produciría `/api/api/plan`),
  /// - puerto explícito: sin puerto se asume el default del sistema (8080
  ///   en http, 443 en https) — sin esto, 'http://host' moriría contra el
  ///   puerto 80.
  ///
  /// Si no parsea como URL http(s) se devuelve tal cual (sin slashes
  /// finales) — el diálogo de ajustes valida el esquema antes de llamar
  /// a setUrl. Es pública: el botón "Probar conexión" normaliza lo
  /// escrito antes de probarlo, sin esperar a Guardar.
  static String normalizar(String url) {
    final cruda = url.trim();
    final uri = Uri.tryParse(cruda);
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
      final puerto =
          uri.hasPort ? uri.authority : '${uri.authority}:${uri.scheme == 'https' ? 443 : 8080}';
      return '${uri.scheme}://$puerto';
    }
    return cruda.replaceAll(RegExp(r'/+$'), '');
  }
}

/// API key del backend (header X-Api-Key), persistida en el dispositivo.
///
/// Vacía = el servidor no exige auth (modo LAN de desarrollo). En
/// producción (VPS) el servidor se levanta con API_KEY configurada y
/// solo acepta peticiones que la presenten.
final servidorApiKeyProvider =
    NotifierProvider<ServidorApiKeyNotifier, String>(ServidorApiKeyNotifier.new);

class ServidorApiKeyNotifier extends Notifier<String> {
  static const _prefKey = 'servidor_api_key';

  @override
  String build() =>
      ref.watch(sharedPreferencesProvider)?.getString(_prefKey) ?? '';

  /// Guarda la API key y la persiste. Vaciarla limpia la preferencia:
  /// sin key no se persiste nada (modo LAN).
  Future<void> setApiKey(String key) async {
    final prefs = ref.read(sharedPreferencesProvider);
    final limpia = key.trim();
    state = limpia;
    if (prefs == null) return; // sin persistencia — queda solo en memoria
    if (limpia.isEmpty) {
      await prefs.remove(_prefKey);
    } else {
      await prefs.setString(_prefKey, limpia);
    }
  }
}

/// API key efectiva para hablar con el servidor: la manual de Ajustes
/// (override de desarrollo) manda si existe; si no, la horneada en el
/// build. Los usuarios finales jamás configuran nada.
final apiKeyEfectivaProvider = Provider<String>((ref) {
  final manual = ref.watch(servidorApiKeyProvider);
  return manual.isNotEmpty ? manual : kApiKeyDelBuild;
});

/// Base de datos local (singleton). Vive en el dispositivo del dueño.
final databaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
});

/// Repositorio de vehículos (capa de acceso a datos).
final repositoryProvider = Provider<VehiculoRepository>((ref) {
  return VehiculoRepository(ref.watch(databaseProvider));
});

/// Servicio de exportación/importación de datos locales (M-2).
final backupServiceProvider = Provider<BackupService>((ref) {
  return BackupService(
    ref.watch(repositoryProvider),
    ref.watch(databaseProvider),
  );
});

/// Servicio del Pasaporte Digital en PDF (M-9) — beneficio Plus.
final pasaportePdfServiceProvider =
    Provider<PasaportePdfService>((ref) => PasaportePdfService());

/// Cliente HTTP del backend Go — se recrea cuando cambia la URL, la
/// API key efectiva o el token de cuenta autenticada.
final apiClientProvider = Provider<ApiClient>((ref) {
  return ApiClient(
    baseUrl: ref.watch(servidorUrlProvider),
    apiKey: ref.watch(apiKeyEfectivaProvider),
    authToken: ref.watch(authTokenProvider),
    onSesionExpirada: () {
      if (ref.read(authTokenProvider) != null) {
        ref.read(cuentaActualProvider.notifier).forzarExpiracionSesion(
              'Tu sesión expiró o se cerró desde otro dispositivo. Inicia sesión nuevamente.',
            );
      }
    },
  );
});

/// Estado de conexión con el backend — el dashboard lo muestra al abrir
/// la app (probe contra /api/health). true = conectado; false = sin
/// conexión, que NO es un error: la app es local-first y sigue 100%
/// funcional, esto es solo una señal para el usuario.
///
/// `retry: null` — un probe de estado no debe reintentar con backoff.
final conexionServidorProvider =
    FutureProvider.autoDispose<bool>((ref) async {
  try {
    await ApiClient.probarConexion(
      baseUrl: ref.watch(servidorUrlProvider),
      apiKey: ref.watch(apiKeyEfectivaProvider),
      timeout: const Duration(seconds: 4),
    );
    return true;
  } catch (_) {
    return false;
  }
}, retry: (_, _) => null);

bool _watchPuedeConsultarIa(Ref ref) {
  if (ref.watch(sharedPreferencesProvider) == null) return true;
  if (ref.watch(authTokenProvider) == null) return false;
  return ref.watch(entitlementsActualesProvider).iaHabilitada;
}

bool _readPuedeConsultarIa(Ref ref) {
  if (ref.read(sharedPreferencesProvider) == null) return true;
  if (ref.read(authTokenProvider) == null) return false;
  return ref.read(entitlementsActualesProvider).iaHabilitada;
}

/// Busca las motorizaciones de fábrica de una configuración de vehículo.
///
/// La clave es "marca|modelo|anio|trim" — la pantalla de crear vehículo la
/// arma con debounce mientras el usuario escribe. Clave inválida o sin
/// resultados → null (campos manuales). Los errores de red se RELANZAN:
/// la pantalla distingue "sin conexión" de "sin resultados" y muestra el
/// estado en vez de fallar en silencio.
///
/// `retry: null` — Riverpod 3 reintenta por defecto hasta 10 veces con
/// backoff (~34s); para el autollenado de un formulario preferimos que el
/// fallo sea visible al instante.
final motorizacionBusquedaProvider = FutureProvider.autoDispose
    .family<SugerenciasMotorizacion?, String>((ref, clave) async {
  final partes = clave.split('|');
  late final TipoVehiculo tipoVehiculo;
  late final String marca;
  late final String modelo;
  late final int? anio;
  late final String trim;

  if (partes.length == 5) {
    tipoVehiculo = partes[0] == TipoVehiculo.motocicleta.name
        ? TipoVehiculo.motocicleta
        : TipoVehiculo.automovil;
    marca = partes[1];
    modelo = partes[2];
    anio = int.tryParse(partes[3]);
    trim = partes[4];
  } else if (partes.length == 4) {
    tipoVehiculo = TipoVehiculo.automovil;
    marca = partes[0];
    modelo = partes[1];
    anio = int.tryParse(partes[2]);
    trim = partes[3];
  } else {
    return null;
  }
  if (marca.isEmpty || modelo.isEmpty || anio == null) return null;

  // En runtime requiere sesión y plan con IA (Básico o superior); evita llamadas
  // a Gemini desde el plan Gratis o sin cuenta.
  if (!_watchPuedeConsultarIa(ref)) {
    return null;
  }

  final api = ref.watch(apiClientProvider);
  try {
    return await api.buscarMotorizacion(
      tipoVehiculo: tipoVehiculo,
      marca: marca,
      modelo: modelo,
      anio: anio,
      trim: trim.isEmpty ? null : trim,
    );
  } catch (e) {
    debugPrint('[motorizacion] busqueda "$clave" fallo contra ${api.baseUrl}: $e');
    rethrow;
  }
}, retry: (_, _) => null);

// ─────────────────────────── Vehículos ───────────────────────────

/// Lista de todos los vehículos del dueño.
final vehiculosProvider =
    FutureProvider<List<Vehiculo>>((ref) async {
  return ref.watch(repositoryProvider).getAllVehiculos();
});

/// Mapa batch de todos los planes indexados por `vehiculoId` (1 sola consulta SQLite).
final allPlanesMapProvider =
    FutureProvider<Map<String, PlanMantenimiento>>((ref) async {
  return ref.watch(repositoryProvider).getAllPlanesPorVehiculo();
});

/// ID del vehículo activo seleccionado por el usuario (persistido en SharedPreferences).
/// Al abrir la app con vehículos existentes, entra directo a este vehículo.
final vehiculoActivoIdProvider =
    NotifierProvider<VehiculoActivoIdNotifier, String?>(
        VehiculoActivoIdNotifier.new);

class VehiculoActivoIdNotifier extends Notifier<String?> {
  static const _prefKey = 'vehiculo_activo_id';

  @override
  String? build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    final guardado = prefs?.getString(_prefKey);
    return (guardado == null || guardado.isEmpty) ? null : guardado;
  }

  Future<void> setVehiculoActivo(String? id) async {
    state = id;
    final prefs = ref.read(sharedPreferencesProvider);
    if (prefs == null) return;
    if (id == null || id.isEmpty) {
      await prefs.remove(_prefKey);
    } else {
      await prefs.setString(_prefKey, id);
    }
  }
}

/// Par precalculado de vehículo + resumen de plan para el garaje y menú lateral.
class VehiculoResumen {
  const VehiculoResumen({
    required this.vehiculo,
    required this.resumen,
    this.fechaProximoServicio,
  });

  final Vehiculo vehiculo;
  final ResumenPlan resumen;
  final DateTime? fechaProximoServicio;

  bool get tienePendientes => resumen.vencidos > 0 || resumen.proximos > 0;
}

/// Lista de vehículos ya ordenada por urgencia y con sus resúmenes precalculados
/// fuera de `build()`. Usa `planProvider(v.id)` para respetar overrides en tests
/// mientras en producción comparte una sola consulta batch vía `allPlanesMapProvider`.
final vehiculosGarajeProvider =
    Provider<AsyncValue<List<VehiculoResumen>>>((ref) {
  final vehiculosAsync = ref.watch(vehiculosProvider);
  return vehiculosAsync.whenData((vehiculos) {
    final ahora = DateTime.now();
    final items = <VehiculoResumen>[];
    for (final v in vehiculos) {
      final plan = ref.watch(planProvider(v.id)).value;
      final ritmo = ref.watch(ritmoUsoProvider(v.id)).value;
      final kmPorDia = ritmo?.kmPorDia;
      final proyeccion = calcularProyeccionServicios(
        plan: plan,
        kmActual: v.kilometrajeActual,
        tipoUso: v.tipoUso,
        kmPorDia: kmPorDia,
        ahora: ahora,
      );
      items.add(VehiculoResumen(
        vehiculo: v,
        resumen: ResumenPlan.de(
          plan,
          v.kilometrajeActual,
          v.tipoUso,
          kmPorDia: kmPorDia,
          ahora: ahora,
        ),
        fechaProximoServicio: proyeccion?.proximoCualquiera?.fechaEstimada,
      ));
    }
    final ordenOriginal = {
      for (var i = 0; i < items.length; i++) items[i].vehiculo.id: i,
    };
    items.sort((a, b) {
      // M-13: los archivados siempre al fondo — fuera del flujo activo
      // pero visibles (su historial es valor de reventa).
      final arch = (a.vehiculo.archivado ? 1 : 0)
          .compareTo(b.vehiculo.archivado ? 1 : 0);
      if (arch != 0) return arch;
      final c = a.resumen.peor.index.compareTo(b.resumen.peor.index);
      return c != 0
          ? c
          : ordenOriginal[a.vehiculo.id]!.compareTo(ordenOriginal[b.vehiculo.id]!);
    });
    return items;
  });
});

/// Resuelve el vehículo activo actual: si el ID guardado existe en la lista se
/// usa ese; de lo contrario, el primero de la lista ordenada por urgencia.
final vehiculoActivoProvider = Provider<AsyncValue<Vehiculo?>>((ref) {
  final garajeAsync = ref.watch(vehiculosGarajeProvider);
  final activoId = ref.watch(vehiculoActivoIdProvider);
  return garajeAsync.whenData((items) {
    if (items.isEmpty) return null;
    if (activoId != null) {
      for (final item in items) {
        if (item.vehiculo.id == activoId) return item.vehiculo;
      }
    }
    return items.first.vehiculo;
  });
});

/// Un vehículo por ID. Si [vehiculosProvider] ya está cargado/sobrescrito,
/// reutiliza la instancia en memoria antes de ir a SQLite.
final vehiculoProvider =
    FutureProvider.family<Vehiculo?, String>((ref, id) async {
  final lista = await ref.watch(vehiculosProvider.future);
  for (final v in lista) {
    if (v.id == id) return v;
  }
  return ref.watch(repositoryProvider).getVehiculo(id);
});

// ─────────────────────────── Mantenimiento ───────────────────────────

/// Plan de mantenimiento de un vehículo.
/// En producción obtiene el plan desde la carga batch [allPlanesMapProvider].
final planProvider =
    FutureProvider.family<PlanMantenimiento?, String>((ref, vehiculoId) async {
  final planes = await ref.watch(allPlanesMapProvider.future);
  return planes[vehiculoId];
});

/// Ítem del plan con estado y progreso precalculados para evitar repetir
/// evaluaciones y llamadas a `DateTime.now()` dentro de `build()`.
class ItemPlanEvaluado {
  const ItemPlanEvaluado({
    required this.item,
    required this.estado,
    required this.progreso,
    required this.urgente,
    required this.textoDetalle,
  });

  final ItemMantenimiento item;
  final EstadoItem estado;
  final double progreso;
  final bool urgente;
  final String textoDetalle;
}

/// Plan evaluado y ordenado por urgencia para un vehículo específico.
class PlanEvaluado {
  const PlanEvaluado({
    required this.plan,
    required this.resumen,
    required this.itemsOrdenados,
  });

  final PlanMantenimiento? plan;
  final ResumenPlan resumen;
  final List<ItemPlanEvaluado> itemsOrdenados;
}

final planEvaluadoProvider =
    Provider.family<AsyncValue<PlanEvaluado>, String>((ref, vehiculoId) {
  final vehiculoAsync = ref.watch(vehiculoProvider(vehiculoId));
  final planAsync = ref.watch(planProvider(vehiculoId));
  final kmPorDia = ref.watch(ritmoUsoProvider(vehiculoId)).value?.kmPorDia;

  if (vehiculoAsync.isLoading || planAsync.isLoading) {
    return const AsyncValue.loading();
  }
  if (planAsync.hasError) {
    return AsyncValue.error(planAsync.error!, planAsync.stackTrace!);
  }
  if (vehiculoAsync.hasError) {
    return AsyncValue.error(vehiculoAsync.error!, vehiculoAsync.stackTrace!);
  }

  final vehiculo = vehiculoAsync.value;
  final plan = planAsync.value;
  final kmActual = vehiculo?.kilometrajeActual ?? 0;
  final tipoUso = vehiculo?.tipoUso ?? TipoUso.normal;
  final ahora = DateTime.now();

  final resumen = ResumenPlan.de(
    plan,
    kmActual,
    tipoUso,
    kmPorDia: kmPorDia,
    ahora: ahora,
  );

  int prioridad(EstadoItem e) => switch (e) {
        EstadoItem.vencido => 0,
        EstadoItem.proximo => 1,
        EstadoItem.desconocido => 2,
        EstadoItem.ok => 3,
      };

  final evaluados = <ItemPlanEvaluado>[
    for (final item in plan?.items ?? const <ItemMantenimiento>[])
      ItemPlanEvaluado(
        item: item,
        estado: item.estado(kmActual, tipoUso, kmPorDia: kmPorDia, ahora: ahora),
        progreso: item.progresoIntervalo(kmActual, tipoUso, ahora: ahora),
        urgente: item.esRecordatorioUrgente(
          kmActual,
          tipoUso,
          kmPorDia: kmPorDia,
          ahora: ahora,
        ),
        textoDetalle: textoEstadoDetalle(
          item,
          kmActual,
          tipoUso,
          kmPorDia: kmPorDia,
          ahora: ahora,
        ),
      ),
  ]..sort((a, b) => prioridad(a.estado).compareTo(prioridad(b.estado)));

  return AsyncValue.data(
    PlanEvaluado(
      plan: plan,
      resumen: resumen,
      itemsOrdenados: evaluados,
    ),
  );
});

/// Registros de mantenimiento realizados de un vehículo.
final registrosProvider =
    FutureProvider.family<List<RegistroMantenimiento>, String>(
        (ref, vehiculoId) async {
  return ref.watch(repositoryProvider).getRegistros(vehiculoId);
});

/// Ritmo diario de kilometraje (km/día) calculado para un vehículo.
final kmPorDiaProvider =
    FutureProvider.family<double?, String>((ref, vehiculoId) async {
  return ref.watch(repositoryProvider).calcularKmPorDia(vehiculoId);
});

/// Ritmo de uso fusionado: prioriza odómetro fresco (≤90 días) y, si está
/// estancado o sin lecturas, calibra con cambios de aceite consecutivos.
final ritmoUsoProvider =
    Provider.family<AsyncValue<RitmoUso?>, String>((ref, vehiculoId) {
  final kmAsync = ref.watch(kmPorDiaProvider(vehiculoId));
  final regAsync = ref.watch(registrosProvider(vehiculoId));
  final lecturasAsync = ref.watch(lecturasProvider(vehiculoId));

  if (kmAsync.isLoading || regAsync.isLoading) {
    return const AsyncValue.loading();
  }

  final ahora = DateTime.now();
  final kmOdometro = kmAsync.value;
  final registros = regAsync.value ?? const <RegistroMantenimiento>[];

  var odometroFresco = true;
  if (!lecturasAsync.isLoading && !lecturasAsync.hasError) {
    final lecturas = lecturasAsync.value ?? const <LecturaKilometrajeRow>[];
    if (lecturas.isNotEmpty) {
      final limite90d = ahora.subtract(const Duration(days: 90));
      odometroFresco =
          lecturas.where((l) => !l.fecha.isBefore(limite90d)).length >= 2;
    }
  }

  final ritmoAceite = calcularRitmoPorCambiosDeAceite(registros, ahora: ahora);
  return AsyncValue.data(
    mejorRitmo(
      ritmoOdometro: kmOdometro,
      odometroFresco: odometroFresco,
      ritmoAceite: ritmoAceite,
    ),
  );
});

/// Lecturas de odómetro de un vehículo (para analítica de span — M-10).
final lecturasProvider =
    FutureProvider.family<List<LecturaKilometrajeRow>, String>(
        (ref, vehiculoId) async {
  return ref.watch(repositoryProvider).getLecturasKilometraje(vehiculoId);
});

/// Obligaciones legales de un vehículo (SOAT/RTM/rodamiento — M-5).
final obligacionesProvider =
    FutureProvider.family<List<ObligacionRow>, String>((ref, vehiculoId) async {
  return ref.watch(repositoryProvider).getObligaciones(vehiculoId);
});

/// Resumen analítico financiero y de verificación del vehículo.
final analiticaVehiculoProvider =
    FutureProvider.family<ResumenAnaliticaVehiculo, String>(
        (ref, vehiculoId) async {
  final vehiculo = await ref.watch(vehiculoProvider(vehiculoId).future);
  if (vehiculo == null) {
    return const ResumenAnaliticaVehiculo(
      costoTotal: 0.0,
      costoPorKm: null,
      presupuestoProximoServicio: null,
      itemsVencidosOProximos: 0,
      porcentajeHistorialVerificado: 0.0,
      totalRegistros: 0,
      registrosSelladosTaller: 0,
      registrosConEvidencia: 0,
    );
  }
  final plan = await ref.watch(planProvider(vehiculoId).future);
  final registros = await ref.watch(registrosProvider(vehiculoId).future);
  final kmOdometro = await ref.watch(kmPorDiaProvider(vehiculoId).future);
  final kmPorDia = ref.watch(ritmoUsoProvider(vehiculoId)).value?.kmPorDia ?? kmOdometro;

  // M-10: el span de odómetro da un costo/km más fiel que el span de
  // registros. No fatal: sin lecturas (o con error de DB) el cálculo
  // degrada al span de registros — el comportamiento anterior.
  List<({DateTime fecha, int kilometraje})>? lecturas;
  try {
    final lecturasRaw = await ref.watch(lecturasProvider(vehiculoId).future);
    lecturas = [
      for (final l in lecturasRaw)
        (fecha: l.fecha, kilometraje: l.kilometraje),
    ];
  } catch (_) {
    lecturas = null;
  }

  return AnaliticaVehiculo.calcular(
    vehiculo: vehiculo,
    plan: plan,
    registros: registros,
    kmPorDia: kmPorDia,
    lecturas: lecturas,
  );
});

// ─────────────────────────── Acciones ───────────────────────────

/// Crea un vehículo nuevo y solicita su plan al backend.
///
/// `retry: null` — como en motorizacionBusquedaProvider: un fallo de
/// escritura en SQLite debe ser visible al instante (snackbar de error),
/// no congelar el botón "Guardando…" ~38s mientras Riverpod reintenta la
/// escritura completa hasta 10 veces (cada reintento genera además un
/// plan con UUID nuevo — filas huérfanas si falla a mitad).
final crearVehiculoProvider =
    FutureProvider.family<Vehiculo, (Vehiculo, bool)>((ref, args) async {
  final (vehiculo, inicializarAlDia) = args;
  final repo = ref.watch(repositoryProvider);
  final api = ref.watch(apiClientProvider);

  // 0. Validar tope de vehículos del plan actual (local y servidor si hay sesión).
  final ent = ref.read(entitlementsActualesProvider);
  final planActual = ref.read(planEfectivoProvider);
  if (ent.maxVehiculos != null) {
    final existentes = await repo.getAllVehiculos();
    final yaExiste = existentes.any((v) => v.id == vehiculo.id);
    if (!yaExiste && existentes.length >= ent.maxVehiculos!) {
      throw QuotaExceededException(
        mensaje:
            'Alcanzaste el límite de ${ent.maxVehiculos} vehículo(s) del plan ${planActual.label}. Mejora tu plan para ampliar el cupo.',
        recurso: 'vehiculos',
        planActual: planActual,
        maxPermitido: ent.maxVehiculos,
      );
    }
  }

  final conexion = ref.read(conexionServidorProvider);
  final servidorDesconectado = conexion.asData?.value == false;
  if (!servidorDesconectado && ref.read(authTokenProvider) != null) {
    try {
      final cuentaActualizada =
          await api.registrarVehiculoEnCuenta(vehiculo.id);
      await ref
          .read(cuentaActualProvider.notifier)
          .actualizarLocal(cuentaActualizada);
    } on QuotaExceededException {
      rethrow;
    } catch (e) {
      debugPrint(
          '[crearVehiculoProvider] No se pudo sincronizar cupo en servidor ($e). Continuando en modo local.');
    }
  }

  // 1. Guardar el vehículo localmente.
  await repo.saveVehiculo(vehiculo);

  // 2. Solicitar el plan al backend (biblioteca central + IA).
  // Si el probe ya determinó que no hay conexión, no hay cuenta o el plan
  // actual es Gratis (sin IA), saltamos directo al plan base local.
  PlanMantenimiento? plan;
  if (!servidorDesconectado && _readPuedeConsultarIa(ref)) {
    try {
      plan = await api.solicitarPlan(vehiculo);
    } catch (e) {
      debugPrint('[crearVehiculoProvider] Backend no disponible ($e). Generando plan base local.');
    }
  } else {
    debugPrint('[crearVehiculoProvider] Modo offline/Gratis. Usando plan base local directamente.');
  }

  // 3. Fallback: Si el backend no está disponible o no respondió, usar plan base local.
  plan ??= _generarPlanBaseLocal(vehiculo);

  // Si el vehículo es 0 km nuevo, todos los ítems arrancan desde 0 km
  if (vehiculo.kilometrajeActual == 0) {
    final ahora = DateTime.now();
    final itemsCeroKm = plan.items.map((item) {
      return item.copyWith(
        ultimaVezKm: 0,
        ultimaVezFecha: ahora,
      );
    }).toList();
    plan = plan.copyWith(items: itemsCeroKm);
  } else if (inicializarAlDia && vehiculo.kilometrajeActual > 0) {
    // Si el usuario explícitamente marcó todo al día:
    final ahora = DateTime.now();
    final itemsInicializados = plan.items.map((item) {
      if (item.ultimaVezKm == null) {
        return item.copyWith(
          ultimaVezKm: vehiculo.kilometrajeActual,
          ultimaVezFecha: ahora,
        );
      }
      return item;
    }).toList();
    plan = plan.copyWith(items: itemsInicializados);
  }

  // replacePlan (no savePlan): un reintento tras error generaría otro plan
  // con UUID nuevo y dejaría dos filas para el mismo vehiculoId.
  await repo.replacePlan(plan);
  await repo.saveVehiculo(vehiculo.copyWith(
    planMantenimientoId: plan.id,
  ));

  // Invalidar la lista de vehículos y el cache batch de planes, y seleccionar el nuevo vehículo.
  ref.invalidate(allPlanesMapProvider);
  ref.invalidate(vehiculosProvider);
  await ref
      .read(vehiculoActivoIdProvider.notifier)
      .setVehiculoActivo(vehiculo.id);
  return vehiculo;
}, retry: (_, _) => null);

// ─────────────────────────── Actualizar / Eliminar ───────────────────────────

/// Actualiza un vehículo existente (upsert por id).
///
/// El parámetro es el registro `(vehiculo, configCambio)`: la pantalla
/// compara contra el vehículo original y decide si la configuración
/// técnica cambió (chasis/motor/caja). Solo entonces se re-solicita el
/// plan al backend — actualizar kilometraje o uso no debe pisar el
/// progreso (ultimaVezKm/ultimaVezFecha) que los registros van marcando
/// en los ítems del plan vigente.
final actualizarVehiculoProvider =
    FutureProvider.family<Vehiculo, (Vehiculo, bool)>((ref, args) async {
  final (vehiculo, configCambio) = args;
  final repo = ref.watch(repositoryProvider);
  final api = ref.watch(apiClientProvider);

  // Si cambia la config técnica, obtener el plan y vehículo anteriores antes de sobrescribir
  final vehiculoAnterior = await repo.getVehiculo(vehiculo.id);
  final planAnterior =
      vehiculoAnterior != null ? await repo.getPlan(vehiculo.id) : null;

  // 1. Persistir el vehículo (upsert por id).
  await repo.saveVehiculo(vehiculo);

  // 2. Re-solicitar el plan solo si la configuración técnica cambió.
  if (configCambio) {
    PlanMantenimiento? plan;
    final conexion = ref.read(conexionServidorProvider);
    final servidorDesconectado = conexion.asData?.value == false;
    if (!servidorDesconectado && _readPuedeConsultarIa(ref)) {
      try {
        plan = await api.solicitarPlan(vehiculo);
      } catch (e) {
        debugPrint(
            '[actualizarVehiculoProvider] Backend no disponible ($e). Generando plan base local.');
      }
    } else {
      debugPrint(
          '[actualizarVehiculoProvider] Modo offline/Gratis. Usando plan base local directamente.');
    }
    plan ??= _generarPlanBaseLocal(vehiculo);

    // Migrar progreso del plan anterior para componentes que no cambiaron
    if (planAnterior != null && vehiculoAnterior != null) {
      plan = repo.migrarProgresoPlan(
        planAnterior,
        plan,
        vehiculoAnterior: vehiculoAnterior,
        vehiculoNuevo: vehiculo,
      );
    }

    // replacePlan (no savePlan): el plan regenerado trae id nuevo — sin el
    // reemplazo quedarían dos planes para el vehiculoId y getPlan lanzaría
    // StateError (ver VehiculoRepository.replacePlan).
    await repo.replacePlan(plan);
    await repo.saveVehiculo(vehiculo.copyWith(planMantenimientoId: plan.id));
  }

  ref.invalidate(vehiculosProvider);
  ref.invalidate(vehiculoProvider(vehiculo.id));
  if (configCambio) {
    ref.invalidate(allPlanesMapProvider);
    ref.invalidate(planProvider(vehiculo.id));
  }
  return vehiculo;
}, retry: (_, _) => null);

/// Elimina un vehículo con todo lo asociado (plan, registros, sesiones —
/// el cascade vive en el repositorio).
final eliminarVehiculoProvider =
    FutureProvider.family<void, String>((ref, id) async {
  await ref.watch(repositoryProvider).deleteVehiculo(id);
  if (ref.read(authTokenProvider) != null) {
    try {
      final actualizada =
          await ref.read(apiClientProvider).liberarVehiculoEnCuenta(id);
      await ref.read(cuentaActualProvider.notifier).actualizarLocal(actualizada);
    } catch (e) {
      debugPrint('[eliminarVehiculoProvider] Error liberando cupo en servidor: $e');
    }
  }
  if (ref.read(vehiculoActivoIdProvider) == id) {
    await ref.read(vehiculoActivoIdProvider.notifier).setVehiculoActivo(null);
  }
  ref.invalidate(allPlanesMapProvider);
  ref.invalidate(vehiculosProvider);
  ref.invalidate(vehiculoProvider(id));
  ref.invalidate(planProvider(id));
  ref.invalidate(registrosProvider(id));
  ref.invalidate(kmPorDiaProvider(id));
  ref.invalidate(analiticaVehiculoProvider(id));
}, retry: (_, _) => null);

/// Elimina un registro de mantenimiento y recalcula el progreso del plan.
final eliminarRegistroProvider = FutureProvider.family<void,
    ({String registroId, String vehiculoId})>((ref, args) async {
  await ref.watch(repositoryProvider).deleteRegistro(args.registroId);
  ref.invalidate(allPlanesMapProvider);
  ref.invalidate(planProvider(args.vehiculoId));
  ref.invalidate(registrosProvider(args.vehiculoId));
  ref.invalidate(kmPorDiaProvider(args.vehiculoId));
  ref.invalidate(analiticaVehiculoProvider(args.vehiculoId));
  ref.invalidate(vehiculosProvider);
}, retry: (_, _) => null);

// ─────────────────────────── Búsqueda por código ───────────────────────────

/// Información de un código de motor escrito a mano en el formulario.
///
/// La clave es el código en mayúsculas (normalizado por la pantalla). Los
/// errores de red se tragan CON LOG pero sin relanzar: es un asistente
/// silencioso del campo de código — la fila de estado de la búsqueda del
/// chasis ya informa la salud del servidor, y un segundo aviso de error
/// por campo sería ruido.
final infoCodigoMotorProvider =
    FutureProvider.autoDispose.family<OpcionMotor?, String>(
        (ref, codigo) async {
  if (codigo.length < 2) return null;
  if (!_watchPuedeConsultarIa(ref)) {
    return null;
  }
  final api = ref.watch(apiClientProvider);
  try {
    return await api.buscarComponenteMotor(codigo);
  } catch (e) {
    debugPrint(
        '[motorizacion] info de motor "$codigo" fallo contra ${api.baseUrl}: $e');
    return null;
  }
}, retry: (_, _) => null);

/// Igual que [infoCodigoMotorProvider] para un código de transmisión.
final infoCodigoTransmisionProvider =
    FutureProvider.autoDispose.family<OpcionTransmision?, String>(
        (ref, codigo) async {
  if (codigo.length < 2) return null;
  if (!_watchPuedeConsultarIa(ref)) {
    return null;
  }
  final api = ref.watch(apiClientProvider);
  try {
    return await api.buscarComponenteTransmision(codigo);
  } catch (e) {
    debugPrint(
        '[motorizacion] info de transmision "$codigo" fallo contra ${api.baseUrl}: $e');
    return null;
  }
}, retry: (_, _) => null);

PlanMantenimiento _generarPlanBaseLocal(Vehiculo vehiculo) {
  if (vehiculo.tipoVehiculo == TipoVehiculo.motocicleta) {
    return _generarPlanBaseLocalMoto(vehiculo);
  }
  final planId = const Uuid().v4();
  final tieneSwap = !vehiculo.motor.esOriginal || !vehiculo.transmision.esOriginal;
  final kmTransmision = tieneSwap ? 25000 : 40000;
  final mesesTransmision = tieneSwap ? 12 : 24;

  final items = <ItemMantenimiento>[
    ItemMantenimiento(
      id: const Uuid().v4(),
      categoria: CategoriaMantenimiento.motor,
      descripcion: 'Cambio de aceite de motor y filtro',
      componenteAplica: TipoComponente.motor,
      intervaloKm: 7500,
      intervaloMeses: 6,
      intervaloSeveroKm: 5000,
      fuente: FuentePlan.iaInferida,
      confianza: NivelConfianza.baja,
    ),
    ItemMantenimiento(
      id: const Uuid().v4(),
      categoria: CategoriaMantenimiento.motor,
      descripcion: 'Cambio de filtro de aire de motor',
      componenteAplica: TipoComponente.motor,
      intervaloKm: 15000,
      intervaloMeses: 12,
      intervaloSeveroKm: 10000,
      fuente: FuentePlan.iaInferida,
      confianza: NivelConfianza.baja,
    ),
    ItemMantenimiento(
      id: const Uuid().v4(),
      categoria: CategoriaMantenimiento.frenos,
      descripcion: 'Inspección de pastillas y discos de freno',
      componenteAplica: TipoComponente.frenos,
      intervaloKm: 10000,
      intervaloMeses: 6,
      intervaloSeveroKm: 7500,
      fuente: FuentePlan.iaInferida,
      confianza: NivelConfianza.baja,
    ),
    ItemMantenimiento(
      id: const Uuid().v4(),
      categoria: CategoriaMantenimiento.frenos,
      descripcion: 'Cambio de líquido de frenos',
      componenteAplica: TipoComponente.frenos,
      intervaloKm: 30000,
      intervaloMeses: 24,
      intervaloSeveroKm: 20000,
      fuente: FuentePlan.iaInferida,
      confianza: NivelConfianza.baja,
    ),
    ItemMantenimiento(
      id: const Uuid().v4(),
      categoria: CategoriaMantenimiento.refrigeracion,
      descripcion: 'Inspección y purga de refrigerante',
      componenteAplica: TipoComponente.motor,
      intervaloKm: 40000,
      intervaloMeses: 24,
      intervaloSeveroKm: 30000,
      fuente: FuentePlan.iaInferida,
      confianza: NivelConfianza.baja,
    ),
    ItemMantenimiento(
      id: const Uuid().v4(),
      categoria: CategoriaMantenimiento.transmision,
      descripcion: tieneSwap
          ? 'Cambio de fluido de transmisión (sintético extrema presión)'
          : 'Inspección de aceite de transmisión',
      componenteAplica: TipoComponente.transmision,
      intervaloKm: kmTransmision,
      intervaloMeses: mesesTransmision,
      intervaloSeveroKm: tieneSwap ? 15000 : 25000,
      fuente: FuentePlan.iaInferida,
      confianza: NivelConfianza.baja,
    ),
    ItemMantenimiento(
      id: const Uuid().v4(),
      categoria: CategoriaMantenimiento.motor,
      descripcion: 'Cambio de bujías de encendido',
      componenteAplica: TipoComponente.motor,
      intervaloKm: 40000,
      intervaloMeses: 24,
      intervaloSeveroKm: 25000,
      fuente: FuentePlan.iaInferida,
      confianza: NivelConfianza.baja,
    ),
  ];

  if (vehiculo.drivetrain == Drivetrain.rwd ||
      vehiculo.drivetrain == Drivetrain.awd ||
      vehiculo.drivetrain == Drivetrain.fourWd ||
      tieneSwap) {
    items.add(ItemMantenimiento(
      id: const Uuid().v4(),
      categoria: CategoriaMantenimiento.diferencial,
      descripcion: 'Cambio de fluido de diferencial (LSD / extrema presión)',
      componenteAplica: TipoComponente.diferencial,
      intervaloKm: tieneSwap ? 25000 : 50000,
      intervaloMeses: tieneSwap ? 12 : 24,
      fuente: FuentePlan.iaInferida,
      confianza: NivelConfianza.baja,
    ));
  }

  final alertas = <AlertaIngenieria>[];
  if (tieneSwap) {
    items.addAll([
      ItemMantenimiento(
        id: const Uuid().v4(),
        categoria: CategoriaMantenimiento.transmision,
        descripcion:
            'Inspección de tapón magnético en transmisión y diferencial (búsqueda de virutas)',
        componenteAplica: TipoComponente.transmision,
        intervaloKm: 15000,
        intervaloMeses: 12,
        esVigilanciaSwap: true,
        fuente: FuentePlan.iaInferida,
        confianza: NivelConfianza.alta,
      ),
      ItemMantenimiento(
        id: const Uuid().v4(),
        categoria: CategoriaMantenimiento.inspeccion,
        descripcion:
            'Re-torqueo de soportes de motor, transmisión, cardán y subchasis',
        componenteAplica: TipoComponente.otro,
        intervaloKm: 10000,
        intervaloMeses: 6,
        esVigilanciaSwap: true,
        fuente: FuentePlan.iaInferida,
        confianza: NivelConfianza.alta,
      ),
      ItemMantenimiento(
        id: const Uuid().v4(),
        categoria: CategoriaMantenimiento.suspension,
        descripcion:
            'Inspección de juntas homocinéticas, crucetas y bujes de tren trasero',
        componenteAplica: TipoComponente.diferencial,
        intervaloKm: 15000,
        intervaloMeses: 12,
        esVigilanciaSwap: true,
        fuente: FuentePlan.iaInferida,
        confianza: NivelConfianza.alta,
      ),
    ]);

    final aspiracion = vehiculo.motor.aspiracion?.toLowerCase() ?? '';
    if (aspiracion.contains('turbo') || aspiracion.contains('supercharger')) {
      items.add(ItemMantenimiento(
        id: const Uuid().v4(),
        categoria: CategoriaMantenimiento.inspeccion,
        descripcion:
            'Inspección de mangueras de intercooler, abrazaderas y líneas de combustible',
        componenteAplica: TipoComponente.motor,
        intervaloKm: 10000,
        intervaloMeses: 6,
        esVigilanciaSwap: true,
        fuente: FuentePlan.iaInferida,
        confianza: NivelConfianza.alta,
      ));
    }

    alertas.addAll([
      AlertaIngenieria(
        id: const Uuid().v4(),
        vector: VectorEstresSwap.torqueDiferencial,
        severidad: SeveridadIngenieria.alta,
        componenteAfectado: 'Diferencial y Semiejes',
        titulo: 'Sobrecarga de par torsional sobre diferencial original',
        diagnostico:
            'El incremento de torque del motor actual somete a esfuerzo severo los semiejes y la relación piñón-corona diseñados para el motor OEM.',
        recomendacionUpgrade:
            'Inspeccionar limalla en tapón magnético y evaluar upgrade a diferencial LSD reforzado.',
      ),
      AlertaIngenieria(
        id: const Uuid().v4(),
        vector: VectorEstresSwap.soportesNvh,
        severidad: SeveridadIngenieria.media,
        componenteAfectado: 'Soportes de motor y subchasis',
        titulo: 'Fatiga en soportes adaptadores y bujes',
        diagnostico:
            'Las patas de motor adaptadas transmiten mayor vibración y torsión al subchasis delantero.',
        recomendacionUpgrade:
            'Re-torqueo periódico y uso de bujes de poliuretano de dureza intermedia.',
      ),
      AlertaIngenieria(
        id: const Uuid().v4(),
        vector: VectorEstresSwap.disipacionTermica,
        severidad: SeveridadIngenieria.media,
        componenteAfectado: 'Sistema de Refrigeración',
        titulo: 'Disipación térmica en vano motor',
        diagnostico:
            'Mayor densidad de potencia requiere controlar picos de temperatura en aceite y refrigerante.',
        recomendacionUpgrade:
            'Radiador de aluminio de mayor capacidad y líquido refrigerante de alto rendimiento.',
      ),
    ]);
  }

  return PlanMantenimiento(
    id: planId,
    vehiculoId: vehiculo.id,
    version: 1,
    fechaGeneracion: DateTime.now(),
    items: items,
    alertasIngenieria: alertas,
    // Plan base local = fallback sin investigación IA: intervalos genéricos.
    requiereReview: true,
  );
}

PlanMantenimiento _generarPlanBaseLocalMoto(Vehiculo vehiculo) {
  final planId = const Uuid().v4();
  final tieneSwap = !vehiculo.motor.esOriginal || !vehiculo.transmision.esOriginal;

  final items = <ItemMantenimiento>[
    ItemMantenimiento(
      id: const Uuid().v4(),
      categoria: CategoriaMantenimiento.motor,
      descripcion: 'Cambio de aceite de motor y filtro',
      componenteAplica: TipoComponente.motor,
      intervaloKm: 5000,
      intervaloMeses: 6,
      intervaloSeveroKm: 3000,
      fuente: FuentePlan.iaInferida,
      confianza: NivelConfianza.baja,
    ),
    ItemMantenimiento(
      id: const Uuid().v4(),
      categoria: CategoriaMantenimiento.motor,
      descripcion: 'Limpieza o cambio de filtro de aire',
      componenteAplica: TipoComponente.motor,
      intervaloKm: 12000,
      intervaloMeses: 12,
      intervaloSeveroKm: 6000,
      fuente: FuentePlan.iaInferida,
      confianza: NivelConfianza.baja,
    ),
    ItemMantenimiento(
      id: const Uuid().v4(),
      categoria: CategoriaMantenimiento.motor,
      descripcion: 'Inspección y ajuste de holgura de válvulas',
      componenteAplica: TipoComponente.motor,
      intervaloKm: 24000,
      intervaloMeses: 24,
      fuente: FuentePlan.iaInferida,
      confianza: NivelConfianza.baja,
    ),
    ItemMantenimiento(
      id: const Uuid().v4(),
      categoria: CategoriaMantenimiento.frenos,
      descripcion: 'Inspección de pastillas y discos de freno',
      componenteAplica: TipoComponente.frenos,
      intervaloKm: 15000,
      intervaloMeses: 12,
      intervaloSeveroKm: 10000,
      fuente: FuentePlan.iaInferida,
      confianza: NivelConfianza.baja,
    ),
    ItemMantenimiento(
      id: const Uuid().v4(),
      categoria: CategoriaMantenimiento.frenos,
      descripcion: 'Cambio de líquido de frenos',
      componenteAplica: TipoComponente.frenos,
      intervaloKm: 24000,
      intervaloMeses: 24,
      fuente: FuentePlan.iaInferida,
      confianza: NivelConfianza.baja,
    ),
    ItemMantenimiento(
      id: const Uuid().v4(),
      categoria: CategoriaMantenimiento.suspension,
      descripcion: 'Cambio de aceite de horquillas y revisión de retenes',
      componenteAplica: TipoComponente.suspension,
      intervaloKm: 20000,
      intervaloMeses: 24,
      fuente: FuentePlan.iaInferida,
      confianza: NivelConfianza.baja,
    ),
    ItemMantenimiento(
      id: const Uuid().v4(),
      categoria: CategoriaMantenimiento.motor,
      descripcion: 'Reemplazo de bujías de encendido',
      componenteAplica: TipoComponente.motor,
      intervaloKm: 15000,
      intervaloMeses: 24,
      fuente: FuentePlan.iaInferida,
      confianza: NivelConfianza.baja,
    ),
  ];

  if (vehiculo.drivetrain == Drivetrain.correa) {
    items.add(ItemMantenimiento(
      id: const Uuid().v4(),
      categoria: CategoriaMantenimiento.transmision,
      descripcion: 'Inspección de correa de transmisión secundaria',
      componenteAplica: TipoComponente.transmision,
      intervaloKm: 10000,
      intervaloMeses: 12,
      fuente: FuentePlan.iaInferida,
      confianza: NivelConfianza.baja,
    ));
  } else if (vehiculo.drivetrain == Drivetrain.cardan) {
    items.add(ItemMantenimiento(
      id: const Uuid().v4(),
      categoria: CategoriaMantenimiento.diferencial,
      descripcion: 'Cambio de aceite de transmisión final (cardán)',
      componenteAplica: TipoComponente.diferencial,
      intervaloKm: 20000,
      intervaloMeses: 24,
      fuente: FuentePlan.iaInferida,
      confianza: NivelConfianza.baja,
    ));
  } else {
    items.addAll([
      ItemMantenimiento(
        id: const Uuid().v4(),
        categoria: CategoriaMantenimiento.transmision,
        descripcion: 'Limpieza, tensión y lubricación de cadena',
        componenteAplica: TipoComponente.transmision,
        intervaloKm: 500,
        intervaloMeses: 1,
        intervaloSeveroKm: 300,
        fuente: FuentePlan.iaInferida,
        confianza: NivelConfianza.baja,
      ),
      ItemMantenimiento(
        id: const Uuid().v4(),
        categoria: CategoriaMantenimiento.transmision,
        descripcion: 'Inspección y cambio de kit de arrastre',
        componenteAplica: TipoComponente.transmision,
        intervaloKm: 20000,
        intervaloMeses: 24,
        intervaloSeveroKm: 15000,
        fuente: FuentePlan.iaInferida,
        confianza: NivelConfianza.baja,
      ),
    ]);
  }

  final alertas = <AlertaIngenieria>[];
  if (tieneSwap) {
    items.add(ItemMantenimiento(
      id: const Uuid().v4(),
      categoria: CategoriaMantenimiento.inspeccion,
      descripcion:
          'Re-torqueo de anclajes de motor, basculante y alineación de eje trasero',
      componenteAplica: TipoComponente.otro,
      intervaloKm: 5000,
      intervaloMeses: 6,
      esVigilanciaSwap: true,
      fuente: FuentePlan.iaInferida,
      confianza: NivelConfianza.alta,
    ));
    alertas.add(AlertaIngenieria(
      id: const Uuid().v4(),
      vector: VectorEstresSwap.torqueDiferencial,
      severidad: SeveridadIngenieria.alta,
      componenteAfectado: 'Transmisión secundaria / Arrastre',
      titulo: 'Sobreesfuerzo sobre kit de arrastre original',
      diagnostico:
          'Mayor torque y potencia aumentan la fatiga en cadena/correa y piñón de ataque.',
      recomendacionUpgrade:
          'Usar cadena sellada reforzada O-Ring/X-Ring y verificar tensión cada 500 km.',
    ));
  }

  return PlanMantenimiento(
    id: planId,
    vehiculoId: vehiculo.id,
    version: 1,
    fechaGeneracion: DateTime.now(),
    items: items,
    alertasIngenieria: alertas,
    requiereReview: true,
  );
}
