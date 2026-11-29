import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../models/enums.dart';
import '../../../models/plan_mantenimiento.dart';
import '../../../models/vehiculo.dart';
import '../../../providers/providers.dart';
import '../../../theme/ios_theme.dart';
import '../../../utils/formato.dart';
import '../../../widgets/asistente_linea_base_dialog.dart';
import '../../../widgets/estado_plan.dart';
import '../../../widgets/ios_components.dart';

enum _FiltroPlan { todos, urgentes, alDia, sinRegistro }

/// Pestaña "Plan" del vehículo: lista agrupada estilo iOS con barras de
/// desgaste animadas sin reinicios y toque rápido para registrar servicio.
class DetallePlanTab extends StatefulWidget {
  const DetallePlanTab({
    super.key,
    required this.vehiculo,
    required this.planEvaluadoAsync,
    required this.onRegistrarItem,
  });

  final Vehiculo vehiculo;
  final AsyncValue<PlanEvaluado> planEvaluadoAsync;
  final ValueChanged<String> onRegistrarItem;

  @override
  State<DetallePlanTab> createState() => _DetallePlanTabState();
}

class _DetallePlanTabState extends State<DetallePlanTab> {
  _FiltroPlan _filtro = _FiltroPlan.todos;

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    final theme = Theme.of(context);

    return widget.planEvaluadoAsync.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(32),
        child: Center(child: CupertinoActivityIndicator(radius: 14)),
      ),
      error: (error, _) => IosGroupedCard(
        padding: const EdgeInsets.all(20),
        child: Text(
          'Error cargando el plan: $error',
          style: TextStyle(color: cm.statusVencido),
        ),
      ),
      data: (evaluado) {
        final plan = evaluado.plan;
        if (plan == null || evaluado.itemsOrdenados.isEmpty) {
          return IosGroupedCard(
            padding: const EdgeInsets.all(24),
            child: Center(
              child: Text(
                'Sin plan de mantenimiento asignado.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: cm.textSecondary,
                ),
              ),
            ),
          );
        }

        final filtrados = evaluado.itemsOrdenados.where((e) {
          return switch (_filtro) {
            _FiltroPlan.todos => true,
            _FiltroPlan.urgentes =>
              e.estado == EstadoItem.vencido || e.estado == EstadoItem.proximo,
            _FiltroPlan.alDia => e.estado == EstadoItem.ok,
            _FiltroPlan.sinRegistro => e.estado == EstadoItem.desconocido,
          };
        }).toList();

        final tieneItemsBajaConfianza = evaluado.itemsOrdenados.any(
          (e) =>
              e.item.confianza == NivelConfianza.baja ||
              e.item.fuente == FuentePlan.iaInferida,
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (tieneItemsBajaConfianza) ...[
              IosGroupedCard(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                borderColor: cm.statusProximo.withValues(alpha: 0.35),
                child: Row(
                  children: [
                    Icon(
                      CupertinoIcons.info_circle_fill,
                      size: 17,
                      color: cm.statusProximo,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Plan estimado por IA: verifica los intervalos críticos con tu manual o taller.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: cm.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            // Banner de asistente de línea base si hay ítems sin registro
            if (evaluado.resumen.desconocidos > 0) ...[
              IosGroupedCard(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: cm.accentTint,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        CupertinoIcons.slider_horizontal_3,
                        size: 17,
                        color: cm.accent,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${evaluado.resumen.desconocidos} ítems sin registro',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            'Configura cuándo se hicieron por última vez.',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    TextButton(
                      onPressed: () => AsistenteLineaBaseDialog.mostrar(
                        context,
                        vehiculo: widget.vehiculo,
                        plan: plan,
                      ),
                      child: const Text('Configurar'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
            ],

            // Filtros rápidos horizontales estilo iOS
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _FilterPill(
                    label: 'Todos (${evaluado.itemsOrdenados.length})',
                    selected: _filtro == _FiltroPlan.todos,
                    onTap: () => _setFiltro(_FiltroPlan.todos),
                  ),
                  const SizedBox(width: 8),
                  _FilterPill(
                    label:
                        'Urgentes (${evaluado.resumen.vencidos + evaluado.resumen.proximos})',
                    selected: _filtro == _FiltroPlan.urgentes,
                    onTap: () => _setFiltro(_FiltroPlan.urgentes),
                  ),
                  const SizedBox(width: 8),
                  _FilterPill(
                    label: 'Al día (${evaluado.resumen.alDia})',
                    selected: _filtro == _FiltroPlan.alDia,
                    onTap: () => _setFiltro(_FiltroPlan.alDia),
                  ),
                  if (evaluado.resumen.desconocidos > 0) ...[
                    const SizedBox(width: 8),
                    _FilterPill(
                      label: 'Sin registro (${evaluado.resumen.desconocidos})',
                      selected: _filtro == _FiltroPlan.sinRegistro,
                      onTap: () => _setFiltro(_FiltroPlan.sinRegistro),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),

            if (filtrados.isEmpty)
              IosGroupedCard(
                padding: const EdgeInsets.all(24),
                child: Center(
                  child: Text(
                    'No hay ítems en esta categoría.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: cm.textSecondary,
                    ),
                  ),
                ),
              )
            else
              IosGroupedCard(
                child: Column(
                  children: [
                    for (var i = 0; i < filtrados.length; i++) ...[
                      if (i > 0) const IosHairlineDivider(indent: 16),
                      _PlanItemRow(
                        evaluado: filtrados[i],
                        tipoUso: widget.vehiculo.tipoUso,
                        onTap: () =>
                            widget.onRegistrarItem(filtrados[i].item.id),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  void _setFiltro(_FiltroPlan filtro) {
    if (_filtro == filtro) return;
    HapticFeedback.selectionClick();
    setState(() => _filtro = filtro);
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? cm.accentTint : cm.card,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected ? cm.accent : cm.hairline,
            width: selected ? 1.1 : 0.6,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: selected ? cm.accent : cm.textSecondary,
          ).tabular,
        ),
      ),
    );
  }
}

class _PlanItemRow extends StatelessWidget {
  const _PlanItemRow({
    required this.evaluado,
    required this.tipoUso,
    required this.onTap,
  });

  final ItemPlanEvaluado evaluado;
  final dynamic tipoUso;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    final theme = Theme.of(context);
    final item = evaluado.item;
    final visual = estadoVisual(evaluado.estado, theme.colorScheme);

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    item.descripcion,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      fontSize: 15,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                EstadoPill(estado: evaluado.estado, dense: true),
              ],
            ),
            if (item.esVigilanciaSwap || evaluado.urgente) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                children: [
                  if (item.esVigilanciaSwap)
                    _TagChip(
                      icon: CupertinoIcons.shield_lefthalf_fill,
                      label: 'Swap',
                      color: cm.statusOk,
                    ),
                  if (evaluado.urgente)
                    _TagChip(
                      icon: CupertinoIcons.exclamationmark_circle,
                      label: 'Urgente',
                      color: cm.statusVencido,
                    ),
                ],
              ),
            ],
            const SizedBox(height: 10),
            // Barra de progreso fluida que no se reinicia desde 0.0 en rebuilds.
            RepaintBoundary(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: SizedBox(
                  height: 5,
                  width: double.infinity,
                  child: Stack(
                    children: [
                      ColoredBox(
                        color: visual.color.withValues(alpha: 0.14),
                        child: const SizedBox.expand(),
                      ),
                      AnimatedFractionallySizedBox(
                        duration: const Duration(milliseconds: 300),
                        curve: Curves.easeOutCubic,
                        alignment: Alignment.centerLeft,
                        widthFactor: evaluado.progreso.clamp(0.0, 1.0),
                        child: ColoredBox(
                          color: visual.color,
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    evaluado.textoDetalle,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: visual.color,
                      fontWeight: FontWeight.w600,
                    ).tabular,
                  ),
                ),
                Text(
                  'cada ${formatearKm(item.intervaloEfectivoKm(tipoUso))}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cm.textSecondary,
                  ).tabular,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                Text(
                  item.categoria.label,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cm.textTertiary,
                    fontSize: 12,
                  ),
                ),
                if (item.ultimaVezKm != null)
                  Text(
                    '· Última vez: ${formatearKm(item.ultimaVezKm!)}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cm.textTertiary,
                      fontSize: 12,
                    ).tabular,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _TagChip extends StatelessWidget {
  const _TagChip({
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
