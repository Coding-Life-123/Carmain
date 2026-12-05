import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'providers/notificaciones_providers.dart';
import 'providers/providers.dart';
import 'providers/suscripcion_providers.dart';
import 'screens/crear_vehiculo/crear_vehiculo_screen.dart';
import 'screens/cuenta/bienvenida_auth_screen.dart';
import 'screens/detalle_vehiculo/detalle_vehiculo_screen.dart';
import 'screens/garage/garage_shell_screen.dart';
import 'screens/registrar_mantenimiento/registrar_mantenimiento_screen.dart';
import 'services/notificaciones_service.dart';
import 'services/secure_storage_service.dart';
import 'theme/ios_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Si shared_preferences falla (plugin roto, disco lleno, prefs corruptas),
  // la app debe arrancar igual — solo se pierde la persistencia de ajustes.
  // Nunca bloquear runApp() por esto: fue la causa de una pantalla negra
  // en release (NoSuchMethodError del plugin por minificación de R8).
  SharedPreferences? prefs;
  try {
    prefs = await SharedPreferences.getInstance();
  } catch (e) {
    debugPrint('[main] shared_preferences no disponible ($e) '
        '— arrancando sin persistir ajustes');
  }

  // Cargar y migrar token/cuenta desde almacenamiento cifrado (Keystore/Keychain).
  const secureStorage = SecureStorageService();
  final initialToken = await secureStorage.readAndMigrateFromPrefs(
    AuthTokenNotifier.prefKey,
    prefs,
  );
  final initialCuentaJson = await secureStorage.readAndMigrateFromPrefs(
    CuentaActualNotifier.prefKey,
    prefs,
  );

  runApp(ProviderScope(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      secureStorageServiceProvider.overrideWithValue(secureStorage),
      initialAuthTokenProvider.overrideWithValue(initialToken),
      initialCuentaCacheProvider.overrideWithValue(initialCuentaJson),
    ],
    child: const CarMainApp(),
  ));
}

class CarMainApp extends ConsumerStatefulWidget {
  const CarMainApp({super.key});

  @override
  ConsumerState<CarMainApp> createState() => _CarMainAppState();
}

class _CarMainAppState extends ConsumerState<CarMainApp> {
  /// IDs de notificaciones ya mostradas en esta sesión (dedupe M-1): los
  /// providers se re-evalúan en cada rebuild — sin esto, cada navegación
  /// re-notificaría lo mismo.
  final _notificadasEstaSesion = <int>{};

  @override
  void initState() {
    super.initState();
    _arrancarNotificaciones();
  }

  Future<void> _arrancarNotificaciones() async {
    if (kIsWeb) return;
    // Inicializar el plugin y pedir permisos (M-1). En tests no hay canales
    // de plataforma: el servicio lo atrapa en silencio.
    await ref.read(notificacionesServiceProvider).inicializar();
    if (!mounted) return;

    // Reaccionar a cada evaluación del garaje: notificar lo urgente y
    // programar el próximo vencimiento por vehículo.
    ref.listenManual(
      evaluacionNotificacionesProvider,
      (anterior, siguiente) => _procesarEvaluacion(siguiente),
      fireImmediately: true,
    );
  }

  void _procesarEvaluacion(List<EvaluacionNotificacionesVehiculo> evaluacion) {
    final servicio = ref.read(notificacionesServiceProvider);
    if (!servicio.inicializado) return;

    for (final vehiculoEval in evaluacion) {
      final vehiculo = vehiculoEval.vehiculo;
      final nombreVehiculo = '${vehiculo.marca} ${vehiculo.modelo}';

      // 1. Vencidos — canal crítico, inmediato.
      for (final item in vehiculoEval.vencidos) {
        final id = idNotificacionEstable('${vehiculo.id}:${item.item.id}');
        if (_notificadasEstaSesion.add(id)) {
          servicio.mostrar(
            id: id,
            titulo: '$nombreVehiculo · servicio vencido',
            cuerpo:
                '${item.item.descripcion}. Actualiza el registro para volver al día.',
            canal: CanalNotificacion.vencido,
          );
        }
      }

      // 2. Próximos urgentes (≤300 km o ≤15 días) — canal suave, inmediato.
      for (final item in vehiculoEval.urgentes) {
        final id = idNotificacionEstable('${vehiculo.id}:u:${item.item.id}');
        if (_notificadasEstaSesion.add(id)) {
          servicio.mostrar(
            id: id,
            titulo: '$nombreVehiculo · servicio próximo',
            cuerpo: item.textoDetalle,
            canal: CanalNotificacion.proximo,
          );
        }
      }

      // 2b. Obligaciones legales (M-5): SOAT/RTM vencidos = multa real.
      for (final ob in vehiculoEval.obligacionesVencidas) {
        final id = idNotificacionEstable('${vehiculo.id}:ob:${ob.id}');
        if (_notificadasEstaSesion.add(id)) {
          servicio.mostrar(
            id: id,
            titulo:
                '$nombreVehiculo · ${etiquetaObligacion(ob.tipo)} vencido',
            cuerpo:
                'Venció el ${ob.venceEn.day}/${ob.venceEn.month}/${ob.venceEn.year}. '
                'Circular sin él acarrea multa y posiblemente inmovilización.',
            canal: CanalNotificacion.vencido,
          );
        }
      }
      for (final ob in vehiculoEval.obligacionesProximas) {
        final id = idNotificacionEstable('${vehiculo.id}:obp:${ob.id}');
        if (_notificadasEstaSesion.add(id)) {
          servicio.mostrar(
            id: id,
            titulo:
                '$nombreVehiculo · ${etiquetaObligacion(ob.tipo)} por vencer',
            cuerpo:
                'Vence el ${ob.venceEn.day}/${ob.venceEn.month}/${ob.venceEn.year}. '
                'Planea la renovación con tiempo.',
            canal: CanalNotificacion.proximo,
          );
        }
      }

      // 3. Odómetro desactualizado — recordar actualizar kilometraje.
      if (vehiculoEval.odometroDesactualizado) {
        final id = idNotificacionEstable('${vehiculo.id}:odometro');
        if (_notificadasEstaSesion.add(id)) {
          servicio.mostrar(
            id: id,
            titulo: 'Actualiza el kilometraje',
            cuerpo:
                'Hace más de 45 días no registras lecturas de $nombreVehiculo. '
                'Sin ellas no podemos predecir vencimientos.',
            canal: CanalNotificacion.odometro,
          );
        }
      }

      // 4. Programar el próximo vencimiento (dispara con la app cerrada).
      // Re-programar con el mismo id reemplaza la anterior.
      final idProgramada = idNotificacionEstable('${vehiculo.id}:proximo');
      final fecha = vehiculoEval.fechaProximoVencimiento;
      final itemProximo = vehiculoEval.itemProximo;
      if (fecha != null && itemProximo != null) {
        servicio.programar(
          id: idProgramada,
          titulo: '$nombreVehiculo · se acerca un servicio',
          cuerpo:
              '${itemProximo.item.descripcion} está por entrar en zona próxima. '
              '${itemProximo.textoDetalle}',
          cuando: fecha,
          canal: CanalNotificacion.proximo,
        );
      } else {
        // Sin ítems programables (todo vencido o sin plan): limpiar.
        servicio.cancelar(idProgramada);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CarMain',
      debugShowCheckedModeBanner: false,
      locale: const Locale('es', 'CO'),
      supportedLocales: const [
        Locale('es', 'CO'),
        Locale('es'),
      ],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: buildCarMainTheme(Brightness.light),
      darkTheme: buildCarMainTheme(Brightness.dark),
      home: const AuthGate(),
      routes: {
        '/crear-vehiculo': (_) => const CrearVehiculoScreen(),
      },
      onGenerateRoute: (settings) {
        final name = settings.name;
        if (name != null) {
          if (name.startsWith('/detalle/')) {
            final id = name.replaceFirst('/detalle/', '');
            return MaterialPageRoute(
              builder: (_) => DetalleVehiculoScreen(vehiculoId: id),
            );
          }
          if (name.startsWith('/registrar/')) {
            final id = name.replaceFirst('/registrar/', '');
            return MaterialPageRoute(
              builder: (_) => RegistrarMantenimientoScreen(vehiculoId: id),
            );
          }
        }
        return null;
      },
    );
  }
}

/// Gate raíz de la aplicación: impide acceder al garaje sin cuenta autenticada.
class AuthGate extends ConsumerWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cuenta = ref.watch(cuentaActualProvider);
    final token = ref.watch(authTokenProvider);
    final autenticado =
        cuenta != null && token != null && token.isNotEmpty;

    if (!autenticado) {
      return const BienvenidaAuthScreen();
    }
    return const GarageShellScreen();
  }
}
