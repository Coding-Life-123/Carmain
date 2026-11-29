import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Envoltorio seguro sobre Android Keystore / iOS Keychain para credenciales
/// sensibles (`auth_token`, caché de cuenta).
///
/// Nunca lanza en inicialización o lectura: si el hardware/keystore falla en
/// algún dispositivo concreto, registra el fallo y devuelve `null` para no
/// bloquear el arranque offline de la app.
class SecureStorageService {
  final FlutterSecureStorage _storage;

  const SecureStorageService({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  Future<String?> read(String key) async {
    try {
      return await _storage.read(key: key);
    } catch (e) {
      debugPrint('[secure_storage] error leyendo $key: $e');
      return null;
    }
  }

  Future<void> write(String key, String value) async {
    try {
      await _storage.write(key: key, value: value);
    } catch (e) {
      debugPrint('[secure_storage] error guardando $key: $e');
    }
  }

  Future<void> delete(String key) async {
    try {
      await _storage.delete(key: key);
    } catch (e) {
      debugPrint('[secure_storage] error borrando $key: $e');
    }
  }

  /// Lee desde Keystore/Keychain y migra automáticamente cualquier valor que
  /// hubiera quedado guardado en SharedPreferences en versiones anteriores,
  /// eliminando el rastro en texto claro de SharedPreferences.
  Future<String?> readAndMigrateFromPrefs(
    String key,
    SharedPreferences? prefs,
  ) async {
    final secureVal = await read(key);
    if (secureVal != null && secureVal.isNotEmpty) {
      if (prefs != null && prefs.containsKey(key)) {
        await prefs.remove(key);
      }
      return secureVal;
    }
    final legacyVal = prefs?.getString(key);
    if (legacyVal != null && legacyVal.isNotEmpty) {
      await write(key, legacyVal);
      await prefs?.remove(key);
      return legacyVal;
    }
    return null;
  }
}
