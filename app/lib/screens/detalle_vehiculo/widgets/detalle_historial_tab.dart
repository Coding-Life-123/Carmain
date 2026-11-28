import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../models/enums.dart';
import '../../../models/registro_mantenimiento.dart';
import '../../../providers/providers.dart';
import '../../../theme/ios_theme.dart';
import '../../../utils/formato.dart';
import '../../../widgets/ios_components.dart';

/// Pestaña "Historial" del vehículo: línea de tiempo agrupada con formato
/// tabular y confirmación estilo iOS para eliminar registros.
class DetalleHistorialTab extends ConsumerWidget {
  const DetalleHistorialTab({
    super.key,
    required this.registrosAsync,
  });

  final AsyncValue<List<RegistroMantenimiento>> registrosAsync;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cm = context.cmColors;
    final theme = Theme.of(context);

    return registrosAsync.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(32),
        child: Center(child: CupertinoActivityIndicator(radius: 14)),
      ),
      error: (error, _) => IosGroupedCard(
        padding: const EdgeInsets.all(20),
        child: Text(
          'Error cargando historial: $error',
          style: TextStyle(color: cm.statusVencido),
        ),
      ),
      data: (registros) {
        if (registros.isEmpty) {
          return IosGroupedCard(
            padding: const EdgeInsets.all(28),
            child: Column(
              children: [
                Icon(
                  CupertinoIcons.clock,
                  size: 36,
                  color: cm.textTertiary,
                ),
                const SizedBox(height: 10),
                Text(
                  'Aún no hay mantenimientos registrados',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 4),
                Text(
                  'Toca "Registrar mantenimiento" para guardar el primer servicio.',
                  style: theme.textTheme.bodySmall,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          );
        }

        final ordenados = [...registros]
          ..sort((a, b) => b.fecha.compareTo(a.fecha));

        return IosGroupedCard(
          child: Column(
            children: [
              for (var i = 0; i < ordenados.length; i++) ...[
                if (i > 0) const IosHairlineDivider(indent: 54),
                _RegistroRow(registro: ordenados[i]),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _RegistroRow extends ConsumerWidget {
  const _RegistroRow({required this.registro});

  final RegistroMantenimiento registro;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cm = context.cmColors;
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 14, 8, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 30,
            height: 30,
            margin: const EdgeInsets.only(top: 2),
            decoration: BoxDecoration(
              color: cm.secondarySurface.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(
              CupertinoIcons.wrench_fill,
              size: 15,
              color: cm.accent,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        formatearFecha(registro.fecha),
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ).tabular,
                      ),
                    ),
                    _NivelVerificacionBadge(nivel: registro.nivelVerificacion),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  [
                    formatearKm(registro.kilometraje),
                    if (registro.costo != null) formatearCop(registro.costo!),
                    if (registro.taller != null && registro.taller!.isNotEmpty)
                      registro.taller!,
                  ].join(' · '),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cm.textSecondary,
                  ).tabular,
                ),
                if (registro.itemsRealizados.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 5,
                    children: [
                      for (final item in registro.itemsRealizados)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: cm.secondarySurface.withValues(alpha: 0.6),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            item.descripcion,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: cm.textPrimary,
                              fontSize: 11.5,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
                if (registro.notas != null && registro.notas!.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    registro.notas!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cm.textTertiary,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ],
              ],
            ),
          ),
          IconButton(
            icon: Icon(
              CupertinoIcons.trash,
              size: 17,
              color: cm.textTertiary,
            ),
            tooltip: 'Eliminar registro',
            onPressed: () => _confirmarEliminar(context, ref),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmarEliminar(BuildContext context, WidgetRef ref) async {
    final confirmar = await showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Eliminar registro'),
        content: const Text(
          '¿Deseas eliminar este registro de mantenimiento? El plan y las estadísticas se recalcularán automáticamente.',
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (confirmar == true) {
      await ref.read(eliminarRegistroProvider((
        registroId: registro.id,
        vehiculoId: registro.vehiculoId,
      )).future);
    }
  }
}

class _NivelVerificacionBadge extends StatelessWidget {
  const _NivelVerificacionBadge({required this.nivel});

  final NivelVerificacionHistorial nivel;

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    final (icon, color, label) = switch (nivel) {
      NivelVerificacionHistorial.selladoTaller => (
          CupertinoIcons.checkmark_seal_fill,
          cm.statusOk,
          'Sellado Taller',
        ),
      NivelVerificacionHistorial.conEvidencia => (
          CupertinoIcons.paperclip,
          cm.accent,
          'Documentado',
        ),
      NivelVerificacionHistorial.declarado => (
          CupertinoIcons.person,
          cm.textTertiary,
          'Declarado',
        ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
