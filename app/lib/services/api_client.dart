import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../models/enums.dart';
import '../models/motorizacion.dart';
import '../models/plan_mantenimiento.dart';
import '../models/plan_suscripcion.dart';
import '../models/vehiculo.dart';
import 'plan_parser.dart';

/// Cliente HTTP que habla con el backend Go.
///
/// Responsabilidades del backend:
/// - `GET /api/plan` — biblioteca de planes (cache compartido o investiga con IA)
/// - `POST /api/sesion` — crear sesión de compartido con mecánico
/// - `/api/auth/*` y `/api/cuenta/*` — cuentas, autenticación y topes por plan
/// - WebSocket `/relay` — ruteo de mensajes dueño ↔ mecánico
class ApiClient {
  final Dio _dio;
  final String? _apiKey;
  final String? _authToken;

  /// [apiKey] se envía como X-Api-Key en cada petición (el servidor la
  /// exige cuando está expuesto a internet). [authToken] identifica la cuenta
  /// autenticada (Authorization: Bearer). [adapter] es un seam de
  /// tests: permite capturar los requests sin tocar la red.
  ApiClient({
    String baseUrl = 'http://localhost:8080',
    String? apiKey,
    String? authToken,
    Duration connectTimeout = const Duration(seconds: 4),
    HttpClientAdapter? adapter,
    VoidCallback? onSesionExpirada,
  })  : _apiKey = (apiKey == null || apiKey.isEmpty) ? null : apiKey,
        _authToken = (authToken == null || authToken.isEmpty) ? null : authToken,
        _dio = Dio(BaseOptions(
          baseUrl: baseUrl,
          connectTimeout: connectTimeout,
          // El servidor puede tardar hasta 60s investigando con Gemini +
          // búsqueda web (su propio timeout). Si esto fuera menor, la app
          // abortaría la conexión mientras el servidor completa la
          // investigación — la cachea igual, pero el usuario nunca la
          // recibe y el vehículo queda con el plan base local.
          receiveTimeout: const Duration(seconds: 90),
        )) {
    if (_apiKey != null) {
      _dio.options.headers['X-Api-Key'] = _apiKey;
    }
    if (_authToken != null) {
      _dio.options.headers['Authorization'] = 'Bearer $_authToken';
    }
    if (adapter != null) _dio.httpClientAdapter = adapter;
    if (onSesionExpirada != null) {
      _dio.interceptors.add(InterceptorsWrapper(
        onError: (err, handler) {
          if (err.response?.statusCode == 401) {
            final data = err.response?.data;
            if (data is Map && data['code'] == 'AUTH_REQUIRED') {
              onSesionExpirada();
            }
          }
          handler.next(err);
        },
      ));
    }
    if (kDebugMode) {
      // Nunca loguear headers ni bodies sensibles (Authorization, X-Api-Key, etc.).
      _dio.interceptors.add(LogInterceptor(
        requestHeader: false,
        responseHeader: false,
        requestBody: false,
        responseBody: false,
      ));
    }
  }

  /// URL base configurada — útil para diagnósticos en logs.
  String get baseUrl => _dio.options.baseUrl;

  /// La API key configurada (null si no hay) — tests y diagnósticos.
  String? get apiKey => _apiKey;

  /// El token Bearer de la cuenta activa (null si no hay sesión iniciada).
  String? get authToken => _authToken;

  /// Headers del handshake del WebSocket del relay: el middleware de
  /// auth del servidor los valida durante el upgrade.
  Map<String, String> relayHeaders() => {
        if (_apiKey != null) 'X-Api-Key': _apiKey,
        if (_authToken != null) 'Authorization': 'Bearer $_authToken',
      };

  /// Prueba de conexión: GET /api/health con timeout corto. Retorna la
  /// latencia; lanza DioException si falla.
  ///
  /// Nota: /api/health es público — el probe valida URL/TLS/alcanzabilidad,
  /// no la validez de la API key (esa se confirma en el primer uso real).
  static Future<Duration> probarConexion({
    required String baseUrl,
    String? apiKey,
    Duration timeout = const Duration(seconds: 5),
    HttpClientAdapter? adapter,
  }) async {
    final dio = Dio(BaseOptions(
      baseUrl: baseUrl,
      connectTimeout: timeout,
      receiveTimeout: timeout,
      sendTimeout: timeout,
      headers: {
        if (apiKey != null && apiKey.isNotEmpty) 'X-Api-Key': apiKey,
      },
    ));
    if (adapter != null) dio.httpClientAdapter = adapter;
    final inicio = DateTime.now();
    try {
      await dio.get('/api/health');
      return DateTime.now().difference(inicio);
    } finally {
      dio.close();
    }
  }

  /// Solicita el plan de mantenimiento para una configuración de vehículo.
  ///
  /// El backend busca en su cache (biblioteca central). Si no existe,
  /// investiga con Claude API + web search, guarda en cache, y devuelve.
  /// Si el vehículo tiene swaps, marca `requiereReview: true`.
  ///
  /// El plan del servidor viene indexado por configuración (sin
  /// `vehiculoId`); se asocia al vehículo acá, al parsear.
  Future<PlanMantenimiento?> solicitarPlan(
    Vehiculo vehiculo, {
    Duration? receiveTimeout,
  }) async {
    final response = await _dio.get(
      '/api/plan',
      options: receiveTimeout != null
          ? Options(receiveTimeout: receiveTimeout)
          : null,
      queryParameters: {
      'tipoVehiculo': vehiculo.tipoVehiculo.name,
      'marca': vehiculo.marca,
      'modelo': vehiculo.modelo,
      'anio': vehiculo.anio,
      'trim': vehiculo.trim,
      // El contrato con Go usa las etiquetas canónicas ('FWD'…'4WD', 'CADENA'…'CARDAN'),
      // no el nombre del enum Dart ('fourWd', 'cardan').
      'drivetrain': vehiculo.drivetrain.apiValue,
      'motorCodigo': vehiculo.motor.codigo,
      'transCodigo': vehiculo.transmision.codigo,
      'motorEsSwap': (!vehiculo.motor.esOriginal).toString(),
      if (vehiculo.motor.originalCodigo != null)
        'motorOriginal': vehiculo.motor.originalCodigo,
      'combustible': vehiculo.motor.tipoCombustible.name,
      if (vehiculo.motor.cilindrada != null)
        'cilindrada': vehiculo.motor.cilindrada.toString(),
      if (vehiculo.motor.cilindros != null)
        'cilindros': vehiculo.motor.cilindros.toString(),
      if (vehiculo.motor.aspiracion != null &&
          vehiculo.motor.aspiracion!.isNotEmpty)
        'aspiracion': vehiculo.motor.aspiracion,
      if (vehiculo.motor.potenciaHp != null)
        'potenciaHp': vehiculo.motor.potenciaHp.toString(),
      if (vehiculo.motor.torqueNm != null)
        'torqueNm': vehiculo.motor.torqueNm.toString(),
      'transEsSwap': (!vehiculo.transmision.esOriginal).toString(),
      if (vehiculo.transmision.originalCodigo != null)
        'transOriginal': vehiculo.transmision.originalCodigo,
      'transTipo': vehiculo.transmision.tipo.name,
      if (vehiculo.transmision.marchas != null)
        'transMarchas': vehiculo.transmision.marchas.toString(),
    });

    final data = response.data['plan'] as Map<String, dynamic>?;
    if (data == null) return null;
    // El backend marca los planes de fallback con requiereReview: true —
    // sin investigación IA, intervalos genéricos. Se propaga al modelo
    // para que la UI pueda avisar al usuario (M-4).
    final requiereReview = response.data['requiereReview'] == true;
    return parsearPlanDelServidor(
      data,
      vehiculoId: vehiculo.id,
      requiereReview: requiereReview,
    );
  }

  /// Busca las motorizaciones de fábrica de un modelo/año.
  ///
  /// El backend usa Gemini + Google Search. La respuesta se parsea de
  /// forma tolerante: opciones sin código o con valores fuera de los
  /// enums de la app se descartan/ignoran.
  Future<SugerenciasMotorizacion?> buscarMotorizacion({
    TipoVehiculo tipoVehiculo = TipoVehiculo.automovil,
    required String marca,
    required String modelo,
    required int anio,
    String? trim,
  }) async {
    final response = await _dio.get('/api/motorizacion', queryParameters: {
      'tipoVehiculo': tipoVehiculo.name,
      'marca': marca,
      'modelo': modelo,
      'anio': anio,
      if (trim != null && trim.isNotEmpty) 'trim': trim,
    });

    final data = response.data;
    if (data is! Map<String, dynamic>) return null;
    return SugerenciasMotorizacion.fromJson(data);
  }

  /// Busca la información de un código de motor concreto — el usuario puede
  /// escribir el código a mano en el formulario y la app auto-rellena los
  /// detalles. Devuelve null si el servidor no lo encuentra.
  Future<OpcionMotor?> buscarComponenteMotor(String codigo) =>
      _buscarComponente('motor', codigo, OpcionMotor.fromJson);

  /// Igual que [buscarComponenteMotor] para un código de transmisión.
  Future<OpcionTransmision?> buscarComponenteTransmision(String codigo) =>
      _buscarComponente('transmision', codigo, OpcionTransmision.fromJson);

  Future<T?> _buscarComponente<T>(
    String tipo,
    String codigo,
    T Function(Map<String, dynamic>) fromJson,
  ) async {
    final response = await _dio.get('/api/componente', queryParameters: {
      'tipo': tipo,
      'codigo': codigo,
    });

    final data = response.data;
    if (data is! Map<String, dynamic>) return null;
    if (data['encontrado'] != true) return null;
    final opcion = data['opcion'];
    if (opcion is! Map) return null;
    return fromJson(Map<String, dynamic>.from(opcion));
  }

  /// Crea una sesión de compartido con un mecánico (para relay remoto y buzón store-and-forward).
  /// Retorna el código corto (6 caracteres) para compatibilidad.
  Future<String> crearSesion({
    required String vehiculoId,
    Duration duracion = const Duration(hours: 24),
    Map<String, dynamic>? snapshot,
    String? deviceId,
  }) async {
    final res = await crearSesionDetallada(
      vehiculoId: vehiculoId,
      duracion: duracion,
      snapshot: snapshot,
      deviceId: deviceId,
    );
    return res.codigo;
  }

  /// Crea una sesión de compartido retornando código corto, token largo de alta entropía y expiración.
  Future<({String codigo, String? tokenLargo, DateTime expiraEn})>
      crearSesionDetallada({
    required String vehiculoId,
    Duration duracion = const Duration(hours: 24),
    Map<String, dynamic>? snapshot,
    String? deviceId,
  }) async {
    final payload = <String, dynamic>{
      'vehiculoId': vehiculoId,
      'duracionSegundos': duracion.inSeconds,
    };
    if (snapshot != null) payload['snapshot'] = snapshot;
    if (deviceId != null) payload['deviceId'] = deviceId;

    try {
      final response = await _dio.post('/api/sesion', data: payload);
      final codigo = response.data['codigo'] as String;
      final tokenLargo = response.data['tokenLargo'] as String?;
      final expiraEnStr = response.data['expiraEn'] as String?;
      final expiraEn = expiraEnStr != null
          ? DateTime.parse(expiraEnStr)
          : DateTime.now().add(duracion);

      return (codigo: codigo, tokenLargo: tokenLargo, expiraEn: expiraEn);
    } on DioException catch (e) {
      final quota = _intentarParsearQuotaExceeded(e, recurso: 'sesiones');
      if (quota != null) throw quota;
      rethrow;
    }
  }

  // ─────────────────────────── Cuentas y Planes ───────────────────────────

  QuotaExceededException? _intentarParsearQuotaExceeded(
    DioException e, {
    required String recurso,
  }) {
    final res = e.response;
    if (res?.statusCode == 403 && res?.data is Map) {
      final map = Map<String, dynamic>.from(res!.data as Map);
      if (map['code'] == 'QUOTA_EXCEEDED') {
        final plan = TipoPlanSuscripcion.fromApi(map['plan'] as String?);
        final max = (map['maxVehiculos'] as int?) ??
            (map['maxSesionesActivas'] as int?);
        return QuotaExceededException(
          mensaje: (map['error'] as String?) ??
              'Alcanzaste el límite de tu plan ${plan.label}.',
          recurso: recurso,
          planActual: plan,
          maxPermitido: (max == null || max <= 0) ? null : max,
        );
      }
    }
    return null;
  }

  /// Inicia sesión con correo y contraseña en el backend Go.
  Future<({String token, CuentaUsuario cuenta})> loginCuenta({
    required String email,
    required String password,
  }) async {
    final response = await _dio.post('/api/auth/login', data: {
      'email': email.trim(),
      'password': password,
    });
    final data = Map<String, dynamic>.from(response.data as Map);
    final token = data['token'] as String;
    final cuenta =
        CuentaUsuario.fromJson(Map<String, dynamic>.from(data['cuenta'] as Map));
    return (token: token, cuenta: cuenta);
  }

  /// Crea una cuenta nueva en el backend Go (arranca en Plan Gratis).
  Future<({String token, CuentaUsuario cuenta})> registrarCuenta({
    required String email,
    required String password,
    String? nombre,
  }) async {
    final response = await _dio.post('/api/auth/registro', data: {
      'email': email.trim(),
      'password': password,
      if (nombre != null && nombre.trim().isNotEmpty) 'nombre': nombre.trim(),
    });
    final data = Map<String, dynamic>.from(response.data as Map);
    final token = data['token'] as String;
    final cuenta =
        CuentaUsuario.fromJson(Map<String, dynamic>.from(data['cuenta'] as Map));
    return (token: token, cuenta: cuenta);
  }

  /// Cierra la sesión actual en el backend.
  Future<void> logoutCuenta() async {
    await _dio.post('/api/auth/logout');
  }

  /// Solicita un código OTP de 6 dígitos para restablecer la contraseña.
  Future<void> solicitarRecuperacionPassword(String email) async {
    await _dio.post('/api/auth/recuperar/solicitar', data: {
      'email': email.trim(),
    });
  }

  /// Confirma el código OTP y establece la nueva contraseña (revoca sesiones previas).
  Future<void> confirmarRecuperacionPassword({
    required String email,
    required String codigo,
    required String nuevaPassword,
  }) async {
    await _dio.post('/api/auth/recuperar/confirmar', data: {
      'email': email.trim(),
      'codigo': codigo.trim(),
      'nuevaPassword': nuevaPassword,
    });
  }

  /// Envía un código OTP de verificación al correo de la cuenta autenticada.
  /// Retorna `true` si el correo ya estaba verificado.
  Future<bool> enviarVerificacionEmail() async {
    final response = await _dio.post('/api/auth/verificacion/enviar');
    final data = response.data;
    return data is Map && data['yaVerificado'] == true;
  }

  /// Confirma el código de verificación de correo y devuelve la cuenta actualizada.
  Future<CuentaUsuario> confirmarVerificacionEmail(String codigo) async {
    final response = await _dio.post('/api/auth/verificacion/confirmar', data: {
      'codigo': codigo.trim(),
    });
    final data = Map<String, dynamic>.from(response.data as Map);
    return CuentaUsuario.fromJson(
        Map<String, dynamic>.from(data['cuenta'] as Map));
  }

  /// Actualiza el nombre visible de la cuenta autenticada.
  Future<CuentaUsuario> actualizarNombreCuenta(String nombre) async {
    final response = await _dio.patch('/api/cuenta', data: {
      'nombre': nombre.trim(),
    });
    final data = Map<String, dynamic>.from(response.data as Map);
    return CuentaUsuario.fromJson(
        Map<String, dynamic>.from(data['cuenta'] as Map));
  }

  /// Cambia la contraseña verificando la actual y revoca otras sesiones.
  Future<int> cambiarPassword({
    required String passwordActual,
    required String nuevaPassword,
  }) async {
    final response = await _dio.post('/api/cuenta/password', data: {
      'passwordActual': passwordActual,
      'nuevaPassword': nuevaPassword,
    });
    final data = response.data;
    if (data is Map && data['otrasSesionesRevocadas'] is int) {
      return data['otrasSesionesRevocadas'] as int;
    }
    return 0;
  }

  /// Revoca todas las sesiones Bearer y sesiones de taller activas de la cuenta.
  Future<int> cerrarTodasSesiones() async {
    final response = await _dio.delete('/api/cuenta/sesiones');
    final data = response.data;
    if (data is Map && data['tokensRevocados'] is int) {
      return data['tokensRevocados'] as int;
    }
    return 0;
  }

  /// Elimina definitivamente la cuenta actual tras confirmar contraseña.
  Future<void> eliminarCuenta({required String password}) async {
    await _dio.delete('/api/cuenta', data: {
      'password': password,
    });
  }

  /// Obtiene los datos, plan y cupos actualizados de la cuenta autenticada.
  Future<CuentaUsuario> obtenerCuenta() async {
    final response = await _dio.get('/api/cuenta');
    final data = Map<String, dynamic>.from(response.data as Map);
    return CuentaUsuario.fromJson(
        Map<String, dynamic>.from(data['cuenta'] as Map));
  }

  /// Obtiene el catálogo vigente de planes, precios y límites desde el servidor.
  Future<CatalogoRemotoPlanes?> obtenerCatalogoPlanes() async {
    final response = await _dio.get('/api/planes');
    final data = response.data;
    if (data is! Map) return null;
    return CatalogoRemotoPlanes.fromJson(Map<String, dynamic>.from(data));
  }

  /// Registra un vehículo en el cupo de la cuenta autenticada.
  /// Lanza [QuotaExceededException] si supera el tope del plan.
  Future<CuentaUsuario> registrarVehiculoEnCuenta(String vehiculoId) async {
    try {
      final response = await _dio.post('/api/cuenta/vehiculos', data: {
        'vehiculoId': vehiculoId,
      });
      final data = Map<String, dynamic>.from(response.data as Map);
      return CuentaUsuario.fromJson(
          Map<String, dynamic>.from(data['cuenta'] as Map));
    } on DioException catch (e) {
      final quota = _intentarParsearQuotaExceeded(e, recurso: 'vehiculos');
      if (quota != null) throw quota;
      rethrow;
    }
  }

  /// Libera un vehículo del cupo de la cuenta autenticada.
  Future<CuentaUsuario> liberarVehiculoEnCuenta(String vehiculoId) async {
    final response = await _dio.delete('/api/cuenta/vehiculos/$vehiculoId');
    final data = Map<String, dynamic>.from(response.data as Map);
    return CuentaUsuario.fromJson(
        Map<String, dynamic>.from(data['cuenta'] as Map));
  }

  /// Registra interés en lista de espera para CarMain Plus o Taller Pro.
  Future<void> registrarInteresPlan({
    required TipoPlanSuscripcion plan,
    required CicloFacturacion ciclo,
    String? email,
  }) async {
    await _dio.post('/api/cuenta/interes', data: {
      'plan': plan.apiValue,
      'ciclo': ciclo.apiValue,
      if (email != null && email.trim().isNotEmpty) 'email': email.trim(),
    });
  }

  // ─────────────────── Backup en la nube (M-2 fase Plus) ───────────────────

  /// Guarda el backup del garaje en la cuenta (Plus). Lanza 403 con code
  /// BACKUP_REQUIRES_PLUS si la cuenta no tiene el entitlement.
  Future<void> guardarBackupNube(String backupJson) async {
    await _dio.post(
      '/api/cuenta/backup',
      data: backupJson,
      options: Options(
        headers: {'Content-Type': 'application/json'},
      ),
    );
  }

  /// Obtiene el último backup guardado en la nube (null si no hay).
  Future<String?> obtenerBackupNube() async {
    final response = await _dio.get('/api/cuenta/backup');
    final data = response.data;
    if (data is String) return data;
    return null;
  }

  /// Elimina el backup de la nube de la cuenta.
  Future<void> eliminarBackupNube() async {
    await _dio.delete('/api/cuenta/backup');
  }

  // ─────────────── Suscripciones de pago (Mercado Pago) ───────────────

  /// Inicia la suscripción de un plan: el servidor crea el preapproval en
  /// Mercado Pago y responde con la URL del checkout hospedado (init_point)
  /// donde el usuario paga y vincula su tarjeta. El monto lo resuelve el
  /// catálogo server-side — el cliente jamás envía precios.
  Future<String> iniciarSuscripcion({
    required TipoPlanSuscripcion plan,
    required CicloFacturacion ciclo,
  }) async {
    final response = await _dio.post(
      '/api/cuenta/suscripcion/iniciar',
      data: {
        'plan': plan.apiValue,
        'ciclo': ciclo.apiValue,
      },
    );
    return response.data['url'] as String;
  }

  /// "Ya pagué": el servidor consulta Mercado Pago en vivo, sincroniza el
  /// estado de la suscripción y devuelve la cuenta actualizada.
  Future<({CuentaUsuario cuenta, bool sincronizada})> verificarSuscripcion() async {
    final response = await _dio.get('/api/cuenta/suscripcion');
    final data = Map<String, dynamic>.from(response.data as Map);
    final cuenta =
        CuentaUsuario.fromJson(Map<String, dynamic>.from(data['cuenta'] as Map));
    return (
      cuenta: cuenta,
      sincronizada: data['sincronizada'] == true,
    );
  }

  /// Cancela la suscripción en Mercado Pago y en la cuenta. Los
  /// entitlements corren hasta el fin del período ya pagado.
  Future<void> cancelarSuscripcion() async {
    await _dio.delete('/api/cuenta/suscripcion');
  }

  // ─────────────── Suscripciones de tienda (Google Play / App Store) ───────────────

  /// Verifica una compra de Google Play Billing: el servidor consulta la
  /// Play Developer API con el purchaseToken (nunca confía en el cliente)
  /// y activa la suscripción de la cuenta.
  Future<CuentaUsuario> verificarSuscripcionGoogle({
    required String purchaseToken,
    required String productoId,
  }) async {
    final response = await _dio.post(
      '/api/cuenta/suscripcion/google/verificar',
      data: {
        'purchaseToken': purchaseToken,
        'productoId': productoId,
      },
    );
    final data = Map<String, dynamic>.from(response.data as Map);
    return CuentaUsuario.fromJson(
        Map<String, dynamic>.from(data['cuenta'] as Map));
  }

  /// Verifica una compra de App Store (StoreKit 2): el servidor valida el
  /// JWS firmado por Apple (cadena x5c contra la raíz de Apple) y activa
  /// la suscripción de la cuenta.
  Future<CuentaUsuario> verificarSuscripcionApple({
    required String jws,
    required String productoId,
  }) async {
    final response = await _dio.post(
      '/api/cuenta/suscripcion/apple/verificar',
      data: {
        'jws': jws,
        'productoId': productoId,
      },
    );
    final data = Map<String, dynamic>.from(response.data as Map);
    return CuentaUsuario.fromJson(
        Map<String, dynamic>.from(data['cuenta'] as Map));
  }

  /// Revoca una sesión de compartido activa.
  /// Es idempotente ante 404: si el servidor ya no tiene la sesión (expiró,
  /// se revocó antes o el servidor se reinició), la considera ya cerrada.
  Future<void> revocarSesion(String codigo) async {
    try {
      await _dio.delete('/api/sesion/$codigo');
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) {
        return;
      }
      rethrow;
    }
  }

  /// Obtiene las propuestas de mantenimiento pendientes dejadas por el taller en el buzón.
  Future<List<Map<String, dynamic>>> obtenerPropuestasPendientes(String codigo) async {
    final response = await _dio.get('/api/sesion/$codigo/propuestas');
    final data = response.data['propuestas'] as List?;
    if (data == null) return const [];
    return data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  /// Confirma las propuestas procesadas y vacía el buzón en el servidor.
  Future<void> confirmarPropuestas(String codigo) async {
    await _dio.post('/api/sesion/$codigo/confirmar');
  }

  /// M-8: informa al taller que su propuesta fue aceptada o rechazada —
  /// sin esto el mecánico nunca sabe si volver a usar el canal. Best-effort:
  /// el llamador decide si un fallo (offline) es tolerable.
  Future<void> enviarRespuestaPropuesta({
    required String codigo,
    required String propuestaId,
    required bool aceptada,
  }) async {
    await _dio.post('/api/sesion/$codigo/respuesta', data: {
      'propuestaId': propuestaId,
      'estado': aceptada ? 'aceptada' : 'rechazada',
    });
  }

  /// Consulta el snapshot público de una sesión (usado por la web del mecánico).
  Future<Map<String, dynamic>?> obtenerSesionPublica(String codigo) async {
    final response = await _dio.get('/api/sesion/$codigo');
    final data = response.data;
    if (data is! Map<String, dynamic>) return null;
    return data;
  }

  /// Envía una propuesta de mantenimiento desde la web del mecánico al buzón store-and-forward.
  Future<void> enviarPropuestaMecanico(String codigo, Map<String, dynamic> propuesta) async {
    await _dio.post('/api/sesion/$codigo/propuesta', data: propuesta);
  }

  /// URL del WebSocket para el relay.
  String relayUrl(String sesionCodigo) {
    final uri = Uri.tryParse(_dio.options.baseUrl);
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
      final wsScheme = uri.scheme == 'https' ? 'wss' : 'ws';
      final wsBase = uri.replace(scheme: wsScheme).toString().replaceAll(RegExp(r'/+$'), '');
      return '$wsBase/relay?sesion=${Uri.encodeQueryComponent(sesionCodigo)}';
    }
    final base = _dio.options.baseUrl.replaceFirst('http', 'ws');
    return '$base/relay?sesion=${Uri.encodeQueryComponent(sesionCodigo)}';
  }
}
