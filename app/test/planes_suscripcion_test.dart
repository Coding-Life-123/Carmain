import 'dart:convert';

import 'package:car_main/data/vehiculo_repository.dart';
import 'package:car_main/database/database.dart';
import 'package:car_main/models/componente.dart';
import 'package:car_main/models/enums.dart';
import 'package:car_main/models/motorizacion.dart';
import 'package:car_main/models/plan_mantenimiento.dart';
import 'package:car_main/models/plan_suscripcion.dart';
import 'package:car_main/models/vehiculo.dart';
import 'package:car_main/providers/providers.dart';
import 'package:car_main/providers/suscripcion_providers.dart';
import 'package:car_main/screens/garage/garaje_sidebar.dart';
import 'package:car_main/screens/planes/planes_screen.dart';
import 'package:car_main/services/api_client.dart';
import 'package:car_main/theme/ios_theme.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Vehiculo _vehiculoPrueba(String id) => Vehiculo(
      id: id,
      propietarioId: 'local',
      marca: 'Toyota',
      modelo: 'Corolla',
      anio: 2020,
      drivetrain: Drivetrain.fwd,
      tipoUso: TipoUso.normal,
      motor: const Motor(
        codigo: '2ZR-FE',
        tipoCombustible: TipoCombustible.gasolina,
      ),
      transmision: const Transmision(
        codigo: 'K313',
        tipo: TipoTransmision.cvt,
      ),
      kilometrajeActual: 35000,
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Topes por plan en crearVehiculoProvider', () {
    test('Plan Gratis permite 1 vehículo y bloquea el 2do con QuotaExceededException',
        () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = VehiculoRepository(db);
      final prefs = await SharedPreferences.getInstance();

      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          repositoryProvider.overrideWithValue(repo),
          conexionServidorProvider.overrideWith((_) async => false),
          apiClientProvider
              .overrideWithValue(ApiClient(baseUrl: 'http://localhost:8080')),
        ],
      );
      addTearDown(container.dispose);

      await container
          .read(crearVehiculoProvider((_vehiculoPrueba('v-1'), true)).future);

      await expectLater(
        container
            .read(crearVehiculoProvider((_vehiculoPrueba('v-2'), true)).future),
        throwsA(isA<QuotaExceededException>()),
      );
    });

    test('Cuenta CarMain Plus permite crear múltiples vehículos', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = VehiculoRepository(db);

      final cuentaPlus = CuentaUsuario(
        id: 'cta-plus',
        email: 'plus@carmain.app',
        nombre: 'Tester Plus',
        plan: TipoPlanSuscripcion.plus,
        ciclo: CicloFacturacion.anual,
        vehiculoIds: const [],
        entitlements: EntitlementsPlan.porPlan(TipoPlanSuscripcion.plus),
      );
      SharedPreferences.setMockInitialValues({
        'carmain_cuenta_cache': jsonEncode(cuentaPlus.toJson()),
      });
      final prefs = await SharedPreferences.getInstance();

      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          repositoryProvider.overrideWithValue(repo),
          conexionServidorProvider.overrideWith((_) async => false),
          apiClientProvider
              .overrideWithValue(ApiClient(baseUrl: 'http://localhost:8080')),
        ],
      );
      addTearDown(container.dispose);

      await container
          .read(crearVehiculoProvider((_vehiculoPrueba('p-1'), true)).future);
      await container
          .read(crearVehiculoProvider((_vehiculoPrueba('p-2'), true)).future);

      final lista = await repo.getAllVehiculos();
      expect(lista.length, 2);

      // Plus ahora tiene tope de 10 vehículos (no ilimitado).
      for (int i = 3; i <= 10; i++) {
        await container
            .read(crearVehiculoProvider((_vehiculoPrueba('p-$i'), true)).future);
      }
      await expectLater(
        container
            .read(crearVehiculoProvider((_vehiculoPrueba('p-11'), true)).future),
        throwsA(isA<QuotaExceededException>()),
      );
    });

    test('CatalogoPlanesNotifier actualiza límites y precios desde el servidor',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final apiFake = _ApiSpyPlan(
        catalogoRemoto: CatalogoRemotoPlanes({
          TipoPlanSuscripcion.gratis: const OfertaPlanRemota(
            plan: TipoPlanSuscripcion.gratis,
            nombre: 'Gratis',
            mensualCop: 0,
            anualCop: 0,
            equivalenteMensualAnualCop: 0,
            entitlements: EntitlementsPlan(
              maxVehiculos: 2,
              maxSesionesActivas: 1,
              maxConsultasIaMes: 0,
              backupNube: false,
              reportePdf: false,
              alertasSwapCompletas: false,
              selloTaller: false,
            ),
          ),
          TipoPlanSuscripcion.plus: const OfertaPlanRemota(
            plan: TipoPlanSuscripcion.plus,
            nombre: 'CarMain Plus',
            mensualCop: 16900,
            anualCop: 139000,
            equivalenteMensualAnualCop: 11583,
            entitlements: EntitlementsPlan(
              maxVehiculos: 12,
              maxSesionesActivas: 12,
              maxConsultasIaMes: 40,
              backupNube: true,
              reportePdf: true,
              alertasSwapCompletas: true,
              selloTaller: false,
            ),
          ),
        }),
      );

      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          apiClientProvider.overrideWithValue(apiFake),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(entitlementsActualesProvider).maxVehiculos, 1);
      await container.read(catalogoPlanesProvider.notifier).refrescar();

      expect(container.read(entitlementsActualesProvider).maxVehiculos, 2);
      final plus =
          container.read(catalogoPlanesProvider).oferta(TipoPlanSuscripcion.plus);
      expect(plus.mensualCop, 16900);
      expect(plus.entitlements.maxVehiculos, 12);
    });

    test('Plan Gratis bloquea IA (motorizacion y solicitarPlan) y Plan Básico la habilita',
        () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = VehiculoRepository(db);
      final apiFake = _ApiSpyPlan();

      // 1. Cuenta Gratis: motorización devuelve null sin llamar API y vehículo usa plan base local.
      final cuentaGratis = CuentaUsuario(
        id: 'cta-gratis',
        email: 'gratis@carmain.app',
        nombre: 'Tester Gratis',
        plan: TipoPlanSuscripcion.gratis,
        ciclo: CicloFacturacion.mensual,
        vehiculoIds: const [],
        entitlements: EntitlementsPlan.porPlan(TipoPlanSuscripcion.gratis),
      );
      SharedPreferences.setMockInitialValues({
        'carmain_auth_token': 'tok-gratis',
        'carmain_cuenta_cache': jsonEncode(cuentaGratis.toJson()),
      });
      var prefs = await SharedPreferences.getInstance();

      final cGratis = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          repositoryProvider.overrideWithValue(repo),
          conexionServidorProvider.overrideWith((_) async => true),
          apiClientProvider.overrideWithValue(apiFake),
        ],
      );
      addTearDown(cGratis.dispose);

      final sugGratis = await cGratis
          .read(motorizacionBusquedaProvider('automovil|Toyota|Corolla|2020|').future);
      expect(sugGratis, isNull);
      await cGratis
          .read(crearVehiculoProvider((_vehiculoPrueba('g-1'), true)).future);
      expect(apiFake.llamadasIa, 0);

      // 2. Cuenta Básico: sí invoca motorización.
      final cuentaBasico = CuentaUsuario(
        id: 'cta-basico',
        email: 'basico@carmain.app',
        nombre: 'Tester Básico',
        plan: TipoPlanSuscripcion.basico,
        ciclo: CicloFacturacion.mensual,
        vehiculoIds: const [],
        entitlements: EntitlementsPlan.porPlan(TipoPlanSuscripcion.basico),
      );
      SharedPreferences.setMockInitialValues({
        'carmain_auth_token': 'tok-basico',
        'carmain_cuenta_cache': jsonEncode(cuentaBasico.toJson()),
      });
      prefs = await SharedPreferences.getInstance();

      final cBasico = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          repositoryProvider.overrideWithValue(repo),
          conexionServidorProvider.overrideWith((_) async => true),
          apiClientProvider.overrideWithValue(apiFake),
        ],
      );
      addTearDown(cBasico.dispose);

      await cBasico
          .read(motorizacionBusquedaProvider('automovil|Toyota|Corolla|2020|').future);
      expect(apiFake.llamadasIa, 1);
    });
  });

  group('PlanesScreen UI', () {
    testWidgets('Muestra precios en COP y alterna Anual/Mensual y Dueños/Talleres',
        (tester) async {
      final prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            vehiculosProvider.overrideWith((_) async => const []),
          ],
          child: MaterialApp(
            theme: buildCarMainTheme(Brightness.light),
            home: const PlanesScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Anual por defecto para Dueños
      expect(find.text('Planes CarMain'), findsOneWidget);
      expect(find.text('CarMain Plus'), findsOneWidget);
      expect(find.textContaining('119.000'), findsOneWidget);

      await tester.scrollUntilVisible(find.text('CarMain Básico'), 200);
      expect(find.text('CarMain Básico'), findsOneWidget);
      expect(find.textContaining('49.900'), findsOneWidget);

      // Cambiar a Mensual
      await tester.scrollUntilVisible(find.text('Mensual'), -200);
      await tester.tap(find.text('Mensual'));
      await tester.pumpAndSettle();
      expect(find.textContaining('14.900'), findsOneWidget);
      expect(find.textContaining('5.900'), findsOneWidget);

      // Bajar al bloque Plan Gratis dentro del ListView
      await tester.scrollUntilVisible(find.text('Plan Gratis'), 200);
      expect(find.text('Plan Gratis'), findsOneWidget);

      // Volver arriba y cambiar a Para Talleres
      await tester.scrollUntilVisible(find.text('Para Talleres'), -300);
      await tester.tap(find.text('Para Talleres'));
      await tester.pumpAndSettle();
      expect(find.text('Taller Pro'), findsOneWidget);
      expect(find.textContaining('59.900'), findsOneWidget);
    });
  });

  group('GarajeSidebar entrada a Mi Plan y tope', () {
    testWidgets('Muestra Mi Plan Gratis y tope 1/1 cuando ya existe 1 vehículo',
        (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final v1 = _vehiculoPrueba('v-1');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            vehiculosProvider.overrideWith((_) async => [v1]),
            allPlanesMapProvider.overrideWith((_) async => const {}),
            conexionServidorProvider.overrideWith((_) async => false),
          ],
          child: MaterialApp(
            theme: buildCarMainTheme(Brightness.light),
            home: Scaffold(
              body: GarajeSidebar(
                vehiculoActivoId: 'v-1',
                onSeleccionarVehiculo: (_) {},
                onCrearVehiculo: () {},
                onEditarVehiculo: (_) {},
                onActualizarKm: (_) {},
                onEliminarVehiculo: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Mi Plan · Gratis'), findsOneWidget);
      expect(find.text('Nuevo vehículo (Límite 1/1)'), findsOneWidget);
    });
  });
}

class _ApiSpyPlan extends ApiClient {
  _ApiSpyPlan({this.catalogoRemoto}) : super(baseUrl: 'http://localhost:8080');

  final CatalogoRemotoPlanes? catalogoRemoto;
  int llamadasIa = 0;

  @override
  Future<CatalogoRemotoPlanes?> obtenerCatalogoPlanes() async => catalogoRemoto;

  @override
  Future<SugerenciasMotorizacion?> buscarMotorizacion({
    TipoVehiculo tipoVehiculo = TipoVehiculo.automovil,
    required String marca,
    required String modelo,
    required int anio,
    String? trim,
  }) async {
    llamadasIa++;
    return const SugerenciasMotorizacion(motores: [], transmisiones: []);
  }

  @override
  Future<PlanMantenimiento?> solicitarPlan(
    Vehiculo vehiculo, {
    Duration? receiveTimeout,
  }) async {
    llamadasIa++;
    return null;
  }
}
