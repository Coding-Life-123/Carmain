import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'providers/providers.dart';
import 'providers/suscripcion_providers.dart';
import 'screens/crear_vehiculo/crear_vehiculo_screen.dart';
import 'screens/detalle_vehiculo/detalle_vehiculo_screen.dart';
import 'screens/garage/garage_shell_screen.dart';
import 'screens/registrar_mantenimiento/registrar_mantenimiento_screen.dart';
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

class CarMainApp extends StatelessWidget {
  const CarMainApp({super.key});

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
      home: const GarageShellScreen(),
      routes: {
        '/crear-vehiculo': (_) => const CrearVehiculoScreen(),
      },
      onGenerateRoute: (settings) {
        final name = settings.name;
        if (name != null) {
          if (name.startsWith('/detalle/')) {
            final id = name.replaceFirst('/detalle/', '');
            return CupertinoPageRoute(
              builder: (_) => DetalleVehiculoScreen(vehiculoId: id),
            );
          }
          if (name.startsWith('/registrar/')) {
            final id = name.replaceFirst('/registrar/', '');
            return CupertinoPageRoute(
              builder: (_) => RegistrarMantenimientoScreen(vehiculoId: id),
            );
          }
        }
        return null;
      },
    );
  }
}
