import 'dart:convert';
import 'dart:typed_data';

import 'package:car_main/data/vehiculo_repository.dart';
import 'package:car_main/database/database.dart';
import 'package:car_main/models/componente.dart';
import 'package:car_main/models/enums.dart';
import 'package:car_main/models/motorizacion.dart';
import 'package:car_main/models/vehiculo.dart';
import 'package:car_main/providers/providers.dart';
import 'package:car_main/screens/crear_vehiculo/crear_vehiculo_screen.dart';
import 'package:car_main/services/api_client.dart';
import 'package:car_main/theme/ios_theme.dart';
import 'package:car_main/utils/analitica_vehiculo.dart';
import 'package:car_main/widgets/vehiculo_avatar.dart';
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

void main() {
  group('Soporte para motocicletas y selector de tipo', () {
    test('Vehiculo.fromJson antiguo sin tipoVehiculo cae por defecto a automovil',
        () {
      final v = Vehiculo.fromJson({
        'id': 'legacy-1',
        'propietarioId': 'local',
        'marca': 'Toyota',
        'modelo': 'Corolla',
        'anio': 2015,
        'drivetrain': 'fwd',
        'motor': {'codigo': '2ZR-FE', 'tipoCombustible': 'gasolina'},
        'transmision': {'codigo': 'CVT', 'tipo': 'cvt'},
      });
      expect(v.tipoVehiculo, TipoVehiculo.automovil);
      expect(v.drivetrain, Drivetrain.fwd);
    });

    test('Persiste TipoVehiculo y Drivetrain de motocicleta en SQLite', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = VehiculoRepository(db);

      final moto = Vehiculo(
        id: 'moto-1',
        propietarioId: 'local',
        tipoVehiculo: TipoVehiculo.motocicleta,
        marca: 'BMW',
        modelo: 'R 1250 GS',
        anio: 2023,
        drivetrain: Drivetrain.cardan,
        motor: const Motor(
          codigo: 'BOXER-1254',
          tipoCombustible: TipoCombustible.gasolina,
          cilindrada: 1.254,
          cilindros: 2,
          potenciaHp: 136,
        ),
        transmision: const Transmision(
          codigo: '6MT',
          tipo: TipoTransmision.manual,
          marchas: 6,
        ),
      );

      await repo.saveVehiculo(moto);
      final leida = await repo.getVehiculo('moto-1');
      expect(leida, isNotNull);
      expect(leida!.tipoVehiculo, TipoVehiculo.motocicleta);
      expect(leida.drivetrain, Drivetrain.cardan);
      expect(detectarTipoSilueta(leida), TipoSiluetaVehiculo.motocicleta);

      // Analítica no debe confundir BMW R 1250 GS con automóvil premium
      final seg = AnaliticaVehiculo.clasificarVehiculo(leida);
      expect(seg.segmento, SegmentoVehiculo.motocicleta);
    });

    test('ApiClient envía tipoVehiculo=motocicleta y drivetrain canónico',
        () async {
      final capturadas = <RequestOptions>[];
      final api = ApiClient(
        baseUrl: 'http://localhost:8080',
        authToken: 'tok-1',
        adapter: _FakeAdapter((opts) async {
          capturadas.add(opts);
          if (opts.path == '/api/motorizacion') {
            return _json({
              'drivetrain': 'CARDAN',
              'motores': [],
              'transmisiones': [],
            });
          }
          return _json({
            'plan': {
              'id': 'p-1',
              'version': 1,
              'fechaGeneracion': '2026-11-30T00:00:00Z',
              'items': [
                {
                  'id': 'cad',
                  'categoria': 'transmision',
                  'descripcion': 'Limpiar cadena',
                  'componenteAplica': 'transmision',
                  'intervaloKm': 500,
                  'fuente': 'ia',
                  'confianza': 'alta',
                },
              ],
            },
          });
        }),
      );

      final sugs = await api.buscarMotorizacion(
        tipoVehiculo: TipoVehiculo.motocicleta,
        marca: 'BMW',
        modelo: 'R 1250 GS',
        anio: 2023,
      );
      expect(sugs?.drivetrain, Drivetrain.cardan);
      expect(capturadas.first.queryParameters['tipoVehiculo'], 'motocicleta');

      final moto = Vehiculo(
        id: 'm-api',
        propietarioId: 'local',
        tipoVehiculo: TipoVehiculo.motocicleta,
        marca: 'BMW',
        modelo: 'R 1250 GS',
        anio: 2023,
        drivetrain: Drivetrain.cardan,
        motor: const Motor(
          codigo: 'BOXER',
          tipoCombustible: TipoCombustible.gasolina,
          cilindrada: 1.254,
        ),
        transmision: const Transmision(
          codigo: '6MT',
          tipo: TipoTransmision.manual,
        ),
      );
      final plan = await api.solicitarPlan(moto);
      expect(plan, isNotNull);
      expect(capturadas[1].queryParameters['tipoVehiculo'], 'motocicleta');
      expect(capturadas[1].queryParameters['drivetrain'], 'CARDAN');
    });

    test('Plan base offline de motocicleta adapta ítems según cadena/correa/cardán',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final container = ProviderContainer(overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        databaseProvider.overrideWithValue(db),
        conexionServidorProvider.overrideWith((ref) => Future.value(false)),
      ]);
      addTearDown(container.dispose);

      final moto = Vehiculo(
        id: 'moto-off',
        propietarioId: 'local',
        tipoVehiculo: TipoVehiculo.motocicleta,
        marca: 'Yamaha',
        modelo: 'MT-07',
        anio: 2023,
        drivetrain: Drivetrain.cadena,
        motor: const Motor(
          codigo: 'CP2',
          tipoCombustible: TipoCombustible.gasolina,
          cilindrada: 0.689,
        ),
        transmision: const Transmision(
          codigo: '6MT',
          tipo: TipoTransmision.manual,
        ),
      );

      await container.read(crearVehiculoProvider((moto, false)).future);
      final plan = await container.read(planProvider('moto-off').future);
      expect(plan, isNotNull);
      expect(
        plan!.items.any((i) => i.descripcion.toLowerCase().contains('cadena')),
        isTrue,
      );
      expect(
        plan.items.any((i) => i.descripcion.toLowerCase().contains('cabina')),
        isFalse,
      );
    });

    testWidgets(
        'Selector de Tipo de vehículo en CrearVehiculoScreen cambia tracción, cc y guarda motocicleta',
        (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      SharedPreferences.setMockInitialValues({
        'carmain_auth_token': 'tok-1',
        'carmain_cuenta_cache':
            '{"id":"cta-1","email":"moto@carmain.app","nombre":"Moto","plan":"basico","ciclo":"mensual","vehiculoIds":[],"entitlements":{"maxVehiculos":1,"maxSesionesActivas":1,"maxConsultasIaMes":8,"backupNube":true,"reportePdf":false,"alertasSwapCompletas":false,"selloTaller":false}}',
      });
      final prefs = await SharedPreferences.getInstance();
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = VehiculoRepository(db);

      TipoVehiculo? tipoBuscado;
      final api = _MotoFakeApi((tipo) => tipoBuscado = tipo);

      await tester.pumpWidget(ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          databaseProvider.overrideWithValue(db),
          apiClientProvider.overrideWithValue(api),
          conexionServidorProvider.overrideWith((ref) => Future.value(false)),
        ],
        child: MaterialApp(
          theme: buildCarMainTheme(Brightness.light),
          home: const CrearVehiculoScreen(),
        ),
      ));
      await tester.pumpAndSettle();

      // Inicialmente automóvil: FWD visible, Cadena no.
      expect(find.text('FWD'), findsOneWidget);
      expect(find.text('Cadena'), findsNothing);

      // Cambiar selector a Motocicleta
      await tester.tap(find.text('Motocicleta'));
      await tester.pumpAndSettle();

      expect(find.text('Cadena'), findsOneWidget);
      expect(find.text('Correa'), findsOneWidget);
      expect(find.text('Cardán'), findsOneWidget);
      expect(find.text('FWD'), findsNothing);
      expect(find.text('Cilindrada (cc, opcional)'), findsOneWidget);

      await tester.enterText(
          find.widgetWithText(TextFormField, 'Marca *'), 'Yamaha');
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Modelo *'), 'MT-07');
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Año *'), '2023');

      await tester.pump(const Duration(milliseconds: 900));
      await tester.pumpAndSettle();
      expect(tipoBuscado, TipoVehiculo.motocicleta);

      // Autollenado debe convertir 0.689 L -> 689 cc
      final cilField = tester.widget<TextFormField>(
          find.widgetWithText(TextFormField, 'Cilindrada (cc, opcional)'));
      expect(cilField.controller?.text, '689');

      // Guardar y verificar en DB
      await tester.scrollUntilVisible(
        find.text('Guardar vehículo'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('Guardar vehículo'));
      await tester.tap(find.text('Guardar vehículo'));
      await tester.pumpAndSettle();

      final guardados = await repo.getAllVehiculos();
      expect(guardados, hasLength(1));
      expect(guardados.first.tipoVehiculo, TipoVehiculo.motocicleta);
      expect(guardados.first.drivetrain, Drivetrain.cadena);
      expect(guardados.first.motor.cilindrada, closeTo(0.689, 0.001));
    });
  });
}

class _MotoFakeApi extends ApiClient {
  final void Function(TipoVehiculo) onBuscar;
  _MotoFakeApi(this.onBuscar) : super(baseUrl: 'http://localhost:8080');

  @override
  Future<SugerenciasMotorizacion?> buscarMotorizacion({
    TipoVehiculo tipoVehiculo = TipoVehiculo.automovil,
    required String marca,
    required String modelo,
    required int anio,
    String? trim,
  }) async {
    onBuscar(tipoVehiculo);
    return SugerenciasMotorizacion(
      drivetrain: Drivetrain.cadena,
      motores: const [
        OpcionMotor(
          codigo: 'CP2',
          cilindrada: 0.689,
          cilindros: 2,
          combustible: TipoCombustible.gasolina,
        ),
      ],
      transmisiones: const [
        OpcionTransmision(codigo: '6MT', tipo: TipoTransmision.manual, marchas: 6),
      ],
    );
  }
}
