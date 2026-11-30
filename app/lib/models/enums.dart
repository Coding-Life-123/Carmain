import 'package:json_annotation/json_annotation.dart';

/// Tipo general de vehículo soportado por la app.
enum TipoVehiculo {
  automovil('Carro / Camioneta'),
  motocicleta('Motocicleta');

  const TipoVehiculo(this.label);
  final String label;
}

/// Tipo de tracción del vehículo o transmisión secundaria en motos.
///
/// IMPORTANTE: el orden de los valores existentes (`0..3`) NO debe alterarse
/// porque SQLite persiste `Drivetrain.index`. Los modos de moto van al final.
enum Drivetrain {
  fwd('FWD', 'FWD'),
  rwd('RWD', 'RWD'),
  awd('AWD', 'AWD'),
  fourWd('4WD', '4WD'),
  cadena('Cadena', 'CADENA'),
  correa('Correa', 'CORREA'),
  cardan('Cardán', 'CARDAN');

  const Drivetrain(this.label, this.apiValue);
  final String label;

  /// Valor canónico ASCII usado en el contrato HTTP/JSON con el backend Go.
  final String apiValue;

  static List<Drivetrain> paraTipo(TipoVehiculo tipo) => switch (tipo) {
        TipoVehiculo.automovil => const [fwd, rwd, awd, fourWd],
        TipoVehiculo.motocicleta => const [cadena, correa, cardan],
      };

  static Drivetrain defectoParaTipo(TipoVehiculo tipo) => switch (tipo) {
        TipoVehiculo.automovil => fwd,
        TipoVehiculo.motocicleta => cadena,
      };
}

/// Tipo de componente principal del vehículo.
enum TipoComponente {
  motor('Motor'),
  transmision('Transmisión'),
  diferencial('Diferencial'),
  transferCase('Transfer Case'),
  frenos('Frenos'),
  suspension('Suspensión'),
  otro('Otro');

  const TipoComponente(this.label);
  final String label;
}

/// Origen del componente (original de fábrica, swap, o personalizado).
enum FuenteComponente {
  oem('OEM'),
  swap('Swap'),
  personalizado('Personalizado');

  const FuenteComponente(this.label);
  final String label;
}

/// Categoría de mantenimiento.
enum CategoriaMantenimiento {
  motor('Motor'),
  transmision('Transmisión'),
  frenos('Frenos'),
  refrigeracion('Refrigeración'),
  diferencial('Diferencial / Transfer'),
  suspension('Suspensión / Dirección'),
  neumaticos('Neumáticos'),
  electrico('Eléctrico'),
  escape('Escape'),
  inspeccion('Inspección General');

  const CategoriaMantenimiento(this.label);
  final String label;
}

/// Nivel de confianza del intervalo de mantenimiento según la fuente.
enum NivelConfianza {
  alta('Alta'),
  media('Media'),
  baja('Baja');

  const NivelConfianza(this.label);
  final String label;
}

/// Tipo de uso del vehículo (afecta los intervalos).
enum TipoUso {
  normal('Normal'),
  severo('Severo');

  const TipoUso(this.label);
  final String label;
}

/// Tipo de combustible del motor.
enum TipoCombustible {
  gasolina('Gasolina'),
  diesel('Diésel'),
  hibrido('Híbrido'),
  electrico('Eléctrico'),
  gas('Gas');

  const TipoCombustible(this.label);
  final String label;
}

/// Tipo de transmisión.
enum TipoTransmision {
  manual('Manual'),
  automatica('Automática'),
  cvt('CVT'),
  dct('DCT'),
  automatedManual('Automatizada');

  const TipoTransmision(this.label);
  final String label;
}

/// Fuente del plan de mantenimiento generado.
enum FuentePlan {
  oem('OEM'),
  web('Web'),

  /// Viaja como 'ia' en JSON — contrato con el backend Go.
  @JsonValue('ia')
  iaInferida('IA'),

  /// Servicio o plan incorporado directamente desde la propuesta de un taller.
  @JsonValue('taller')
  taller('Taller'),

  /// Intervalo ajustado manualmente por el dueño (M-6): el plan IA es una
  /// hipótesis; el contexto local del usuario y su mecánico manda.
  @JsonValue('usuario')
  usuario('Ajustado por ti');

  const FuentePlan(this.label);
  final String label;
}

/// Tipo de recordatorio.
enum TipoRecordatorio {
  proximoMantenimiento('Próximo mantenimiento'),
  actualizarKilometraje('Actualizar kilometraje');

  const TipoRecordatorio(this.label);
  final String label;
}

/// Severidad de un punto crítico o cuello de botella detectado en swaps.
enum SeveridadIngenieria {
  @JsonValue('alta')
  alta('Riesgo Mecánico Alto'),
  @JsonValue('media')
  media('Atención Térmica / Fluidos'),
  @JsonValue('recomendacion')
  recomendacion('Mejora Recomendada');

  const SeveridadIngenieria(this.label);
  final String label;
}

/// Vector cinemático o térmico de estrés en un swap.
enum VectorEstresSwap {
  @JsonValue('torqueDiferencial')
  torqueDiferencial('Diferencial y Semiejes'),
  @JsonValue('limiteTransmision')
  limiteTransmision('Transmisión y Embrague'),
  @JsonValue('disipacionTermica')
  disipacionTermica('Disipación Térmica'),
  @JsonValue('frenadoMasa')
  frenadoMasa('Frenos y Masa Frontal'),
  @JsonValue('alimentacionCombustible')
  alimentacionCombustible('Alimentación de Combustible'),
  @JsonValue('soportesNvh')
  soportesNvh('Soportes y Subchasis');

  const VectorEstresSwap(this.label);
  final String label;
}

/// Nivel de confianza o verificación de un registro de mantenimiento en el pasaporte digital.
enum NivelVerificacionHistorial {
  @JsonValue('declarado')
  declarado('Nivel 1 · Declarado por usuario'),
  @JsonValue('conEvidencia')
  conEvidencia('Nivel 2 · Documentado con evidencia'),
  @JsonValue('selladoTaller')
  selladoTaller('Nivel 3 · Sellado por taller');

  const NivelVerificacionHistorial(this.label);
  final String label;
}
