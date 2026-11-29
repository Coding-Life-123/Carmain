import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:car_main/models/propuesta_mecanico.dart';
import 'package:car_main/providers/providers.dart';
import 'package:car_main/providers/suscripcion_providers.dart';
import 'package:car_main/services/api_client.dart';
import 'package:car_main/services/plan_parser.dart';
import 'package:car_main/services/secure_storage_service.dart';

class _MemorySecureStorage extends SecureStorageService {
  final Map<String, String> store = {};

  @override
  Future<String?> read(String key) async => store[key];

  @override
  Future<void> write(String key, String value) async => store[key] = value;

  @override
  Future<void> delete(String key) async => store.remove(key);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('PropuestaMecanicoModel.fromJson hardening', () {
    test('tolera payload malformado sin lanzar TypeError', () {
      final p = PropuestaMecanicoModel.fromJson(
        {
          'id': 123, // tipo inválido -> fallback string
          'mecanico': 999, // tipo inválido -> null
          'kilometraje': -500, // negativo -> clamp a 0
          'costo': double.nan, // no finito -> null
          'creadaEn': 'fecha-invalida',
          'itemsRealizados': [
            'basura-string',
            42,
            {'descripcion': 'Cambio de filtro', 'categoria': 'motor'},
          ],
          'adjuntos': [
            'no-un-mapa',
            {'id': 'a1', 'bytes': -10},
          ],
        },
        sesionId: 'ABC123',
        vehiculoId: 'v-1',
      );

      expect(p.kilometraje, 0);
      expect(p.costo, isNull);
      expect(p.taller, isNull);
      expect(p.itemsRealizados, hasLength(1));
      expect(p.itemsRealizados.first.descripcion, 'Cambio de filtro');
      expect(p.adjuntos, hasLength(1));
      expect(p.adjuntos.first.bytes, 0);
    });
  });

  group('plan_parser intervalos numéricos', () {
    test('convierte doubles a int y descarta valores negativos o excesivos', () {
      final res = parsearPlanDelServidor({
        'items': [
          {
            'categoria': 'motor',
            'descripcion': 'Aceite y filtro',
            'componenteAplica': 'motor',
            'intervaloKm': 7500.6,
            'intervaloMeses': 6.0,
            'intervaloSeveroKm': -100,
          },
          {
            'categoria': 'frenos',
            'descripcion': 'Pastillas',
            'componenteAplica': 'frenos',
            'intervaloKm': 20000,
            'intervaloMeses': 999, // > 240 meses -> omitido
            'intervaloSeveroKm': 12000.0,
          },
        ],
      }, vehiculoId: 'v-1');

      expect(res, isNotNull);
      expect(res!.items, hasLength(2));
      expect(res.items[0].intervaloKm, 7500);
      expect(res.items[0].intervaloMeses, 6);
      expect(res.items[0].intervaloSeveroKm, isNull);

      expect(res.items[1].intervaloMeses, isNull);
      expect(res.items[1].intervaloSeveroKm, 12000);
    });
  });

  group('SecureStorageService y AuthTokenNotifier', () {
    test('migra token legado desde SharedPreferences y limpia texto claro',
        () async {
      SharedPreferences.setMockInitialValues({
        AuthTokenNotifier.prefKey: 'token-legado-123',
      });
      final prefs = await SharedPreferences.getInstance();
      final mem = _MemorySecureStorage();

      final migrated = await mem.readAndMigrateFromPrefs(
        AuthTokenNotifier.prefKey,
        prefs,
      );

      expect(migrated, 'token-legado-123');
      expect(mem.store[AuthTokenNotifier.prefKey], 'token-legado-123');
      expect(prefs.containsKey(AuthTokenNotifier.prefKey), isFalse);
    });

    test('setToken guarda solo en almacenamiento seguro cuando está disponible',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final mem = _MemorySecureStorage();
      final container = ProviderContainer(overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        secureStorageServiceProvider.overrideWithValue(mem),
      ]);
      addTearDown(container.dispose);

      await container.read(authTokenProvider.notifier).setToken('tok-seguro');
      expect(container.read(authTokenProvider), 'tok-seguro');
      expect(mem.store[AuthTokenNotifier.prefKey], 'tok-seguro');
      expect(prefs.containsKey(AuthTokenNotifier.prefKey), isFalse);

      await container.read(authTokenProvider.notifier).setToken(null);
      expect(container.read(authTokenProvider), isNull);
      expect(mem.store.containsKey(AuthTokenNotifier.prefKey), isFalse);
    });
  });

  group('ApiClient.relayUrl', () {
    test('mapea https -> wss y http -> ws con query escapada', () {
      final httpsClient = ApiClient(baseUrl: 'https://api.carmain.test:443');
      expect(
        httpsClient.relayUrl('ABC 123'),
        'wss://api.carmain.test/relay?sesion=ABC+123',
      );

      final httpClient = ApiClient(baseUrl: 'http://127.0.0.1:8080');
      expect(
        httpClient.relayUrl('XYZ789'),
        'ws://127.0.0.1:8080/relay?sesion=XYZ789',
      );
    });
  });
}
