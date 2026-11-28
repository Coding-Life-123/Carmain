import 'package:car_main/data/vehiculo_repository.dart';
import 'package:car_main/database/database.dart';
import 'package:car_main/models/componente.dart';
import 'package:car_main/models/enums.dart';
import 'package:car_main/models/plan_mantenimiento.dart';
import 'package:car_main/models/propuesta_mecanico.dart';
import 'package:car_main/models/registro_mantenimiento.dart';
import 'package:car_main/models/vehiculo.dart';
import 'package:car_main/providers/providers.dart';
import 'package:car_main/services/api_client.dart';
import 'package:car_main/utils/analitica_vehiculo.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Tests CRUD del repositorio contra una base de datos en memoria.
void main() {
  late AppDatabase db;
  late VehiculoRepository repo;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repo = VehiculoRepository(db);
  });

  tearDown(() async {
    await db.close();
  });

  test('saveVehiculo es upsert: actualizar no duplica filas', () async {
    final v = _vehiculo();
    await repo.saveVehiculo(v);

    final actualizado =
        v.copyWith(kilometrajeActual: 150000, modelo: 'Supra RZ');
    await repo.saveVehiculo(actualizado);

    final todos = await repo.getAllVehiculos();
    expect(todos, hasLength(1));
    expect(todos.first.id, v.id); // mismo vehículo, no uno nuevo
    expect(todos.first.modelo, 'Supra RZ');
    expect(todos.first.kilometrajeActual, 150000);
    // Los campos anidados (motor) también se persisten completos.
    expect(todos.first.motor.codigo, '2JZ-GTE');
    expect(todos.first.motor.aspiracion, 'Twin-Turbo');
  });

  test('deleteVehiculo elimina en cascade plan, registros y sesiones',
      () async {
    final v = _vehiculo();
    await repo.saveVehiculo(v);
    await repo.savePlan(_plan(v.id));
    await repo.saveRegistro(_registro(v.id));
    await db.into(db.sesionesMecanico).insert(SesionesMecanicoCompanion(
          id: Value('ses-test'),
          vehiculoId: Value(v.id),
          duenoDeviceId: Value('dev-1'),
          expiresAt: Value(DateTime(2026, 12, 31)),
        ));

    await repo.deleteVehiculo(v.id);

    expect(await repo.getVehiculo(v.id), isNull);
    expect(await repo.getPlan(v.id), isNull);
    expect(await repo.getRegistros(v.id), isEmpty);
    expect(await db.sesionesMecanico.all().get(), isEmpty);
    expect(await repo.getAllVehiculos(), isEmpty);
  });

  test('deleteVehiculo de un id inexistente no lanza error', () async {
    await repo.deleteVehiculo('no-existe');
    expect(await repo.getAllVehiculos(), isEmpty);
  });

  test(
      'replacePlan reemplaza el plan anterior — no quedan dos filas por vehículo',
      () async {
    final v = _vehiculo();
    await repo.saveVehiculo(v);
    await repo.savePlan(_plan(v.id));

    // Editar la configuración técnica regenera el plan con id NUEVO.
    // Antes del fix: savePlan dejaba dos filas con el mismo vehiculoId y
    // getPlan (getSingleOrNull) lanzaba StateError para siempre.
    final regenerado = _plan(v.id, id: 'plan-regenerado');
    await repo.replacePlan(regenerado);

    final plan = await repo.getPlan(v.id);
    expect(plan!.id, 'plan-regenerado');
    expect(await db.planesMantenimiento.all().get(), hasLength(1));
  });

  test('replacePlan sin plan previo inserta (flujo de creación)', () async {
    final v = _vehiculo();
    await repo.saveVehiculo(v);

    await repo.replacePlan(_plan(v.id));

    expect((await repo.getPlan(v.id))!.id, 'plan-test');
    expect(await db.planesMantenimiento.all().get(), hasLength(1));
  });

  test('deleteVehiculo no toca otros vehículos ni sus planes', () async {
    final v1 = _vehiculo();
    final v2 = _vehiculo(id: 'v-otro', codigoMotor: '1JZ-GTE');
    await repo.saveVehiculo(v1);
    await repo.saveVehiculo(v2);
    await repo.savePlan(_plan(v1.id));
    await repo.savePlan(_plan(v2.id, id: 'plan-otro'));

    await repo.deleteVehiculo(v1.id);

    expect(await repo.getVehiculo(v2.id), isNotNull);
    expect((await repo.getPlan(v2.id))!.id, 'plan-otro');
    expect(await repo.getPlan(v1.id), isNull);
  });

  group('saveRegistro lógica de negocio y matching exacto', () {
    test('matching exacto por itemId: cambiar aceite no pisa bujías', () async {
      final v = _vehiculo().copyWith(kilometrajeActual: 60000);
      await repo.saveVehiculo(v);

      const itemAceite = ItemMantenimiento(
        id: 'item-aceite',
        categoria: CategoriaMantenimiento.motor,
        descripcion: 'Cambio de aceite sintético',
        componenteAplica: TipoComponente.motor,
        intervaloKm: 10000,
        ultimaVezKm: 50000,
      );
      const itemBujias = ItemMantenimiento(
        id: 'item-bujias',
        categoria: CategoriaMantenimiento.motor,
        descripcion: 'Bujías de iridio',
        componenteAplica: TipoComponente.motor,
        intervaloKm: 40000,
        ultimaVezKm: 40000,
      );

      final plan = PlanMantenimiento(
        id: 'plan-multi',
        vehiculoId: v.id,
        version: 1,
        fechaGeneracion: DateTime(2026, 1, 1),
        items: const [itemAceite, itemBujias],
      );
      await repo.savePlan(plan);

      // Registrar mantenimiento SOLO de aceite a los 60.000 km
      final registro = RegistroMantenimiento(
        id: 'reg-solo-aceite',
        vehiculoId: v.id,
        fecha: DateTime(2026, 3, 20),
        kilometraje: 60000,
        itemsRealizados: const [
          ItemRealizado(
            itemId: 'item-aceite',
            categoria: CategoriaMantenimiento.motor,
            descripcion: 'Cambio de aceite sintético',
            componenteAplica: TipoComponente.motor,
          ),
        ],
      );
      await repo.saveRegistro(registro);

      final planActualizado = await repo.getPlan(v.id);
      expect(planActualizado, isNotNull);

      final aceiteActual =
          planActualizado!.items.firstWhere((i) => i.id == 'item-aceite');
      final bujiasActual =
          planActualizado.items.firstWhere((i) => i.id == 'item-bujias');

      // Aceite se actualizó al nuevo km
      expect(aceiteActual.ultimaVezKm, 60000);
      expect(aceiteActual.ultimaVezFecha, DateTime(2026, 3, 20));

      // Bujías permaneció INTACTO en 40.000 km (no se reinició)
      expect(bujiasActual.ultimaVezKm, 40000);
    });

    test('sincroniza odómetro si el registro tiene mayor km que el vehículo',
        () async {
      final v = _vehiculo().copyWith(kilometrajeActual: 50000);
      await repo.saveVehiculo(v);
      await repo.savePlan(_plan(v.id));

      final registro = RegistroMantenimiento(
        id: 'reg-nuevo-km',
        vehiculoId: v.id,
        fecha: DateTime(2026, 3, 25),
        kilometraje: 58000, // 58.000 > 50.000
        itemsRealizados: const [
          ItemRealizado(
            categoria: CategoriaMantenimiento.motor,
            descripcion: 'Cambio de aceite',
            componenteAplica: TipoComponente.motor,
          ),
        ],
      );
      await repo.saveRegistro(registro);

      final vehiculoActualizado = await repo.getVehiculo(v.id);
      expect(vehiculoActualizado!.kilometrajeActual, 58000);
    });

    test('registro histórico no degrada el odómetro ni pisa ultimaVezKm más reciente',
        () async {
      final v = _vehiculo().copyWith(kilometrajeActual: 100000);
      await repo.saveVehiculo(v);

      final plan = PlanMantenimiento(
        id: 'plan-hist',
        vehiculoId: v.id,
        version: 1,
        fechaGeneracion: DateTime(2026, 1, 1),
        items: [
          ItemMantenimiento(
            id: 'item-aceite',
            categoria: CategoriaMantenimiento.motor,
            descripcion: 'Cambio de aceite',
            componenteAplica: TipoComponente.motor,
            intervaloKm: 10000,
            ultimaVezKm: 98000,
            ultimaVezFecha: DateTime(2026, 3, 1),
          ),
        ],
      );
      await repo.savePlan(plan);

      // Registrar una factura vieja encontrada a los 80.000 km
      final registroHistorico = RegistroMantenimiento(
        id: 'reg-historico',
        vehiculoId: v.id,
        fecha: DateTime(2025, 8, 1),
        kilometraje: 80000,
        itemsRealizados: const [
          ItemRealizado(
            itemId: 'item-aceite',
            categoria: CategoriaMantenimiento.motor,
            descripcion: 'Cambio de aceite',
            componenteAplica: TipoComponente.motor,
          ),
        ],
      );
      await repo.saveRegistro(registroHistorico);

      // El odómetro del vehículo no bajó a 80.000
      final vehiculoActual = await repo.getVehiculo(v.id);
      expect(vehiculoActual!.kilometrajeActual, 100000);

      // El ítem del plan no retrocedió de 98.000 a 80.000
      final planActual = await repo.getPlan(v.id);
      final itemAceite = planActual!.items.first;
      expect(itemAceite.ultimaVezKm, 98000);
      expect(itemAceite.ultimaVezFecha, DateTime(2026, 3, 1));

      // Pero el registro sí se guardó en el historial
      final registros = await repo.getRegistros(v.id);
      expect(registros.any((r) => r.id == 'reg-historico'), isTrue);
    });
  });

  group('migrarProgresoPlan en swaps de componentes', () {
    test('swap de motor reinicia items de motor pero conserva frenos y chasis', () {
      final vViejo = _vehiculo(codigoMotor: '2JZ-GTE');
      final vNuevo = _vehiculo(codigoMotor: 'LS3'); // Swap de motor

      final planViejo = PlanMantenimiento(
        id: 'plan-v1',
        vehiculoId: vViejo.id,
        version: 1,
        fechaGeneracion: DateTime(2026, 1, 1),
        items: [
          ItemMantenimiento(
            id: 'item-aceite',
            categoria: CategoriaMantenimiento.motor,
            descripcion: 'Aceite de motor',
            componenteAplica: TipoComponente.motor,
            intervaloKm: 10000,
            ultimaVezKm: 50000,
            ultimaVezFecha: DateTime(2026, 2, 1),
          ),
          ItemMantenimiento(
            id: 'item-frenos',
            categoria: CategoriaMantenimiento.frenos,
            descripcion: 'Líquido de frenos',
            componenteAplica: TipoComponente.frenos,
            intervaloKm: 30000,
            ultimaVezKm: 45000,
            ultimaVezFecha: DateTime(2026, 1, 15),
          ),
        ],
      );

      final planNuevo = PlanMantenimiento(
        id: 'plan-v2',
        vehiculoId: vNuevo.id,
        version: 2,
        fechaGeneracion: DateTime(2026, 3, 1),
        items: const [
          ItemMantenimiento(
            id: 'item-aceite',
            categoria: CategoriaMantenimiento.motor,
            descripcion: 'Aceite de motor',
            componenteAplica: TipoComponente.motor,
            intervaloKm: 8000,
          ),
          ItemMantenimiento(
            id: 'item-frenos',
            categoria: CategoriaMantenimiento.frenos,
            descripcion: 'Líquido de frenos',
            componenteAplica: TipoComponente.frenos,
            intervaloKm: 30000,
          ),
        ],
      );

      final migrado = repo.migrarProgresoPlan(
        planViejo,
        planNuevo,
        vehiculoAnterior: vViejo,
        vehiculoNuevo: vNuevo,
      );

      final aceiteMigrado =
          migrado.items.firstWhere((i) => i.id == 'item-aceite');
      final frenosMigrado =
          migrado.items.firstWhere((i) => i.id == 'item-frenos');

      // Motor cambió: aceite debe estar limpio para el nuevo motor
      expect(aceiteMigrado.ultimaVezKm, isNull);

      // Frenos no cambiaron: conserva el historial acumulado
      expect(frenosMigrado.ultimaVezKm, 45000);
      expect(frenosMigrado.ultimaVezFecha, DateTime(2026, 1, 15));
    });
  });

  group('crearVehiculoProvider inicializacion baseline al día vs pendiente', () {
    test('inicializarAlDia: true marca items al kilometraje actual y fecha hoy',
        () async {
      final container = ProviderContainer(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          apiClientProvider.overrideWithValue(_ApiClientTestFake()),
        ],
      );
      addTearDown(container.dispose);

      final v = _vehiculo(id: 'v-al-dia').copyWith(kilometrajeActual: 75000);
      await container.read(crearVehiculoProvider((v, true)).future);

      final plan = await repo.getPlan(v.id);
      expect(plan, isNotNull);
      expect(plan!.items, isNotEmpty);
      for (final item in plan.items) {
        expect(item.ultimaVezKm, 75000);
        expect(item.ultimaVezFecha, isNotNull);
      }
    });

    test(
        'inicializarAlDia: false deja items pendientes para inspección etapa cero',
        () async {
      final container = ProviderContainer(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          apiClientProvider.overrideWithValue(_ApiClientTestFake()),
        ],
      );
      addTearDown(container.dispose);

      final v =
          _vehiculo(id: 'v-desconozco').copyWith(kilometrajeActual: 75000);
      await container.read(crearVehiculoProvider((v, false)).future);

      final plan = await repo.getPlan(v.id);
      expect(plan, isNotNull);
      expect(plan!.items, isNotEmpty);
      for (final item in plan.items) {
        expect(item.ultimaVezKm, isNull);
        expect(item.ultimaVezFecha, isNull);
      }
    });

    test('fast-path: salta llamada al backend cuando conexionServidorProvider es false',
        () async {
      var intentoLlamarAlBackend = false;
      final container = ProviderContainer(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          conexionServidorProvider.overrideWith((ref) => false),
          apiClientProvider.overrideWithValue(_ApiClientLlamadaDetector(() {
            intentoLlamarAlBackend = true;
          })),
        ],
      );
      addTearDown(container.dispose);

      final v = _vehiculo(id: 'v-fast-path').copyWith(kilometrajeActual: 30000);
      await container.read(crearVehiculoProvider((v, true)).future);

      expect(intentoLlamarAlBackend, isFalse,
          reason: 'No debe llamar a la red si el servidor ya está reportado offline');
      final plan = await repo.getPlan(v.id);
      expect(plan, isNotNull);
      expect(plan!.items, isNotEmpty);
    });
  });

  group('LecturasKilometraje y calcularKmPorDia (Etapa 3)', () {
    test('saveVehiculo registra lectura inicial si kilometrajeActual > 0',
        () async {
      final v = _vehiculo(id: 'v-lectura').copyWith(kilometrajeActual: 50000);
      await repo.saveVehiculo(v);

      final lecturas = await repo.getLecturasKilometraje(v.id);
      expect(lecturas, hasLength(1));
      expect(lecturas.first.kilometraje, 50000);
      expect(lecturas.first.fuente, 'creacion');
    });

    test('updateKilometraje añade lectura con fuente odometro', () async {
      final v = _vehiculo(id: 'v-upd').copyWith(kilometrajeActual: 50000);
      await repo.saveVehiculo(v);

      await repo.updateKilometraje(v.id, 51000);

      final lecturas = await repo.getLecturasKilometraje(v.id);
      expect(lecturas, hasLength(2));
      expect(lecturas[1].kilometraje, 51000);
      expect(lecturas[1].fuente, 'odometro');
    });

    test('calcularKmPorDia calcula la tasa diaria exacta con lecturas separadas',
        () async {
      final v = _vehiculo(id: 'v-ritmo').copyWith(kilometrajeActual: 0);
      await repo.saveVehiculo(v);

      final baseFecha = DateTime(2026, 1, 1, 10, 0);
      final diezDiasDespues = DateTime(2026, 1, 11, 10, 0);

      await repo.registrarLecturaKilometraje(
        vehiculoId: v.id,
        kilometraje: 100000,
        fecha: baseFecha,
        fuente: 'creacion',
      );
      await repo.registrarLecturaKilometraje(
        vehiculoId: v.id,
        kilometraje: 100500, // 500 km en 10 días = 50 km/día
        fecha: diezDiasDespues,
        fuente: 'odometro',
      );

      final kmDia = await repo.calcularKmPorDia(v.id, ahora: diezDiasDespues);
      expect(kmDia, 50.0);
    });

    test('calcularKmPorDia devuelve null si lecturas tienen menos de 24 horas',
        () async {
      final v = _vehiculo(id: 'v-horas').copyWith(kilometrajeActual: 0);
      await repo.saveVehiculo(v);

      final t1 = DateTime(2026, 1, 1, 10, 0);
      final t2 = DateTime(2026, 1, 1, 18, 0); // 8 horas

      await repo.registrarLecturaKilometraje(
        vehiculoId: v.id,
        kilometraje: 100000,
        fecha: t1,
      );
      await repo.registrarLecturaKilometraje(
        vehiculoId: v.id,
        kilometraje: 100200,
        fecha: t2,
      );

      final kmDia = await repo.calcularKmPorDia(v.id, ahora: t2);
      expect(kmDia, isNull);
    });
  });

  group('Vencimiento Predictivo por Ritmo y Umbrales 35d y 15d (Etapa 3)', () {
    test('diasEstimadosPorRitmo proyecta días según km restantes y km/día', () {
      const item = ItemMantenimiento(
        id: 'aceite',
        categoria: CategoriaMantenimiento.motor,
        descripcion: 'Aceite de motor',
        componenteAplica: TipoComponente.motor,
        intervaloKm: 10000,
        ultimaVezKm: 0,
      );

      // A 9.400 km faltan 600 km. Con ritmo de 50 km/día: ceil(600 / 50) = 12 días
      final dias = item.diasEstimadosPorRitmo(9400, TipoUso.normal, 50.0);
      expect(dias, 12);
    });

    test('diasRestantesEfectivos toma el menor entre meses calendario y ritmo', () {
      final item = ItemMantenimiento(
        id: 'aceite',
        categoria: CategoriaMantenimiento.motor,
        descripcion: 'Aceite de motor',
        componenteAplica: TipoComponente.motor,
        intervaloKm: 10000,
        intervaloMeses: 12,
        ultimaVezKm: 0,
        ultimaVezFecha: DateTime(2026, 1, 1),
      );

      // Ahora es 1 de febrero (pasó 1 mes, quedan ~334 días por calendario).
      // Por kilometraje faltan 600 km y conduce 50 km/día (12 días por ritmo).
      final ahora = DateTime(2026, 2, 1);
      final efectivos = item.diasRestantesEfectivos(
        9400,
        TipoUso.normal,
        kmPorDia: 50.0,
        ahora: ahora,
      );
      expect(efectivos, 12); // Gana el desgaste diario de 12 días
    });

    test('estado pasa a proximo por ritmo <= 35 dias y alerta urgente a <= 15 dias',
        () {
      const item = ItemMantenimiento(
        id: 'filtro',
        categoria: CategoriaMantenimiento.motor,
        descripcion: 'Filtro de aire',
        componenteAplica: TipoComponente.motor,
        intervaloKm: 20000,
        ultimaVezKm: 0,
      );

      // 1. Faltan 1.500 km (> umbral directo de 1000 km), pero a 50 km/día faltan 30 días (<= 35)
      final stProximo = item.estado(18500, TipoUso.normal, kmPorDia: 50.0);
      expect(stProximo, EstadoItem.proximo);

      // 2. Faltan 600 km. A 50 km/día faltan 12 días (<= 15 días)
      final esUrgente =
          item.esRecordatorioUrgente(19400, TipoUso.normal, kmPorDia: 50.0);
      expect(esUrgente, isTrue);
    });
  });

  group('Niveles de Verificación del Historial (Etapa 4)', () {
    test('clasifica Nivel 1 (declarado), Nivel 2 (evidencia) y Nivel 3 (taller)', () {
      final reg1 = _registro('v-1'); // Sin fotos ni sesion taller
      expect(reg1.nivelVerificacion, NivelVerificacionHistorial.declarado);

      final reg2 = _registro('v-1').copyWith(evidencia: ['foto_factura.jpg']);
      expect(reg2.nivelVerificacion, NivelVerificacionHistorial.conEvidencia);

      final reg3 = _registro('v-1').copyWith(sesionTallerId: 'A7F9K2');
      expect(reg3.nivelVerificacion, NivelVerificacionHistorial.selladoTaller);
    });
  });

  group('AnaliticaVehiculo y Presupuesto Estimado (Etapa 4)', () {
    test('calcula costo por km, presupuesto y porcentaje verificado', () {
      final v = _vehiculo(id: 'v-analitica').copyWith(kilometrajeActual: 105000);
      final plan = PlanMantenimiento(
        id: 'p-1',
        vehiculoId: 'v-analitica',
        version: 1,
        fechaGeneracion: DateTime(2025, 1, 1),
        items: const [
          ItemMantenimiento(
            id: 'aceite',
            categoria: CategoriaMantenimiento.motor,
            descripcion: 'Aceite 5W-30',
            componenteAplica: TipoComponente.motor,
            intervaloKm: 10000,
            ultimaVezKm: 95000, // a 105000 está vencido
          ),
        ],
      );

      final registros = [
        RegistroMantenimiento(
          id: 'r-1',
          vehiculoId: 'v-analitica',
          fecha: DateTime(2025, 1, 1),
          kilometraje: 95000,
          costo: 60.0,
          sesionTallerId: 'SES-01',
          itemsRealizados: const [
            ItemRealizado(
              itemId: 'aceite',
              categoria: CategoriaMantenimiento.motor,
              descripcion: 'Aceite 5W-30',
              componenteAplica: TipoComponente.motor,
            ),
          ],
        ),
        RegistroMantenimiento(
          id: 'r-2',
          vehiculoId: 'v-analitica',
          fecha: DateTime(2025, 6, 1),
          kilometraje: 100000,
          costo: 40.0,
          evidencia: const ['recibo.jpg'],
          itemsRealizados: const [
            ItemRealizado(
              categoria: CategoriaMantenimiento.frenos,
              descripcion: 'Pastillas de freno',
              componenteAplica: TipoComponente.frenos,
            ),
          ],
        ),
      ];

      final res = AnaliticaVehiculo.calcular(
        vehiculo: v,
        plan: plan,
        registros: registros,
      );

      expect(res.costoTotal, 100.0);
      expect(res.registrosSelladosTaller, 1);
      expect(res.registrosConEvidencia, 1);
      expect(res.porcentajeHistorialVerificado, 100.0);
      expect(res.itemsVencidosOProximos, 1);
      // El aceite vencido costó $60 en r-1 -> presupuesto próximo estimado = $60
      expect(res.presupuestoProximoServicio, 60.0);
      // Delta km = 105000 - 95000 = 10000 km -> $100 / 10000 = $0.01 / km
      expect(res.costoPorKm, 0.01);
      // Costo anual proyectado con costoPorKm = 0.01 y 12.000 km/año = 120.0
      expect(res.costoAnualEstimado, 120.0);
      expect(res.esEstimadoSegunUso, isFalse);
    });

    test('calcula costo anual estimado segun segmento y perfil de vehiculo (F-450 vs Spark vs Hilux)', () {
      // 1. Ford F-450 Super Duty 2026 (Heavy Duty Comercial) en severo
      final f450 = Vehiculo(
        id: 'f-450-2026',
        propietarioId: 'local',
        marca: 'Ford',
        modelo: 'F-450 Super Duty',
        anio: 2026,
        drivetrain: Drivetrain.fourWd,
        tipoUso: TipoUso.severo,
        motor: const Motor(
          codigo: 'PowerStroke-6.7',
          tipoCombustible: TipoCombustible.diesel,
          cilindrada: 6.7,
          cilindros: 8,
          aspiracion: 'Turbo',
        ),
        transmision: const Transmision(
          codigo: 'TorqShift-10',
          tipo: TipoTransmision.automatica,
          marchas: 10,
        ),
      );
      final resF450 = AnaliticaVehiculo.calcular(
        vehiculo: f450,
        plan: null,
        registros: const [],
      );
      expect(resF450.segmentoVehiculo, SegmentoVehiculo.pesadoHeavyDuty);
      expect(resF450.costoAnualEstimado, 14500000.0);
      expect(resF450.esEstimadoSegunUso, isTrue);
      expect(resF450.explicacionCostoAnual, contains('estimado'));
      expect(resF450.explicacionCostoAnual, isNot(contains('Heavy Duty')));
      expect(resF450.explicacionCostoAnual, contains('severo'));

      // 2. Ford F-450 en uso normal
      final resF450Normal = AnaliticaVehiculo.calcular(
        vehiculo: f450.copyWith(tipoUso: TipoUso.normal),
        plan: null,
        registros: const [],
      );
      expect(resF450Normal.costoAnualEstimado, 9500000.0);
      expect(resF450Normal.explicacionCostoAnual, contains('normal'));

      // 3. Chevrolet Spark GT (Compacto urbano)
      final spark = Vehiculo(
        id: 'spark-gt',
        propietarioId: 'local',
        marca: 'Chevrolet',
        modelo: 'Spark GT',
        anio: 2018,
        drivetrain: Drivetrain.fwd,
        tipoUso: TipoUso.normal,
        motor: const Motor(
          codigo: 'B12D',
          tipoCombustible: TipoCombustible.gasolina,
          cilindrada: 1.2,
          cilindros: 4,
        ),
        transmision: const Transmision(
          codigo: 'M5',
          tipo: TipoTransmision.manual,
          marchas: 5,
        ),
      );
      final resSpark = AnaliticaVehiculo.calcular(
        vehiculo: spark,
        plan: null,
        registros: const [],
      );
      expect(resSpark.segmentoVehiculo, SegmentoVehiculo.compactoEconomico);
      expect(resSpark.costoAnualEstimado, 1300000.0);

      // 4. Toyota Hilux 4x4 (Pick-up / Camioneta 4x4)
      final hilux = Vehiculo(
        id: 'hilux-2022',
        propietarioId: 'local',
        marca: 'Toyota',
        modelo: 'Hilux',
        anio: 2022,
        drivetrain: Drivetrain.fourWd,
        tipoUso: TipoUso.normal,
        motor: const Motor(
          codigo: '1GD-FTV',
          tipoCombustible: TipoCombustible.diesel,
          cilindrada: 2.8,
          cilindros: 4,
          aspiracion: 'Turbo',
        ),
        transmision: const Transmision(
          codigo: 'A6',
          tipo: TipoTransmision.automatica,
          marchas: 6,
        ),
      );
      final resHilux = AnaliticaVehiculo.calcular(
        vehiculo: hilux,
        plan: null,
        registros: const [],
      );
      expect(resHilux.segmentoVehiculo, SegmentoVehiculo.pickup4x4Grande);
      expect(resHilux.costoAnualEstimado, 4600000.0);

      // 5. Toyota Supra 3.0 Twin-Turbo (Gama Alta / Premium Deportivo)
      final resSupra = AnaliticaVehiculo.calcular(
        vehiculo: _vehiculo(id: 'supra-test'),
        plan: null,
        registros: const [],
      );
      expect(resSupra.segmentoVehiculo, SegmentoVehiculo.premiumDeportivo);
      expect(resSupra.costoAnualEstimado, 5800000.0);
    });
  });
  group('aceptarPropuesta e integracion de items adicionales al plan permanente', () {
    test('aceptarPropuesta basica actualiza odometro, estado y recalcula progreso',
        () async {
      final v = _vehiculo(id: 'v-prop-1').copyWith(kilometrajeActual: 50000);
      await repo.saveVehiculo(v);
      final p = _plan(v.id);
      await repo.savePlan(p);

      final propuesta = PropuestaMecanicoModel(
        id: 'prop-1',
        sesionId: 'ses-1',
        vehiculoId: v.id,
        creadaEn: DateTime(2026, 3, 20),
        recibidaEn: DateTime(2026, 3, 20),
        kilometraje: 52000,
        fecha: '2026-03-20',
        taller: 'Taller Especializado',
        mecanicoNombre: 'Carlos',
        itemsRealizados: const [
          PropuestaItemModel(
            itemId: 'item-1',
            categoria: CategoriaMantenimiento.motor,
            componenteAplica: TipoComponente.motor,
            descripcion: 'Cambio de aceite',
          ),
        ],
      );

      await repo.savePropuestaRecibida(propuesta);
      await repo.aceptarPropuesta(propuesta);

      // 1. Odómetro del vehículo actualizado
      final vActualizado = await repo.getVehiculo(v.id);
      expect(vActualizado!.kilometrajeActual, 52000);

      // 2. Estado de la propuesta marcado como aceptada
      final pendientes = await repo.getPropuestasPendientes(v.id);
      expect(pendientes, isEmpty);

      // 3. Plan recalculado con el nuevo kilometraje de última vez
      final planActualizado = await repo.getPlan(v.id);
      final itemAceite = planActualizado!.items.firstWhere((i) => i.id == 'item-1');
      expect(itemAceite.ultimaVezKm, 52000);
      expect(itemAceite.ultimaVezFecha, DateTime(2026, 3, 20));
    });

    test(
        'incorporar item adicional agrega al plan con fuente taller y actualiza progreso',
        () async {
      final v = _vehiculo(id: 'v-prop-2').copyWith(kilometrajeActual: 60000);
      await repo.saveVehiculo(v);
      final p = _plan(v.id);
      await repo.savePlan(p);

      const nuevoItemId = 'item-frenos-dot4';
      final itemAdicionalPlan = ItemMantenimiento(
        id: nuevoItemId,
        categoria: CategoriaMantenimiento.frenos,
        descripcion: 'Cambio de líquido de frenos DOT 4',
        componenteAplica: TipoComponente.frenos,
        intervaloKm: 20000,
        intervaloMeses: 24,
        fuente: FuentePlan.taller,
        confianza: NivelConfianza.alta,
      );

      final propuesta = PropuestaMecanicoModel(
        id: 'prop-2',
        sesionId: 'ses-2',
        vehiculoId: v.id,
        creadaEn: DateTime(2026, 4, 10),
        recibidaEn: DateTime(2026, 4, 10),
        kilometraje: 65000,
        fecha: '2026-04-10',
        taller: 'Frenos y Más',
        itemsRealizados: const [
          PropuestaItemModel(
            itemId: 'item-1',
            categoria: CategoriaMantenimiento.motor,
            componenteAplica: TipoComponente.motor,
            descripcion: 'Cambio de aceite',
          ),
          PropuestaItemModel(
            itemId: null,
            categoria: CategoriaMantenimiento.frenos,
            componenteAplica: TipoComponente.frenos,
            descripcion: 'Cambio de líquido de frenos DOT 4',
          ),
        ],
      );

      await repo.savePropuestaRecibida(propuesta);
      await repo.aceptarPropuesta(
        propuesta,
        itemsAIncorporar: [itemAdicionalPlan],
      );

      // 1. El plan ahora tiene 2 ítems (el original + el incorporado)
      final planActualizado = await repo.getPlan(v.id);
      expect(planActualizado, isNotNull);
      expect(planActualizado!.items.length, 2);

      // 2. El nuevo ítem está en el plan permanente con fuente taller y confianza alta
      final itemFrenos =
          planActualizado.items.firstWhere((i) => i.id == nuevoItemId);
      expect(itemFrenos.categoria, CategoriaMantenimiento.frenos);
      expect(itemFrenos.intervaloKm, 20000);
      expect(itemFrenos.intervaloMeses, 24);
      expect(itemFrenos.fuente, FuentePlan.taller);
      expect(itemFrenos.confianza, NivelConfianza.alta);

      // 3. Progreso recalculado a 65.000 km y fecha 2026-04-10
      expect(itemFrenos.ultimaVezKm, 65000);
      expect(itemFrenos.ultimaVezFecha, DateTime(2026, 4, 10));

      // 4. El registro guardado en la base de datos vinculó el nuevo itemId
      final registros = await repo.getRegistros(v.id);
      expect(registros, isNotEmpty);
      final reg = registros.first;
      final regItemFrenos = reg.itemsRealizados
          .firstWhere((i) => i.categoria == CategoriaMantenimiento.frenos);
      expect(regItemFrenos.itemId, nuevoItemId);
    });
  });

  test('getAllPlanesPorVehiculo carga todos los planes indexados por vehiculoId',
      () async {
    final v1 = _vehiculo(id: 'v-batch-1');
    final v2 = _vehiculo(id: 'v-batch-2');
    await repo.saveVehiculo(v1);
    await repo.saveVehiculo(v2);
    await repo.savePlan(_plan(v1.id, id: 'p-batch-1'));
    await repo.savePlan(_plan(v2.id, id: 'p-batch-2'));

    final mapa = await repo.getAllPlanesPorVehiculo();
    expect(mapa.keys, containsAll(['v-batch-1', 'v-batch-2']));
    expect(mapa['v-batch-1']?.id, 'p-batch-1');
    expect(mapa['v-batch-2']?.id, 'p-batch-2');
  });
}

// ─────────────────────────── Fixtures ───────────────────────────

Vehiculo _vehiculo({String id = 'v-test', String codigoMotor = '2JZ-GTE'}) =>
    Vehiculo(
      id: id,
      propietarioId: 'local',
      marca: 'Toyota',
      modelo: 'Supra',
      anio: 1997,
      drivetrain: Drivetrain.rwd,
      motor: Motor(
        codigo: codigoMotor,
        tipoCombustible: TipoCombustible.gasolina,
        cilindrada: 3.0,
        cilindros: 6,
        aspiracion: 'Twin-Turbo',
      ),
      transmision: const Transmision(
        codigo: 'R154',
        tipo: TipoTransmision.manual,
        marchas: 5,
      ),
    );

PlanMantenimiento _plan(String vehiculoId, {String id = 'plan-test'}) =>
    PlanMantenimiento(
      id: id,
      vehiculoId: vehiculoId,
      version: 1,
      fechaGeneracion: DateTime(2026, 1, 1),
      items: const [
        ItemMantenimiento(
          id: 'item-1',
          categoria: CategoriaMantenimiento.motor,
          descripcion: 'Cambio de aceite',
          componenteAplica: TipoComponente.motor,
          intervaloKm: 10000,
        ),
      ],
    );

RegistroMantenimiento _registro(String vehiculoId) => RegistroMantenimiento(
      id: 'reg-test',
      vehiculoId: vehiculoId,
      fecha: DateTime(2026, 3, 15),
      kilometraje: 95000,
      itemsRealizados: const [
        ItemRealizado(
          categoria: CategoriaMantenimiento.motor,
          descripcion: 'Cambio de aceite',
          componenteAplica: TipoComponente.motor,
        ),
      ],
    );

class _ApiClientTestFake extends ApiClient {
  _ApiClientTestFake() : super(baseUrl: 'http://localhost:8080');

  @override
  Future<PlanMantenimiento?> solicitarPlan(
    Vehiculo vehiculo, {
    Duration? receiveTimeout,
  }) async {
    return null;
  }
}

class _ApiClientLlamadaDetector extends ApiClient {
  final void Function() onLlamada;
  _ApiClientLlamadaDetector(this.onLlamada)
      : super(baseUrl: 'http://localhost:8080');

  @override
  Future<PlanMantenimiento?> solicitarPlan(
    Vehiculo vehiculo, {
    Duration? receiveTimeout,
  }) async {
    onLlamada();
    return null;
  }
}
