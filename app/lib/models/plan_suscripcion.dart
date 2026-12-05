/// Tipos de plan de suscripción en CarMain.
enum TipoPlanSuscripcion {
  gratis('gratis', 'Gratis'),
  basico('basico', 'CarMain Básico'),
  plus('plus', 'CarMain Plus'),
  tallerPro('taller_pro', 'Taller Pro');

  const TipoPlanSuscripcion(this.apiValue, this.label);

  final String apiValue;
  final String label;

  static TipoPlanSuscripcion fromApi(String? value) {
    return switch (value) {
      'basico' => TipoPlanSuscripcion.basico,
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
/// En [maxConsultasIaMes], `0` indica que la IA está deshabilitada (plan Gratis).
class EntitlementsPlan {
  const EntitlementsPlan({
    required this.maxVehiculos,
    required this.maxSesionesActivas,
    this.maxConsultasIaMes = 0,
    required this.backupNube,
    required this.reportePdf,
    required this.alertasSwapCompletas,
    required this.selloTaller,
  });

  final int? maxVehiculos;
  final int? maxSesionesActivas;
  final int maxConsultasIaMes;
  final bool backupNube;
  final bool reportePdf;
  final bool alertasSwapCompletas;
  final bool selloTaller;

  bool get iaHabilitada => maxConsultasIaMes > 0;

  factory EntitlementsPlan.porPlan(TipoPlanSuscripcion plan) {
    return switch (plan) {
      TipoPlanSuscripcion.basico => const EntitlementsPlan(
          maxVehiculos: 1,
          maxSesionesActivas: 1,
          maxConsultasIaMes: 8,
          backupNube: true,
          reportePdf: false,
          alertasSwapCompletas: false,
          selloTaller: false,
        ),
      TipoPlanSuscripcion.plus => const EntitlementsPlan(
          maxVehiculos: 10,
          maxSesionesActivas: 10,
          maxConsultasIaMes: 30,
          backupNube: true,
          reportePdf: true,
          alertasSwapCompletas: true,
          selloTaller: false,
        ),
      TipoPlanSuscripcion.tallerPro => const EntitlementsPlan(
          maxVehiculos: 50,
          maxSesionesActivas: 50,
          maxConsultasIaMes: 150,
          backupNube: true,
          reportePdf: true,
          alertasSwapCompletas: true,
          selloTaller: true,
        ),
      TipoPlanSuscripcion.gratis => const EntitlementsPlan(
          maxVehiculos: 1,
          maxSesionesActivas: 1,
          maxConsultasIaMes: 0,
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
    final maxIa = json['maxConsultasIaMes'] as int?;
    return EntitlementsPlan(
      maxVehiculos: (maxV == null || maxV <= 0) ? null : maxV,
      maxSesionesActivas: (maxS == null || maxS <= 0) ? null : maxS,
      maxConsultasIaMes: (maxIa == null || maxIa < 0) ? 0 : maxIa,
      backupNube: json['backupNube'] == true,
      reportePdf: json['reportePdf'] == true,
      alertasSwapCompletas: json['alertasSwapCompletas'] == true,
      selloTaller: json['selloTaller'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
        'maxVehiculos': maxVehiculos ?? 0,
        'maxSesionesActivas': maxSesionesActivas ?? 0,
        'maxConsultasIaMes': maxConsultasIaMes,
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
    this.emailVerificado = false,
    this.esAdmin = false,
    required this.plan,
    required this.ciclo,
    required this.vehiculoIds,
    required this.entitlements,
    this.suscripcion,
  });

  final String id;
  final String email;
  final String nombre;
  final bool emailVerificado;
  final bool esAdmin;
  final TipoPlanSuscripcion plan;
  final CicloFacturacion ciclo;
  final List<String> vehiculoIds;
  final EntitlementsPlan entitlements;

  /// Suscripción de pago (Mercado Pago / tienda) si la cuenta tiene una.
  final SuscripcionUsuario? suscripcion;

  factory CuentaUsuario.fromJson(Map<String, dynamic> json) {
    final plan = TipoPlanSuscripcion.fromApi(json['plan'] as String?);
    final entJson = json['entitlements'];
    final susJson = json['suscripcion'];
    return CuentaUsuario(
      id: (json['id'] as String?) ?? '',
      email: (json['email'] as String?) ?? '',
      nombre: (json['nombre'] as String?) ?? '',
      emailVerificado: json['emailVerificado'] == true,
      esAdmin: json['esAdmin'] == true,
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
        'emailVerificado': emailVerificado,
        if (esAdmin) 'esAdmin': true,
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

/// Precios de respaldo offline en COP; en runtime se actualizan desde `/api/planes`.
class CatalogoPlanes {
  static const int precioBasicoMensualCop = 5900;
  static const int precioBasicoAnualCop = 49900;
  static const int equivalenteBasicoMensualAnualCop = 4158;

  static const int precioPlusMensualCop = 14900;
  static const int precioPlusAnualCop = 119000;
  static const int equivalentePlusMensualAnualCop = 9917;

  static const int precioTallerMensualCop = 59900;
  static const int precioTallerAnualCop = 549000;
  static const int equivalenteTallerMensualAnualCop = 45750;
}

/// Oferta de un plan individual publicada por `GET /api/planes`.
class OfertaPlanRemota {
  const OfertaPlanRemota({
    required this.plan,
    required this.nombre,
    required this.mensualCop,
    required this.anualCop,
    required this.equivalenteMensualAnualCop,
    required this.entitlements,
  });

  final TipoPlanSuscripcion plan;
  final String nombre;
  final int mensualCop;
  final int anualCop;
  final int equivalenteMensualAnualCop;
  final EntitlementsPlan entitlements;

  factory OfertaPlanRemota.fromJson(Map<String, dynamic> json) {
    final plan = TipoPlanSuscripcion.fromApi(json['plan'] as String?);
    final entJson = json['entitlements'];
    return OfertaPlanRemota(
      plan: plan,
      nombre: (json['nombre'] as String?) ?? plan.label,
      mensualCop: (json['mensualCop'] as num?)?.round() ?? 0,
      anualCop: (json['anualCop'] as num?)?.round() ?? 0,
      equivalenteMensualAnualCop:
          (json['equivalenteMensualAnualCop'] as num?)?.round() ?? 0,
      entitlements: entJson is Map<String, dynamic>
          ? EntitlementsPlan.fromJson(entJson)
          : EntitlementsPlan.porPlan(plan),
    );
  }

  Map<String, dynamic> toJson() => {
        'plan': plan.apiValue,
        'nombre': nombre,
        'mensualCop': mensualCop,
        'anualCop': anualCop,
        'equivalenteMensualAnualCop': equivalenteMensualAnualCop,
        'entitlements': entitlements.toJson(),
      };
}

/// Catálogo remoto completo de planes, precios y límites (con fallback offline).
class CatalogoRemotoPlanes {
  const CatalogoRemotoPlanes(this.planes);

  final Map<TipoPlanSuscripcion, OfertaPlanRemota> planes;

  factory CatalogoRemotoPlanes.porDefecto() {
    return CatalogoRemotoPlanes({
      TipoPlanSuscripcion.gratis: OfertaPlanRemota(
        plan: TipoPlanSuscripcion.gratis,
        nombre: TipoPlanSuscripcion.gratis.label,
        mensualCop: 0,
        anualCop: 0,
        equivalenteMensualAnualCop: 0,
        entitlements: EntitlementsPlan.porPlan(TipoPlanSuscripcion.gratis),
      ),
      TipoPlanSuscripcion.basico: OfertaPlanRemota(
        plan: TipoPlanSuscripcion.basico,
        nombre: TipoPlanSuscripcion.basico.label,
        mensualCop: CatalogoPlanes.precioBasicoMensualCop,
        anualCop: CatalogoPlanes.precioBasicoAnualCop,
        equivalenteMensualAnualCop:
            CatalogoPlanes.equivalenteBasicoMensualAnualCop,
        entitlements: EntitlementsPlan.porPlan(TipoPlanSuscripcion.basico),
      ),
      TipoPlanSuscripcion.plus: OfertaPlanRemota(
        plan: TipoPlanSuscripcion.plus,
        nombre: TipoPlanSuscripcion.plus.label,
        mensualCop: CatalogoPlanes.precioPlusMensualCop,
        anualCop: CatalogoPlanes.precioPlusAnualCop,
        equivalenteMensualAnualCop:
            CatalogoPlanes.equivalentePlusMensualAnualCop,
        entitlements: EntitlementsPlan.porPlan(TipoPlanSuscripcion.plus),
      ),
      TipoPlanSuscripcion.tallerPro: OfertaPlanRemota(
        plan: TipoPlanSuscripcion.tallerPro,
        nombre: TipoPlanSuscripcion.tallerPro.label,
        mensualCop: CatalogoPlanes.precioTallerMensualCop,
        anualCop: CatalogoPlanes.precioTallerAnualCop,
        equivalenteMensualAnualCop:
            CatalogoPlanes.equivalenteTallerMensualAnualCop,
        entitlements: EntitlementsPlan.porPlan(TipoPlanSuscripcion.tallerPro),
      ),
    });
  }

  factory CatalogoRemotoPlanes.fromJson(Map<String, dynamic> json) {
    final base = Map<TipoPlanSuscripcion, OfertaPlanRemota>.from(
      CatalogoRemotoPlanes.porDefecto().planes,
    );
    final raw = json['planes'];
    if (raw is List) {
      for (final item in raw) {
        if (item is Map) {
          final oferta =
              OfertaPlanRemota.fromJson(Map<String, dynamic>.from(item));
          base[oferta.plan] = oferta;
        }
      }
    }
    return CatalogoRemotoPlanes(base);
  }

  Map<String, dynamic> toJson() => {
        'planes': planes.values.map((o) => o.toJson()).toList(),
      };

  OfertaPlanRemota oferta(TipoPlanSuscripcion plan) {
    return planes[plan] ?? CatalogoRemotoPlanes.porDefecto().planes[plan]!;
  }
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
