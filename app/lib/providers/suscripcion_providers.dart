import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/plan_suscripcion.dart';
import '../services/secure_storage_service.dart';
import 'providers.dart';

/// Instancia de almacenamiento cifrado (sobrescrita en `main()`, null en tests).
final secureStorageServiceProvider = Provider<SecureStorageService?>((ref) {
  return null;
});

/// Token Bearer precargado desde almacenamiento cifrado antes de `runApp`.
final initialAuthTokenProvider = Provider<String?>((ref) {
  return null;
});

/// Caché JSON de la cuenta precargada desde almacenamiento cifrado.
final initialCuentaCacheProvider = Provider<String?>((ref) {
  return null;
});

/// Token Bearer de sesión de la cuenta autenticada (Keystore/Keychain en runtime).
final authTokenProvider =
    NotifierProvider<AuthTokenNotifier, String?>(AuthTokenNotifier.new);

class AuthTokenNotifier extends Notifier<String?> {
  static const prefKey = 'carmain_auth_token';

  @override
  String? build() {
    final secureVal = ref.watch(initialAuthTokenProvider);
    if (secureVal != null && secureVal.isNotEmpty) {
      return secureVal;
    }
    if (ref.watch(secureStorageServiceProvider) != null) {
      return null;
    }
    final raw = ref.watch(sharedPreferencesProvider)?.getString(prefKey);
    return (raw == null || raw.isEmpty) ? null : raw;
  }

  Future<void> setToken(String? token) async {
    final limpio = (token == null || token.trim().isEmpty) ? null : token.trim();
    state = limpio;
    final secure = ref.read(secureStorageServiceProvider);
    final prefs = ref.read(sharedPreferencesProvider);
    if (secure != null) {
      if (limpio == null) {
        await secure.delete(prefKey);
      } else {
        await secure.write(prefKey, limpio);
      }
      if (prefs != null && prefs.containsKey(prefKey)) {
        await prefs.remove(prefKey);
      }
      return;
    }
    if (prefs == null) return;
    if (limpio == null) {
      await prefs.remove(prefKey);
    } else {
      await prefs.setString(prefKey, limpio);
    }
  }
}

/// Cuenta actual del usuario (cacheados en Keystore/Keychain para operar offline).
///
/// `null` representa modo local sin cuenta iniciada (mismo tope base Gratis: 1 vehículo).
final cuentaActualProvider =
    NotifierProvider<CuentaActualNotifier, CuentaUsuario?>(
        CuentaActualNotifier.new);

class CuentaActualNotifier extends Notifier<CuentaUsuario?> {
  static const prefKey = 'carmain_cuenta_cache';

  @override
  CuentaUsuario? build() {
    final secureVal = ref.watch(initialCuentaCacheProvider);
    final raw = (secureVal != null && secureVal.isNotEmpty)
        ? secureVal
        : (ref.watch(secureStorageServiceProvider) == null
            ? ref.watch(sharedPreferencesProvider)?.getString(prefKey)
            : null);
    if (raw == null || raw.isEmpty) return null;
    try {
      final map = jsonDecode(raw);
      if (map is Map<String, dynamic>) {
        return CuentaUsuario.fromJson(map);
      }
      if (map is Map) {
        return CuentaUsuario.fromJson(Map<String, dynamic>.from(map));
      }
    } catch (e) {
      debugPrint('[cuenta] error parseando cache local de cuenta: $e');
    }
    return null;
  }

  Future<void> _persistir(CuentaUsuario? cuenta) async {
    state = cuenta;
    final secure = ref.read(secureStorageServiceProvider);
    final prefs = ref.read(sharedPreferencesProvider);
    if (secure != null) {
      if (cuenta == null) {
        await secure.delete(prefKey);
      } else {
        await secure.write(prefKey, jsonEncode(cuenta.toJson()));
      }
      if (prefs != null && prefs.containsKey(prefKey)) {
        await prefs.remove(prefKey);
      }
      return;
    }
    if (prefs == null) return;
    if (cuenta == null) {
      await prefs.remove(prefKey);
    } else {
      await prefs.setString(prefKey, jsonEncode(cuenta.toJson()));
    }
  }

  /// Actualiza la caché local de la cuenta (ej. tras registrar/liberar vehículo).
  Future<void> actualizarLocal(CuentaUsuario? cuenta) => _persistir(cuenta);

  /// Inicia sesión contra el servidor y guarda token + cuenta.
  Future<CuentaUsuario> iniciarSesion({
    required String email,
    required String password,
  }) async {
    final api = ref.read(apiClientProvider);
    final res = await api.loginCuenta(email: email, password: password);
    await ref.read(authTokenProvider.notifier).setToken(res.token);
    await _persistir(res.cuenta);
    return res.cuenta;
  }

  /// Registra una cuenta nueva en el servidor y abre sesión.
  Future<CuentaUsuario> registrar({
    required String email,
    required String password,
    String? nombre,
  }) async {
    final api = ref.read(apiClientProvider);
    final res = await api.registrarCuenta(
      email: email,
      password: password,
      nombre: nombre,
    );
    await ref.read(authTokenProvider.notifier).setToken(res.token);
    await _persistir(res.cuenta);
    return res.cuenta;
  }

  /// Refresca el plan y los cupos desde el servidor si hay token.
  /// Si el servidor responde 401 (sesión revocada/expirada), limpia el token local.
  Future<void> refrescar() async {
    final token = ref.read(authTokenProvider);
    if (token == null) return;
    try {
      final cuenta = await ref.read(apiClientProvider).obtenerCuenta();
      await _persistir(cuenta);
    } on DioException catch (e) {
      if (e.response?.statusCode == 401) {
        debugPrint('[cuenta] sesión expirada/revocada (401), limpiando credenciales');
        await ref.read(authTokenProvider.notifier).setToken(null);
        await _persistir(null);
        return;
      }
      debugPrint('[cuenta] no se pudo refrescar desde servidor: $e');
    } catch (e) {
      debugPrint('[cuenta] no se pudo refrescar desde servidor: $e');
    }
  }

  /// Cierra la sesión actual en servidor (si es alcanzable) y limpia credenciales locales.
  /// En Web vacía también la DB local (IndexedDB) para evitar dejar datos en equipos compartidos.
  Future<void> cerrarSesion() async {
    final token = ref.read(authTokenProvider);
    if (token != null) {
      try {
        await ref.read(apiClientProvider).logoutCuenta();
      } catch (_) {}
    }
    await ref.read(authTokenProvider.notifier).setToken(null);
    await _persistir(null);
    if (kIsWeb) {
      try {
        await ref.read(databaseProvider).limpiarTodo();
        ref.invalidate(vehiculosProvider);
        ref.invalidate(allPlanesMapProvider);
      } catch (e) {
        debugPrint('[cuenta] error limpiando DB local en Web: $e');
      }
    }
  }
}

/// Catálogo remoto de planes, precios y topes vigentes (`GET /api/planes`).
/// Se persiste en `SharedPreferences` para operar offline y se refresca desde
/// el servidor al abrir el garaje o la pantalla de planes.
final catalogoPlanesProvider =
    NotifierProvider<CatalogoPlanesNotifier, CatalogoRemotoPlanes>(
        CatalogoPlanesNotifier.new);

class CatalogoPlanesNotifier extends Notifier<CatalogoRemotoPlanes> {
  static const prefKey = 'carmain_catalogo_planes';

  @override
  CatalogoRemotoPlanes build() {
    final raw = ref.watch(sharedPreferencesProvider)?.getString(prefKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        return CatalogoRemotoPlanes.fromJson(
          jsonDecode(raw) as Map<String, dynamic>,
        );
      } catch (_) {}
    }
    return CatalogoRemotoPlanes.porDefecto();
  }

  /// Sincroniza precios y límites vigentes desde el servidor en silencio.
  Future<void> refrescar() async {
    try {
      final remoto = await ref.read(apiClientProvider).obtenerCatalogoPlanes();
      if (remoto == null) return;
      state = remoto;
      final prefs = ref.read(sharedPreferencesProvider);
      if (prefs != null) {
        await prefs.setString(prefKey, jsonEncode(remoto.toJson()));
      }
    } catch (e) {
      debugPrint('[planes] no se pudo actualizar catálogo remoto: $e');
    }
  }
}

/// Plan efectivo del usuario (`gratis` cuando aún no ha iniciado sesión).
final planEfectivoProvider = Provider<TipoPlanSuscripcion>((ref) {
  return ref.watch(cuentaActualProvider)?.plan ?? TipoPlanSuscripcion.gratis;
});

/// Capacidades y topes efectivos según el plan vigente (siempre prioriza
/// los valores enviados por el servidor).
final entitlementsActualesProvider = Provider<EntitlementsPlan>((ref) {
  final cuenta = ref.watch(cuentaActualProvider);
  if (cuenta != null) return cuenta.entitlements;
  return ref
      .watch(catalogoPlanesProvider)
      .oferta(TipoPlanSuscripcion.gratis)
      .entitlements;
});

/// Cupo actual de vehículos comparando garaje local + cuenta en nube.
final cupoVehiculosProvider = Provider<CupoVehiculos>((ref) {
  final plan = ref.watch(planEfectivoProvider);
  final ent = ref.watch(entitlementsActualesProvider);
  final vehiculosLocales = ref.watch(vehiculosProvider).value?.length ?? 0;
  final vehiculosCuenta = ref.watch(cuentaActualProvider)?.vehiculoIds.length ?? 0;
  final usados =
      vehiculosLocales > vehiculosCuenta ? vehiculosLocales : vehiculosCuenta;

  return CupoVehiculos(
    usados: usados,
    maximo: ent.maxVehiculos,
    plan: plan,
  );
});
