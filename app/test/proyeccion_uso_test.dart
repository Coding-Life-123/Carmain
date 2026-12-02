import 'package:car_main/data/vehiculo_repository.dart';
import 'package:car_main/database/database.dart';
import 'package:car_main/models/componente.dart';
import 'package:car_main/models/enums.dart';
import 'package:car_main/models/plan_mantenimiento.dart';
import 'package:car_main/models/registro_mantenimiento.dart';
import 'package:car_main/models/vehiculo.dart';
import 'package:car_main/providers/providers.dart';
import 'package:car_main/providers/sesiones_providers.dart';
import 'package:car_main/screens/detalle_vehiculo/widgets/detalle_resumen_tab.dart';
import 'package:car_main/screens/garage/garaje_sidebar.dart';
import 'package:car_main/theme/ios_theme.dart';
import 'package:car_main/utils/analitica_vehiculo.dart';
import 'package:car_main/utils/proyeccion_uso.dart';
import 'package:car_main/widgets/estado_plan.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

RegistroMantenimiento _registro({
  required String id,
  required DateTime fecha,
  required int km,
  required List<ItemRealizado> items,
}) =>
    RegistroMantenimiento(
      id: id,
      vehiculoId: 'v-1',
      fecha: fecha,
      kilometraje: km,
      itemsRealizados: items,
    );

ItemRealizado _aceiteMotor({String? itemId, String desc = 'Cambio de aceite de motor y filtro'}) =>
    ItemRealizado(
      itemId: itemId,
      categoria: CategoriaMantenimiento.motor,
      descripcion: desc,
      componenteAplica: TipoComponente.motor,
    );

Vehiculo _vehiculoPrueba() => Vehiculo(
      id: 'v-uso',
      propietarioId: 'local',
      marca: 'Mazda',
      modelo: '3',
      anio: 2021,
      drivetrain: Drivetrain.fwd,
      motor: const Motor(
        codigo: 'PE-VPS',
        tipoCombustible: TipoCombustible.gasolina,
        cilindrada: 2.0,
      ),
      transmision: const Transmision(
        codigo: '6AT',
        tipo: TipoTransmision.automatica,
      ),
      kilometrajeActual: 32000,
    );

void main() {
  group('Detección y cálculo de ritmo por cambios de aceite', () {
    final hoy = DateTime(2026, 12, 1);

    test('esItemAceite detecta aceite de motor con/sin itemId y excluye transmisión',
        () {
      expect(esItemAceite(_aceiteMotor(itemId: 'oil-1')), isTrue);
      expect(esItemAceite(_aceiteMotor(itemId: null, desc: 'Aceite 5W-30 sintético')), isTrue);
      expect(
        esItemAceite(const ItemRealizado(
          categoria: CategoriaMantenimiento.transmision,
          descripcion: 'Cambio de aceite de transmisión automática',
          componenteAplica: TipoComponente.transmision,
        )),
        isFalse,
      );
      expect(
        esItemAceite(const ItemRealizado(
          categoria: CategoriaMantenimiento.diferencial,
          descripcion: 'Aceite diferencial',
          componenteAplica: TipoComponente.diferencial,
        )),
        isFalse,
      );
    });

    test('requiere mínimo 2 cambios válidos y pondera por días (no media simple)', () {
      // 1 solo cambio -> null
      expect(
        ritmoPorCambiosDeAceite([
          _registro(
            id: 'r1',
            fecha: DateTime(2026, 10, 1),
            km: 10000,
            items: [_aceiteMotor()],
          ),
        ], ahora: hoy),
        isNull,
      );

      // 2 segmentos: 90 días @ 20 km/día (1800 km) + 3 días @ 100 km/día (300 km)
      // Ponderado = 2100 / 93 ≈ 22.6 km/día (media simple habría sido 60).
      final r = calcularRitmoPorCambiosDeAceite([
        _registro(
          id: 'r1',
          fecha: DateTime(2026, 8, 1),
          km: 10000,
          items: [_aceiteMotor()],
        ),
        _registro(
          id: 'r2',
          fecha: DateTime(2026, 10, 30), // +90 días
          km: 11800,
          items: [_aceiteMotor()],
        ),
        _registro(
          id: 'r3',
          fecha: DateTime(2026, 11, 2), // +3 días
          km: 12100,
          items: [_aceiteMotor()],
        ),
      ], ahora: hoy);

      expect(r, isNotNull);
      expect(r!.segmentos, 2);
      expect(r.kmPorDia, closeTo(22.6, 0.2));
    });

    test('descarta segmentos inválidos (Δkm<=0, Δdías<1, >800 km/día, km=0 y fuera de 365 días)',
        () {
      final res = calcularRitmoPorCambiosDeAceite([
        // Hace más de 365 días (fin también fuera de ventana)
        _registro(
          id: 'old1',
          fecha: DateTime(2025, 1, 1),
          km: 9000,
          items: [_aceiteMotor()],
        ),
        _registro(
          id: 'old2',
          fecha: DateTime(2025, 6, 1),
          km: 11000,
          items: [_aceiteMotor()],
        ),
        // Mismo día (Δdías = 0)
        _registro(
          id: 'same1',
          fecha: DateTime(2026, 6, 1),
          km: 10000,
          items: [_aceiteMotor()],
        ),
        _registro(
          id: 'same2',
          fecha: DateTime(2026, 6, 1),
          km: 10050,
          items: [_aceiteMotor()],
        ),
        // Km regresivo / backfill Δkm <= 0
        _registro(
          id: 'back',
          fecha: DateTime(2026, 7, 1),
          km: 8000,
          items: [_aceiteMotor()],
        ),
        // >800 km/día (5000 km en 2 días)
        _registro(
          id: 'crazy',
          fecha: DateTime(2026, 7, 3),
          km: 13000,
          items: [_aceiteMotor()],
        ),
        // km = 0 por error: invalida segmentos que lo tocan
        _registro(
          id: 'zero',
          fecha: DateTime(2026, 8, 1),
          km: 0,
          items: [_aceiteMotor()],
        ),
        // Único segmento limpio real: 2026-09-01 (15000) -> 2026-11-01 (18050) = 61 días -> 50.0 km/d
        _registro(
          id: 'ok1',
          fecha: DateTime(2026, 9, 1),
          km: 15000,
          items: [_aceiteMotor()],
        ),
        _registro(
          id: 'ok2',
          fecha: DateTime(2026, 11, 1),
          km: 18050,
          items: [_aceiteMotor()],
        ),
      ], ahora: hoy);

      expect(res, isNotNull);
      expect(res!.segmentos, 1);
      expect(res.kmPorDia, 50.0);
    });
  });

  group('Fusión odómetro vs cambios de aceite', () {
    test('odómetro fresco gana; odómetro estalé + aceite usa aceite; nada devuelve null',
        () {
      const aceite = ResultadoRitmoAceite(kmPorDia: 42.0, segmentos: 2);

      // Odómetro fresco siempre gana aunque haya aceite
      final fresco = mejorRitmo(
        ritmoOdometro: 55.0,
        odometroFresco: true,
        ritmoAceite: aceite,
      );
      expect(fresco?.fuente, 'odometro');
      expect(fresco?.kmPorDia, 55.0);

      // Odómetro estancado (>90 días sin lecturas) + aceite -> aceite
      final porAceite = mejorRitmo(
        ritmoOdometro: 55.0,
        odometroFresco: false,
        ritmoAceite: aceite,
      );
      expect(porAceite?.fuente, 'aceite');
      expect(porAceite?.kmPorDia, 42.0);
      expect(porAceite?.segmentos, 2);

      // Nada -> null
      expect(mejorRitmo(), isNull);
    });

    test('ritmoUsoProvider prioriza aceite cuando lecturas de odómetro tienen >90 días',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = VehiculoRepository(db);

      final v = _vehiculoPrueba();
      await repo.saveVehiculo(v);

      final ahora = DateTime.now();
      // Lecturas viejas (>120 días)
      await repo.registrarLecturaKilometraje(
        vehiculoId: v.id,
        kilometraje: 20000,
        fecha: ahora.subtract(const Duration(days: 150)),
      );
      await repo.registrarLecturaKilometraje(
        vehiculoId: v.id,
        kilometraje: 21000,
        fecha: ahora.subtract(const Duration(days: 120)),
      );

      // 3 cambios de aceite en los últimos 220 días (solo 1 dentro de 90d, 40 km/día)
      await repo.saveRegistro(
        _registro(
          id: 'oil-1',
          fecha: ahora.subtract(const Duration(days: 220)),
          km: 23600,
          items: [_aceiteMotor()],
        ).copyWith(vehiculoId: v.id),
      );
      await repo.saveRegistro(
        _registro(
          id: 'oil-2',
          fecha: ahora.subtract(const Duration(days: 110)),
          km: 28000,
          items: [_aceiteMotor()],
        ).copyWith(vehiculoId: v.id),
      );
      await repo.saveRegistro(
        _registro(
          id: 'oil-3',
          fecha: ahora.subtract(const Duration(days: 10)),
          km: 32000,
          items: [_aceiteMotor()],
        ).copyWith(vehiculoId: v.id),
      );

      final container = ProviderContainer(overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        databaseProvider.overrideWithValue(db),
      ]);
      addTearDown(container.dispose);

      await container.read(kmPorDiaProvider(v.id).future);
      await container.read(registrosProvider(v.id).future);
      await container.read(lecturasProvider(v.id).future);

      final ritmo = container.read(ritmoUsoProvider(v.id)).value;
      expect(ritmo, isNotNull);
      expect(ritmo!.fuente, 'aceite');
      expect(ritmo.segmentos, 2);
      expect(ritmo.kmPorDia, closeTo(40.0, 0.5));
    });
  });

  group('Widgets: tarjeta Tu uso y chip en garaje', () {
    testWidgets('Tarjeta Tu uso muestra proyección con ritmo por aceite y estado guía sin ritmo',
        (tester) async {
      final v = _vehiculoPrueba();
      final ahora = DateTime.now();
      final plan = PlanMantenimiento(
        id: 'p-uso',
        vehiculoId: v.id,
        version: 1,
        fechaGeneracion: ahora,
        items: [
          ItemMantenimiento(
            id: 'oil-item',
            categoria: CategoriaMantenimiento.motor,
            descripcion: 'Cambio de aceite de motor y filtro',
            componenteAplica: TipoComponente.motor,
            intervaloKm: 10000,
            intervaloMeses: 12,
            ultimaVezKm: 30000,
            ultimaVezFecha: ahora.subtract(const Duration(days: 50)),
          ),
          ItemMantenimiento(
            id: 'frenos-item',
            categoria: CategoriaMantenimiento.frenos,
            descripcion: 'Líquido de frenos',
            componenteAplica: TipoComponente.frenos,
            intervaloKm: 20000,
            intervaloMeses: 24,
            ultimaVezKm: 20000,
            ultimaVezFecha: ahora.subtract(const Duration(days: 300)),
          ),
        ],
      );

      // Con ritmo calibrado por 3 cambios de aceite (~40 km/día)
      await tester.pumpWidget(ProviderScope(
        overrides: [
          analiticaVehiculoProvider(v.id).overrideWith(
            (ref) => Future.value(
              AnaliticaVehiculo.calcular(
                vehiculo: v,
                plan: plan,
                registros: const [],
                kmPorDia: 40.0,
              ),
            ),
          ),
          obligacionesProvider(v.id).overrideWith((ref) => Future.value([])),
          ritmoUsoProvider(v.id).overrideWithValue(
            const AsyncValue.data(
              RitmoUso(kmPorDia: 40.0, fuente: 'aceite', segmentos: 2),
            ),
          ),
        ],
        child: MaterialApp(
          theme: buildCarMainTheme(Brightness.light),
          home: Scaffold(
            body: SingleChildScrollView(
              child: DetalleResumenTab(
                vehiculo: v,
                planEvaluadoAsync: AsyncValue.data(
                  PlanEvaluado(
                    plan: plan,
                    resumen: ResumenPlan.de(plan, v.kilometrajeActual, v.tipoUso,
                        kmPorDia: 40.0, ahora: ahora),
                    itemsOrdenados: const [],
                  ),
                ),
                onVerPlan: () {},
                onRegistrarItem: (_) {},
              ),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.text('Tu uso'), findsOneWidget);
      expect(find.text('~40 km/día'), findsOneWidget);
      expect(
        find.text('Calculado con tus últimos 3 cambios de aceite'),
        findsOneWidget,
      );
      expect(find.textContaining('Próximo cambio de aceite:'), findsOneWidget);
      expect(find.textContaining('40.000 km'), findsOneWidget);
      expect(find.textContaining('Después: Líquido de frenos'), findsOneWidget);

      // Sin ritmo -> estado guía
      await tester.pumpWidget(ProviderScope(
        overrides: [
          analiticaVehiculoProvider(v.id).overrideWith(
            (ref) => Future.value(
              AnaliticaVehiculo.calcular(
                vehiculo: v,
                plan: plan,
                registros: const [],
                kmPorDia: null,
              ),
            ),
          ),
          obligacionesProvider(v.id).overrideWith((ref) => Future.value([])),
          ritmoUsoProvider(v.id).overrideWithValue(const AsyncValue.data(null)),
        ],
        child: MaterialApp(
          theme: buildCarMainTheme(Brightness.light),
          home: Scaffold(
            body: SingleChildScrollView(
              child: DetalleResumenTab(
                vehiculo: v,
                planEvaluadoAsync: AsyncValue.data(
                  PlanEvaluado(
                    plan: plan,
                    resumen: ResumenPlan.de(plan, v.kilometrajeActual, v.tipoUso,
                        ahora: ahora),
                    itemsOrdenados: const [],
                  ),
                ),
                onVerPlan: () {},
                onRegistrarItem: (_) {},
              ),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Actualiza tu kilometraje o registra tus cambios de aceite para predecir fechas.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('GarajeSidebar muestra chip "próx. servicio ~..." cuando hay proyección',
        (tester) async {
      final v = _vehiculoPrueba();
      final ahora = DateTime.now();
      final plan = PlanMantenimiento(
        id: 'p-gar',
        vehiculoId: v.id,
        version: 1,
        fechaGeneracion: ahora,
        items: [
          ItemMantenimiento(
            id: 'oil',
            categoria: CategoriaMantenimiento.motor,
            descripcion: 'Aceite motor',
            componenteAplica: TipoComponente.motor,
            intervaloKm: 10000,
            intervaloMeses: 12,
            ultimaVezKm: 30000,
            ultimaVezFecha: ahora.subtract(const Duration(days: 50)),
          ),
        ],
      );

      await tester.pumpWidget(ProviderScope(
        overrides: [
          vehiculosProvider.overrideWith((ref) => Future.value([v])),
          planProvider(v.id).overrideWith((ref) => Future.value(plan)),
          ritmoUsoProvider(v.id).overrideWithValue(
            const AsyncValue.data(
              RitmoUso(kmPorDia: 40.0, fuente: 'aceite', segmentos: 2),
            ),
          ),
          propuestasPendientesProvider(v.id)
              .overrideWith((ref) => Future.value([])),
        ],
        child: MaterialApp(
          theme: buildCarMainTheme(Brightness.light),
          home: Scaffold(
            body: GarajeSidebar(
              vehiculoActivoId: v.id,
              onSeleccionarVehiculo: (_) {},
              onCrearVehiculo: () {},
              onEditarVehiculo: (_) {},
              onActualizarKm: (_) {},
              onEliminarVehiculo: (_) {},
              onAbrirPlanes: () {},
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.textContaining('próx. servicio ~'), findsOneWidget);
    });
  });
}
