import 'dart:convert';

import 'package:car_main/database/database.dart';
import 'package:car_main/main.dart';
import 'package:car_main/models/componente.dart';
import 'package:car_main/models/enums.dart';
import 'package:car_main/models/plan_mantenimiento.dart';
import 'package:car_main/models/vehiculo.dart';
import 'package:car_main/providers/providers.dart';
import 'package:car_main/providers/sesiones_providers.dart';
import 'package:car_main/providers/suscripcion_providers.dart';
import 'package:car_main/screens/cuenta/bienvenida_auth_screen.dart';
import 'package:car_main/screens/detalle_vehiculo/detalle_vehiculo_screen.dart';
import 'package:car_main/screens/garage/garage_shell_screen.dart';
import 'package:car_main/screens/garage/garaje_sidebar.dart';
import 'package:car_main/theme/ios_theme.dart';
import 'package:car_main/widgets/ios_components.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('App renders initial shell', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    await tester.pumpWidget(ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        databaseProvider.overrideWithValue(db),
        conexionServidorProvider.overrideWith((ref) => Future.value(true)),
      ],
      child: const CarMainApp(),
    ));
    await tester.pumpAndSettle();

    expect(find.text('CarMain'), findsOneWidget);
    expect(find.byType(BienvenidaAuthScreen), findsOneWidget);
    expect(find.text('¿Olvidaste tu contraseña?'), findsOneWidget);
    expect(find.byType(GarageShellScreen), findsNothing);
  });

  testWidgets('AuthGate entra a GarageShellScreen cuando hay cuenta y token',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    final cuentaJson = jsonEncode({
      'id': 'acc-1',
      'email': 'admin@carmain.app',
      'nombre': 'Admin',
      'emailVerificado': true,
      'esAdmin': true,
      'plan': 'taller_pro',
      'ciclo': 'anual',
      'vehiculoIds': <String>[],
      'entitlements': {
        'maxVehiculos': 0,
        'maxSesionesActivas': 0,
        'maxConsultasIaMes': 999999,
        'backupNube': true,
        'reportePdf': true,
        'alertasSwapCompletas': true,
        'selloTaller': true,
      },
    });

    await tester.pumpWidget(ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        databaseProvider.overrideWithValue(db),
        conexionServidorProvider.overrideWith((ref) => Future.value(true)),
        initialAuthTokenProvider.overrideWithValue('tok-valido'),
        initialCuentaCacheProvider.overrideWithValue(cuentaJson),
      ],
      child: const CarMainApp(),
    ));
    await tester.pumpAndSettle();

    expect(find.byType(GarageShellScreen), findsOneWidget);
    expect(find.byType(BienvenidaAuthScreen), findsNothing);
  });

  testWidgets('Abre directamente el último vehículo activo con km y estado',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({'vehiculo_activo_id': 'v-2'});
    final prefs = await SharedPreferences.getInstance();

    final vehiculo1 = Vehiculo(
      id: 'v-1',
      propietarioId: 'local',
      marca: 'Toyota',
      modelo: 'Supra',
      anio: 1997,
      drivetrain: Drivetrain.rwd,
      motor: const Motor(
        codigo: '2JZ-GTE',
        tipoCombustible: TipoCombustible.gasolina,
      ),
      transmision: const Transmision(
        codigo: 'V160',
        tipo: TipoTransmision.manual,
      ),
      kilometrajeActual: 125000,
    );

    final vehiculo2 = Vehiculo(
      id: 'v-2',
      propietarioId: 'local',
      marca: 'Mazda',
      modelo: 'MX-5',
      anio: 2001,
      drivetrain: Drivetrain.rwd,
      motor: const Motor(
        codigo: 'BP-4W',
        tipoCombustible: TipoCombustible.gasolina,
      ),
      transmision: const Transmision(
        codigo: '6MT',
        tipo: TipoTransmision.manual,
      ),
      kilometrajeActual: 84000,
    );

    final planV1 = PlanMantenimiento(
      id: 'p-1',
      vehiculoId: 'v-1',
      version: 1,
      fechaGeneracion: DateTime(2026),
      items: const [
        ItemMantenimiento(
          id: 'i-1',
          categoria: CategoriaMantenimiento.motor,
          descripcion: 'Aceite de motor',
          componenteAplica: TipoComponente.motor,
          intervaloKm: 10000,
          ultimaVezKm: 100000, // vencido
        ),
      ],
    );

    final planV2 = PlanMantenimiento(
      id: 'p-2',
      vehiculoId: 'v-2',
      version: 1,
      fechaGeneracion: DateTime(2026),
      items: const [
        ItemMantenimiento(
          id: 'i-2',
          categoria: CategoriaMantenimiento.motor,
          descripcion: 'Aceite de motor',
          componenteAplica: TipoComponente.motor,
          intervaloKm: 10000,
          ultimaVezKm: 83000, // al día
        ),
      ],
    );

    final cuentaJson = jsonEncode({
      'id': 'acc-test',
      'email': 'test@carmain.app',
      'nombre': 'Tester',
      'plan': 'plus',
      'ciclo': 'mensual',
      'vehiculoIds': ['v-1', 'v-2'],
    });

    await tester.pumpWidget(ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        initialAuthTokenProvider.overrideWithValue('tok-test'),
        initialCuentaCacheProvider.overrideWithValue(cuentaJson),
        conexionServidorProvider.overrideWith((ref) => Future.value(true)),
        vehiculosProvider.overrideWith((ref) => Future.value([vehiculo1, vehiculo2])),
        planProvider('v-1').overrideWith((ref) => Future.value(planV1)),
        planProvider('v-2').overrideWith((ref) => Future.value(planV2)),
        registrosProvider('v-1').overrideWith((ref) => Future.value([])),
        registrosProvider('v-2').overrideWith((ref) => Future.value([])),
        kmPorDiaProvider('v-1').overrideWith((ref) => Future.value(null)),
        kmPorDiaProvider('v-2').overrideWith((ref) => Future.value(null)),
        propuestasPendientesProvider('v-1').overrideWith((ref) => Future.value([])),
        propuestasPendientesProvider('v-2').overrideWith((ref) => Future.value([])),
      ],
      child: const CarMainApp(),
    ));

    await tester.pumpAndSettle();

    // Entra directo al último vehículo activo (v-2: Mazda MX-5)
    expect(find.text('Mazda MX-5 2001'), findsOneWidget);
    expect(find.text('84.000 km'), findsOneWidget);
    expect(find.text('Todo al día'), findsOneWidget);

    // Abrir el menú lateral de garaje (~88% de pantalla)
    await tester.tap(find.text('Garaje (2)'));
    await tester.pumpAndSettle();

    expect(find.byType(GarajeSidebar), findsOneWidget);
    expect(find.text('Mi Garaje'), findsOneWidget);

    // Seleccionar Toyota Supra en el menú lateral
    await tester.tap(
      find.descendant(
        of: find.byType(GarajeSidebar),
        matching: find.text('Toyota Supra'),
      ),
    );
    await tester.pumpAndSettle();

    // Ahora la vista principal muestra Toyota Supra con su estado vencido
    expect(find.text('Toyota Supra 1997'), findsOneWidget);
    expect(find.text('125.000 km'), findsOneWidget);
    expect(find.text('1 vencido'), findsOneWidget);
  });

  testWidgets(
      'DetalleVehiculoScreen muestra seccion de ingenieria del swap y badges de vigilancia',
      (WidgetTester tester) async {
    final vehiculoSwap = Vehiculo(
      id: 'v-swap',
      propietarioId: 'local',
      marca: 'Mazda',
      modelo: 'MX-5',
      anio: 1994,
      drivetrain: Drivetrain.rwd,
      motor: const Motor(
        codigo: 'K24A2',
        esOriginal: false,
        originalCodigo: 'BP-ZE',
        fuente: FuenteComponente.swap,
        tipoCombustible: TipoCombustible.gasolina,
        potenciaHp: 220,
        torqueNm: 250,
      ),
      transmision: const Transmision(
        codigo: 'Y5M-R',
        esOriginal: true,
        fuente: FuenteComponente.oem,
        tipo: TipoTransmision.manual,
      ),
      kilometrajeActual: 110000,
    );

    final planConAlertas = PlanMantenimiento(
      id: 'p-swap',
      vehiculoId: 'v-swap',
      version: 1,
      fechaGeneracion: DateTime(2026, 1, 1),
      items: const [
        ItemMantenimiento(
          id: 'item-vigilancia',
          categoria: CategoriaMantenimiento.transmision,
          descripcion: 'Tapón magnético en caja y diferencial',
          componenteAplica: TipoComponente.transmision,
          intervaloKm: 15000,
          esVigilanciaSwap: true,
        ),
      ],
      alertasIngenieria: const [
        AlertaIngenieria(
          id: 'alerta-1',
          vector: VectorEstresSwap.torqueDiferencial,
          severidad: SeveridadIngenieria.alta,
          componenteAfectado: 'Diferencial y Semiejes',
          titulo: 'Sobrecarga de par torsional',
          diagnostico:
              'El torque del K24A2 excede el límite del diferencial de 6".',
          recomendacionUpgrade: 'Upgrade a diferencial Torsen de 7" o 8".',
        ),
      ],
    );

    await tester.pumpWidget(ProviderScope(
      overrides: [
        vehiculosProvider.overrideWith((ref) => Future.value([vehiculoSwap])),
        vehiculoProvider('v-swap')
            .overrideWith((ref) => Future.value(vehiculoSwap)),
        planProvider('v-swap')
            .overrideWith((ref) => Future.value(planConAlertas)),
        registrosProvider('v-swap').overrideWith((ref) => Future.value([])),
        kmPorDiaProvider('v-swap').overrideWith((ref) => Future.value(35.0)),
        // M-10: la analítica ahora consume lecturas de odómetro — sin este
        // override el provider tocaría la BD real y colgaría el test.
        lecturasProvider('v-swap').overrideWith((ref) => Future.value([])),
        obligacionesProvider('v-swap').overrideWith((ref) => Future.value([])),
        propuestasPendientesProvider('v-swap')
            .overrideWith((ref) => Future.value([])),
      ],
      child: const MaterialApp(
        home: DetalleVehiculoScreen(vehiculoId: 'v-swap'),
      ),
    ));

    await tester.pumpAndSettle();

    // Sección de Finanzas y Pasaporte Digital en Resumen
    expect(find.text('Finanzas y Pasaporte Digital'), findsOneWidget);

    // Scroll para ver la sección de alertas de swap en Resumen
    await tester.drag(find.byType(ListView), const Offset(0, -350));
    await tester.pumpAndSettle();

    expect(find.text('Ingeniería del Swap y Puntos Críticos'), findsOneWidget);
    // El título no debe quedar aplastado en una columna estrecha por los badges.
    final tituloSwapBox = tester.renderObject<RenderBox>(
      find.text('Ingeniería del Swap y Puntos Críticos'),
    );
    expect(tituloSwapBox.size.width, greaterThan(220));
    expect(find.text('1 riesgo alto'), findsOneWidget);
    expect(find.text('Sobrecarga de par torsional'), findsOneWidget);
    expect(
      find.text('Upgrade sugerido: Upgrade a diferencial Torsen de 7" o 8".'),
      findsOneWidget,
    );

    // Cambiar al tab Plan para ver ítems de vigilancia
    await tester.drag(find.byType(ListView), const Offset(0, 350));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Plan (1)'));
    await tester.pumpAndSettle();

    expect(find.text('Tapón magnético en caja y diferencial'), findsOneWidget);
    expect(find.text('Swap'), findsWidgets);
  });

  testWidgets('mostrarMenuAccionesAdaptativo con 7 opciones no recorta la última en Android',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildCarMainTheme(Brightness.dark),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => mostrarMenuAccionesAdaptativo(
                  context: context,
                  titulo: 'Kia Sportage 2002',
                  acciones: [
                    AccionMenuAdaptativa(titulo: 'Actualizar kilometraje', onTap: () {}),
                    AccionMenuAdaptativa(titulo: 'Editar vehículo', onTap: () {}),
                    AccionMenuAdaptativa(titulo: 'Compartir con taller', onTap: () {}),
                    AccionMenuAdaptativa(titulo: 'Exportar backup', onTap: () {}),
                    AccionMenuAdaptativa(titulo: 'Pasaporte Digital (PDF)', onTap: () {}),
                    AccionMenuAdaptativa(titulo: 'Archivar vehículo (vendido)', onTap: () {}),
                    AccionMenuAdaptativa(
                      titulo: 'Eliminar vehículo',
                      esDestructiva: true,
                      onTap: () {},
                    ),
                  ],
                ),
                child: const Text('Abrir menú'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Abrir menú'));
    await tester.pumpAndSettle();

    final ultimaOpcion = find.text('Eliminar vehículo');
    expect(ultimaOpcion, findsOneWidget);
    final rect = tester.getRect(ultimaOpcion);
    final alturaLogica = 2400 / 2.75;
    expect(rect.bottom, lessThanOrEqualTo(alturaLogica));
  });
}
