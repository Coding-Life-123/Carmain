import 'dart:convert';
import 'dart:typed_data';

import 'package:car_main/data/vehiculo_repository.dart';
import 'package:car_main/database/database.dart';
import 'package:car_main/models/componente.dart';
import 'package:car_main/models/enums.dart';
import 'package:car_main/models/vehiculo.dart';
import 'package:car_main/providers/providers.dart';
import 'package:car_main/providers/sesiones_providers.dart';
import 'package:car_main/services/api_client.dart';
import 'package:car_main/theme/ios_theme.dart';
import 'package:car_main/widgets/compartir_vehiculo_sheet.dart';
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;
  _FakeAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object? body, {int status = 200}) => ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

Vehiculo _vehiculoPrueba() => Vehiculo(
      id: 'veh-test-1',
      propietarioId: 'local',
      marca: 'Toyota',
      modelo: 'Corolla',
      anio: 2020,
      drivetrain: Drivetrain.fwd,
      motor: const Motor(
        codigo: '2ZR-FE',
        tipoCombustible: TipoCombustible.gasolina,
      ),
      transmision: const Transmision(
        codigo: 'CVT',
        tipo: TipoTransmision.cvt,
      ),
      kilometrajeActual: 45000,
    );

void main() {
  group('Revocar y conciliar sesiones de taller', () {
    test('ApiClient.revocarSesion trata 404 como ya revocada y relanza 500',
        () async {
      var responder404 = true;
      final client = ApiClient(
        baseUrl: 'http://localhost:8080',
        authToken: 'tok-test',
        adapter: _FakeAdapter((opts) async {
          if (responder404) {
            return _json({'error': 'sesión no encontrada'}, status: 404);
          }
          return _json({'error': 'error interno'}, status: 500);
        }),
      );

      // No debe lanzar ante 404 (idempotente tras reinicio o expiración).
      await client.revocarSesion('ABC123');

      // Debe relanzar otros errores reales del servidor.
      responder404 = false;
      expect(
        () => client.revocarSesion('ABC123'),
        throwsA(isA<DioException>()),
      );
    });

    test(
        'sincronizarPropuestasRemotasProvider desactiva localmente sesiones que dan 404 en servidor',
        () async {
      SharedPreferences.setMockInitialValues({'carmain_auth_token': 'tok-1'});
      final prefs = await SharedPreferences.getInstance();
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final repo = VehiculoRepository(db);
      final vehiculo = _vehiculoPrueba();
      await repo.saveVehiculo(vehiculo);
      await repo.saveSesionMecanico(
        codigo: 'DEAD01',
        tokenLargo: 'toklargo1234567890abcdef',
        vehiculoId: vehiculo.id,
        duenoDeviceId: 'dev-1',
        expiresAt: DateTime.now().add(const Duration(hours: 24)),
      );

      final api = ApiClient(
        baseUrl: 'http://localhost:8080',
        authToken: 'tok-1',
        adapter: _FakeAdapter((opts) async {
          return _json({'error': 'sesión no encontrada'}, status: 404);
        }),
      );

      final container = ProviderContainer(overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        databaseProvider.overrideWithValue(db),
        apiClientProvider.overrideWithValue(api),
      ]);
      addTearDown(container.dispose);

      await container
          .read(sincronizarPropuestasRemotasProvider(vehiculo.id).future);

      final restantes = await repo.getSesionesActivas(vehiculo.id);
      expect(restantes, isEmpty);
    });

    testWidgets(
        'Al revocar desde CompartirVehiculoSheet regresa al menú para compartir aunque el servidor devuelva 404',
        (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      SharedPreferences.setMockInitialValues({'carmain_auth_token': 'tok-1'});
      final prefs = await SharedPreferences.getInstance();
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final repo = VehiculoRepository(db);
      final vehiculo = _vehiculoPrueba();
      await repo.saveVehiculo(vehiculo);

      var sesionesEnServidor = <String>{};
      var deleteStatus = 200;

      final api = ApiClient(
        baseUrl: 'http://localhost:8080',
        authToken: 'tok-1',
        adapter: _FakeAdapter((opts) async {
          if (opts.method == 'POST' && opts.path == '/api/sesion') {
            sesionesEnServidor.add('XYZ987');
            return _json({
              'codigo': 'XYZ987',
              'tokenLargo': 'abcdef1234567890abcdef1234567890',
              'expiraEn':
                  DateTime.now().add(const Duration(hours: 24)).toIso8601String(),
            }, status: 201);
          }
          if (opts.method == 'DELETE' && opts.path == '/api/sesion/XYZ987') {
            sesionesEnServidor.remove('XYZ987');
            return _json(
              deleteStatus == 404
                  ? {'error': 'no encontrada'}
                  : {'ok': true},
              status: deleteStatus,
            );
          }
          if (opts.method == 'GET' &&
              opts.path == '/api/sesion/XYZ987/propuestas') {
            if (!sesionesEnServidor.contains('XYZ987')) {
              return _json({'error': 'no encontrada'}, status: 404);
            }
            return _json({'codigo': 'XYZ987', 'propuestas': []});
          }
          return _json({'ok': true});
        }),
      );

      await tester.pumpWidget(ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          databaseProvider.overrideWithValue(db),
          apiClientProvider.overrideWithValue(api),
        ],
        child: MaterialApp(
          theme: buildCarMainTheme(Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  onPressed: () => CompartirVehiculoSheet.mostrar(ctx, vehiculo),
                  child: const Text('Abrir compartir'),
                ),
              ),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Abrir compartir'));
      await tester.pumpAndSettle();

      // Menú inicial visible (desplazamos el ListView hasta el botón de generar)
      await tester.scrollUntilVisible(
        find.text('Generar enlace y código QR'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('Generar enlace y código QR'));
      expect(find.text('Generar enlace y código QR'), findsOneWidget);

      // Generar enlace
      await tester.tap(find.text('Generar enlace y código QR'));
      await tester.pumpAndSettle();

      expect(find.text('XYZ987'), findsOneWidget);
      expect(find.text('Generar enlace y código QR'), findsNothing);
      expect(find.text('Revocar'), findsAtLeastNWidgets(1));

      // Simulamos que el servidor ya la perdió (404 al revocar)
      deleteStatus = 404;

      // Revocar desde el botón "Revocar" visible
      await tester.ensureVisible(find.text('Revocar').first);
      await tester.tap(find.text('Revocar').first);
      await tester.pumpAndSettle();

      // Debe regresar inmediatamente al menú para compartir y limpiar sesiones activas
      await tester.scrollUntilVisible(
        find.text('Generar enlace y código QR'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Generar enlace y código QR'), findsOneWidget);
      expect(find.text('XYZ987'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('No hay sesiones activas para este vehículo.'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('No hay sesiones activas para este vehículo.'),
          findsOneWidget);
      expect(await repo.getSesionesActivas(vehiculo.id), isEmpty);
    });

    testWidgets(
        'Al reabrir CompartirVehiculoSheet con sesión vigente la muestra, y si expiró en servidor (404) la depura',
        (tester) async {
      SharedPreferences.setMockInitialValues({'carmain_auth_token': 'tok-1'});
      final prefs = await SharedPreferences.getInstance();
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final repo = VehiculoRepository(db);
      final vehiculo = _vehiculoPrueba();
      await repo.saveVehiculo(vehiculo);
      await repo.saveSesionMecanico(
        codigo: 'ACTV22',
        tokenLargo: '1234567890abcdef1234567890abcdef',
        vehiculoId: vehiculo.id,
        duenoDeviceId: 'dev-1',
        expiresAt: DateTime.now().add(const Duration(hours: 24)),
      );

      var vivaEnServidor = true;
      final api = ApiClient(
        baseUrl: 'http://localhost:8080',
        authToken: 'tok-1',
        adapter: _FakeAdapter((opts) async {
          if (opts.path == '/api/sesion/ACTV22/propuestas') {
            if (!vivaEnServidor) {
              return _json({'error': 'expirada'}, status: 404);
            }
            return _json({'codigo': 'ACTV22', 'propuestas': []});
          }
          return _json({'ok': true});
        }),
      );

      // Caso A: Sesión vigente en servidor -> reaparece QR y código al abrir
      await tester.pumpWidget(ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          databaseProvider.overrideWithValue(db),
          apiClientProvider.overrideWithValue(api),
        ],
        child: MaterialApp(
          theme: buildCarMainTheme(Brightness.light),
          home: Scaffold(
            body: CompartirVehiculoSheet(vehiculo: vehiculo),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.text('ACTV22'), findsOneWidget);
      expect(find.text('Enviar WhatsApp'), findsOneWidget);

      // Caso B: Sesión ya desactivada en servidor -> al reabrir desaparece
      vivaEnServidor = false;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          databaseProvider.overrideWithValue(db),
          apiClientProvider.overrideWithValue(api),
        ],
        child: MaterialApp(
          theme: buildCarMainTheme(Brightness.light),
          home: Scaffold(
            body: CompartirVehiculoSheet(vehiculo: vehiculo),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.text('ACTV22'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('Generar enlace y código QR'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Generar enlace y código QR'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('No hay sesiones activas para este vehículo.'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('No hay sesiones activas para este vehículo.'),
          findsOneWidget);
    });
  });
}
