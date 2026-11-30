import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../../models/enums.dart';
import '../../../models/vehiculo.dart';
import '../../../theme/ios_theme.dart';
import '../../../utils/formato.dart';
import '../../../widgets/estado_plan.dart';
import '../../../widgets/ios_components.dart';
import '../../../widgets/vehiculo_avatar.dart';

/// Tarjeta Hero principal del vehículo activo con estilo iPhone limpio:
/// superficie neutra elevada, tipografía tabular y cero saturación de color.
class VehiculoHeroCard extends StatelessWidget {
  const VehiculoHeroCard({
    super.key,
    required this.vehiculo,
    required this.resumen,
    required this.onCambiarFoto,
    required this.onActualizarKm,
  });

  final Vehiculo vehiculo;
  final ResumenPlan resumen;
  final VoidCallback onCambiarFoto;
  final VoidCallback onActualizarKm;

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    final theme = Theme.of(context);
    final motor = vehiculo.motor;
    final trans = vehiculo.transmision;

    final swapDetalles = <String>[];
    if (!motor.esOriginal) {
      swapDetalles.add('Motor: ${motor.originalCodigo ?? '—'} → ${motor.codigo}');
    }
    if (!trans.esOriginal) {
      swapDetalles.add(
        'Transmisión: ${trans.originalCodigo ?? '—'} → ${trans.codigo}',
      );
    }
    for (final c in vehiculo.componentesExtra) {
      if (!c.esOriginal) {
        swapDetalles.add('${c.tipo.label}: ${c.originalCodigo ?? '—'} → ${c.codigo}');
      }
    }

    return IosGroupedCard(
      borderRadius: 22,
      child: Stack(
        children: [
          Positioned(
            right: -10,
            top: 8,
            child: IgnorePointer(
              child: VehiculoSiluetaFondo(
                vehiculo: vehiculo,
                color: cm.textPrimary,
                opacity: 0.055,
                width: 170,
                height: 82,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // ── Fila superior: Avatar/Foto + Nombre/Año/Placa ──
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Stack(
                      clipBehavior: Clip.none,
                      children: [
                        IosTactileTap(
                          onTap: onCambiarFoto,
                          child: Hero(
                            tag: 'vehiculo-icono-${vehiculo.id}',
                            child: VehiculoAvatar(
                              marca: vehiculo.marca,
                              vehiculo: vehiculo,
                              size: 66,
                              borderRadius: 16,
                            ),
                          ),
                        ),
                        Positioned(
                          bottom: -4,
                          right: -4,
                          child: Material(
                            color: cm.card,
                            shape: CircleBorder(
                              side: BorderSide(color: cm.hairline, width: 0.8),
                            ),
                            elevation: 1,
                            child: InkWell(
                              onTap: onCambiarFoto,
                              customBorder: const CircleBorder(),
                              child: Padding(
                                padding: const EdgeInsets.all(5),
                                child: Icon(
                                  CupertinoIcons.camera_fill,
                                  size: 13,
                                  color: cm.accent,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            vehiculo.nombreCompleto,
                            style: theme.textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              fontSize: 21,
                              letterSpacing: -0.4,
                            ),
                          ),
                          if (vehiculo.trim != null &&
                              vehiculo.trim!.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              vehiculo.trim!,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: cm.textSecondary,
                              ),
                            ),
                          ],
                          if (vehiculo.placa != null &&
                              vehiculo.placa!.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: cm.secondarySurface.withValues(alpha: 0.7),
                                borderRadius: BorderRadius.circular(7),
                              ),
                              child: Text(
                                vehiculo.placa!,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.8,
                                  color: cm.textPrimary,
                                ).tabular,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 16),
                const IosHairlineDivider(),
                const SizedBox(height: 14),

                // ── Odómetro protagonista + botón rápido Actualizar km ──
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Kilometraje actual',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: cm.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            formatearKm(vehiculo.kilometrajeActual),
                            style: theme.textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              fontSize: 24,
                              letterSpacing: -0.5,
                            ).tabular,
                          ),
                        ],
                      ),
                    ),
                    IosTactileTap(
                      onTap: onActualizarKm,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: cm.accentTint,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              CupertinoIcons.speedometer,
                              size: 15,
                              color: cm.accent,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'Actualizar',
                              style: TextStyle(
                                color: cm.accent,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),

                // ── Estado general del plan ──
                if (resumen.total > 0) ...[
                  const SizedBox(height: 14),
                  ResumenPlanPills(resumen: resumen),
                ],

                const SizedBox(height: 14),

                // ── Especificaciones clave en pills neutros ──
                Wrap(
                  spacing: 7,
                  runSpacing: 7,
                  children: [
                    _SpecPill(
                      icon: vehiculo.tipoVehiculo == TipoVehiculo.motocicleta
                          ? Icons.two_wheeler
                          : CupertinoIcons.car_detailed,
                      label: vehiculo.drivetrain.label,
                    ),
                    _SpecPill(
                      icon: CupertinoIcons.flame,
                      label: [
                        motor.codigo,
                        if (vehiculo.tipoVehiculo == TipoVehiculo.motocicleta &&
                            motor.cilindrada != null)
                          '${(motor.cilindrada! * 1000).round()} cc',
                        motor.tipoCombustible.label,
                      ].join(' · '),
                    ),
                    if (motor.potenciaHp != null || motor.torqueNm != null)
                      _SpecPill(
                        icon: CupertinoIcons.bolt,
                        label: [
                          if (motor.potenciaHp != null) '${motor.potenciaHp} HP',
                          if (motor.torqueNm != null) '${motor.torqueNm} Nm',
                        ].join(' · '),
                      ),
                    _SpecPill(
                      icon: CupertinoIcons.gear,
                      label: '${trans.codigo} · ${trans.tipo.label}',
                    ),
                    if (vehiculo.tieneSwap)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: cm.statusOk.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              CupertinoIcons.arrow_2_circlepath,
                              size: 13,
                              color: cm.statusOk,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Swap',
                              style: TextStyle(
                                color: cm.statusOk,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),

                if (swapDetalles.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: cm.secondarySurface.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Componentes modificados',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cm.statusOk,
                            fontWeight: FontWeight.w700,
                            fontSize: 11.5,
                          ),
                        ),
                        const SizedBox(height: 4),
                        for (final d in swapDetalles)
                          Text(
                            d,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: cm.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SpecPill extends StatelessWidget {
  const _SpecPill({
    required this.icon,
    required this.label,
  });

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: cm.secondarySurface.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: cm.textSecondary),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              color: cm.textPrimary,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ).tabular,
          ),
        ],
      ),
    );
  }
}
