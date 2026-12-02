/// Tipos de plan de suscripción en CarMain.
enum TipoPlanSuscripcion {
  gratis('gratis', 'Gratis'),
  plus('plus', 'CarMain Plus'),
  tallerPro('taller_pro', 'Taller Pro');

  const TipoPlanSuscripcion(this.apiValue, this.label);

  final String apiValue;
  final String label;

  static TipoPlanSuscripcion fromApi(String? value) {
    return switch (value) {
      'plus' => TipoPlanSuscripcion.plus,
      'taller_pro' => TipoPlanSuscripcion.tallerPro,
      _ => TipoPlanSuscripcion.gratis,
    };
  }
}

/// Ciclo de facturación mostrado en la sección de planes.
enum CicloFacturacion {
  mensual('mensual', 'Mensual'),
  anual('anual', 'Anual');

  const CicloFacturacion(this.apiValue, this.label);

  final String apiValue;
  final String label;

  static CicloFacturacion fromApi(String? value) {
    return value == 'anual' ? CicloFacturacion.anual : CicloFacturacion.mensual;
  }
}

/// Permisos y topes efectivos de una cuenta o modo local.
///
/// Un valor `null` en [maxVehiculos] o [maxSesionesActivas] significa ilimitado.
class EntitlementsPlan {
  const EntitlementsPlan({
    required this.maxVehiculos,
    required this.maxSesionesActivas,
    required this.backupNube,
    required this.reportePdf,
    required this.alertasSwapCompletas,
    required this.selloTaller,
  });

  final int? maxVehiculos;
  final int? maxSesionesActivas;
  final bool backupNube;
  final bool reportePdf;
  final bool alertasSwapCompletas;
  final bool selloTaller;

  factory EntitlementsPlan.porPlan(TipoPlanSuscripcion plan) {
    return switch (plan) {
      TipoPlanSuscripcion.plus => const EntitlementsPlan(
          maxVehiculos: null,
          maxSesionesActivas: null,
          backupNube: true,
          reportePdf: true,
          alertasSwapCompletas: true,
          selloTaller: false,
        ),
      TipoPlanSuscripcion.tallerPro => const EntitlementsPlan(
          maxVehiculos: null,
          maxSesionesActivas: null,
          backupNube: true,
          reportePdf: true,
          alertasSwapCompletas: true,
          selloTaller: true,
        ),
      TipoPlanSuscripcion.gratis => const EntitlementsPlan(
          maxVehiculos: 1,
          maxSesionesActivas: 1,
          backupNube: false,
          reportePdf: false,
          alertasSwapCompletas: false,
          selloTaller: false,
        ),
    };
  }

  factory EntitlementsPlan.fromJson(Map<String, dynamic> json) {
    final maxV = json['maxVehiculos'] as int?;
    final maxS = json['maxSesionesActivas'] as int?;
    return EntitlementsPlan(
      maxVehiculos: (maxV == null || maxV <= 0) ? null : maxV,
      maxSesionesActivas: (maxS == null || maxS <= 0) ? null : maxS,
      backupNube: json['backupNube'] == true,
      reportePdf: json['reportePdf'] == true,
      alertasSwapCompletas: json['alertasSwapCompletas'] == true,
      selloTaller: json['selloTaller'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
        'maxVehiculos': maxVehiculos ?? 0,
        'maxSesionesActivas': maxSesionesActivas ?? 0,
        'backupNube': backupNube,
        'reportePdf': reportePdf,
        'alertasSwapCompletas': alertasSwapCompletas,
        'selloTaller': selloTaller,
      };
}

/// Estado de la suscripción de pago de la cuenta.
class SuscripcionUsuario {
  const SuscripcionUsuario({
    required this.estado,
    required this.plan,
    required this.ciclo,
    this.proveedor,
    this.fechaFin,
  });

  /// activa | past_due | cancelada | expirada | pending.
  final String estado;
  final String plan;
  final String ciclo;

  /// mercadopago | google_play | app_store (null en suscripciones viejas).
  final String? proveedor;
  final DateTime? fechaFin;

  bool get activa =>
      estado == 'activa' ||
      // Gracia tras cobro rechazado: conserva entitlements mientras el
      // proveedor reintenta (MP/Apple) o está en grace period (Google).
      estado == 'past_due';

  bool get esDeTienda =>
      proveedor == 'google_play' || proveedor == 'app_store';

  factory SuscripcionUsuario.fromJson(Map<String, dynamic> json) {
    return SuscripcionUsuario(
      estado: (json['estado'] as String?) ?? '',
      plan: (json['plan'] as String?) ?? '',
      ciclo: (json['ciclo'] as String?) ?? '',
      proveedor: json['proveedor'] as String?,
      fechaFin: DateTime.tryParse(json['fechaFin'] as String? ?? ''),
    );
  }
}

/// Cuenta de usuario autenticada en el servidor Go.
class CuentaUsuario {
  const CuentaUsuario({
    required this.id,
    required this.email,
    required this.nombre,
    required this.plan,
    required this.ciclo,
    required this.vehiculoIds,
    required this.entitlements,
    this.suscripcion,
  });

  final String id;
  final String email;
  final String nombre;
  final TipoPlanSuscripcion plan;
  final CicloFacturacion ciclo;
  final List<String> vehiculoIds;
  final EntitlementsPlan entitlements;

  /// Suscripción de pago (Mercado Pago) si la cuenta tiene una.
  final SuscripcionUsuario? suscripcion;

  factory CuentaUsuario.fromJson(Map<String, dynamic> json) {
    final plan = TipoPlanSuscripcion.fromApi(json['plan'] as String?);
    final entJson = json['entitlements'];
    final susJson = json['suscripcion'];
    return CuentaUsuario(
      id: (json['id'] as String?) ?? '',
      email: (json['email'] as String?) ?? '',
      nombre: (json['nombre'] as String?) ?? '',
      plan: plan,
      ciclo: CicloFacturacion.fromApi(json['ciclo'] as String?),
      vehiculoIds: ((json['vehiculoIds'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      entitlements: entJson is Map<String, dynamic>
          ? EntitlementsPlan.fromJson(entJson)
          : EntitlementsPlan.porPlan(plan),
      suscripcion: susJson is Map<String, dynamic>
          ? SuscripcionUsuario.fromJson(susJson)
          : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'email': email,
        'nombre': nombre,
        'plan': plan.apiValue,
        'ciclo': ciclo.apiValue,
        'vehiculoIds': vehiculoIds,
        'entitlements': entitlements.toJson(),
      };
}

/// Estado actual del cupo de vehículos respecto al plan vigente.
class CupoVehiculos {
  const CupoVehiculos({
    required this.usados,
    required this.maximo,
    required this.plan,
  });

  final int usados;
  final int? maximo;
  final TipoPlanSuscripcion plan;

  bool get tieneLimite => maximo != null;
  bool get puedeAgregar => maximo == null || usados < maximo!;
}

/// Precios oficiales en COP definidos en el modelo económico de CarMain.
class CatalogoPlanes {
  static const int precioPlusMensualCop = 14900;
  static const int precioPlusAnualCop = 119000;
  static const int equivalentePlusMensualAnualCop = 9917;

  static const int precioTallerMensualCop = 59900;
  static const int precioTallerAnualCop = 549000;
  static const int equivalenteTallerMensualAnualCop = 45750;
}

/// Error de negocio cuando una operación supera el tope del plan actual.
class QuotaExceededException implements Exception {
  const QuotaExceededException({
    required this.mensaje,
    required this.recurso,
    required this.planActual,
    this.maxPermitido,
  });

  final String mensaje;
  final String recurso; // 'vehiculos' | 'sesiones'
  final TipoPlanSuscripcion planActual;
  final int? maxPermitido;

  @override
  String toString() => mensaje;
}
