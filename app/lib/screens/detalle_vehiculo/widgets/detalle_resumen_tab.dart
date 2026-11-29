import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../models/enums.dart';
import '../../../models/plan_mantenimiento.dart';
import '../../../models/vehiculo.dart';
import '../../../providers/providers.dart';
import '../../../theme/ios_theme.dart';
import '../../../utils/formato.dart';
import '../../../widgets/asistente_linea_base_dialog.dart';
import '../../../widgets/ios_components.dart';

/// Pestaña "Resumen" del vehículo: salud prioritaria, finanzas, pasaporte
/// digital e ingeniería de swaps en tarjetas agrupadas limpias.
class DetalleResumenTab extends ConsumerWidget {
  const DetalleResumenTab({
    super.key,
    required this.vehiculo,
    required this.planEvaluadoAsync,
    required this.onVerPlan,
    required this.onRegistrarItem,
  });

  final Vehiculo vehiculo;
  final AsyncValue<PlanEvaluado> planEvaluadoAsync;
  final VoidCallback onVerPlan;
  final ValueChanged<String> onRegistrarItem;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final analiticaAsync = ref.watch(analiticaVehiculoProvider(vehiculo.id));
    final kmPorDia = ref.watch(kmPorDiaProvider(vehiculo.id)).value;
    final evaluado = planEvaluadoAsync.value;
    final plan = evaluado?.plan;
    final alertas = plan?.alertasIngenieria ?? const [];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // ── Atención prioritaria (si hay ítems vencidos, próximos o sin registro) ──
        if (evaluado != null) _SeccionAtencionRapida(
          vehiculo: vehiculo,
          evaluado: evaluado,
          onVerPlan: onVerPlan,
          onRegistrarItem: onRegistrarItem,
        ),

        // ── Finanzas y Pasaporte Digital ──
        analiticaAsync.when(
          loading: () => const SizedBox.shrink(),
          error: (_, _) => const SizedBox.shrink(),
          data: (analitica) => _SeccionFinanzas(
            analitica: analitica,
            kmPorDia: kmPorDia,
          ),
        ),

        // ── Ingeniería del Swap y Puntos Críticos ──
        if (vehiculo.tieneSwap || alertas.isNotEmpty) ...[
          const SizedBox(height: 20),
          _SeccionIngenieriaSwap(alertas: alertas),
        ],
      ],
    );
  }
}

class _SeccionAtencionRapida extends StatelessWidget {
  const _SeccionAtencionRapida({
    required this.vehiculo,
    required this.evaluado,
    required this.onVerPlan,
    required this.onRegistrarItem,
  });

  final Vehiculo vehiculo;
  final PlanEvaluado evaluado;
  final VoidCallback onVerPlan;
  final ValueChanged<String> onRegistrarItem;

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    final urgentes = evaluado.itemsOrdenados
        .where((i) =>
            i.estado == EstadoItem.vencido || i.estado == EstadoItem.proximo)
        .take(3)
        .toList();

    final hayDesconocidos = evaluado.resumen.desconocidos > 0 &&
        evaluado.plan != null;

    if (urgentes.isEmpty && !hayDesconocidos) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          IosSectionHeader(
            title: 'Atención prioritaria',
            trailing: GestureDetector(
              onTap: onVerPlan,
              child: Text(
                'Ver plan completo',
                style: TextStyle(
                  color: cm.accent,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          IosGroupedCard(
            child: Column(
              children: [
                if (hayDesconocidos) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: cm.accentTint,
                            borderRadius: BorderRadius.circular(9),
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
                                style: Theme.of(context)
                                    .textTheme
                                    .titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                              Text(
                                'Configura cuándo se hicieron por última vez.',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        TextButton(
                          onPressed: () => AsistenteLineaBaseDialog.mostrar(
                            context,
                            vehiculo: vehiculo,
                            plan: evaluado.plan!,
                          ),
                          child: const Text('Configurar'),
                        ),
                      ],
                    ),
                  ),
                  if (urgentes.isNotEmpty) const IosHairlineDivider(indent: 58),
                ],
                for (var i = 0; i < urgentes.length; i++) ...[
                  if (i > 0) const IosHairlineDivider(indent: 46),
                  _FilaUrgente(
                    item: urgentes[i],
                    onTap: () => onRegistrarItem(urgentes[i].item.id),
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

class _FilaUrgente extends StatelessWidget {
  const _FilaUrgente({
    required this.item,
    required this.onTap,
  });

  final ItemPlanEvaluado item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    final esVencido = item.estado == EstadoItem.vencido;
    final color = esVencido ? cm.statusVencido : cm.statusProximo;

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.item.descripcion,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    item.textoDetalle,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: color,
                          fontWeight: FontWeight.w600,
                        ).tabular,
                  ),
                ],
              ),
            ),
            Icon(
              CupertinoIcons.chevron_right,
              size: 16,
              color: cm.textTertiary,
            ),
          ],
        ),
      ),
    );
  }
}

class _SeccionFinanzas extends StatelessWidget {
  const _SeccionFinanzas({
    required this.analitica,
    required this.kmPorDia,
  });

  final dynamic analitica;
  final double? kmPorDia;

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    final theme = Theme.of(context);
    final pctVerificado =
        analitica.porcentajeHistorialVerificado.clamp(0.0, 100.0) as double;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const IosSectionHeader(title: 'Finanzas y Pasaporte Digital'),
        IosGroupedCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Grilla 2x2 limpia con separadores hairline
              Row(
                children: [
                  Expanded(
                    child: _MetricaTile(
                      label: 'Costo por Km',
                      valor: analitica.costoPorKm != null
                          ? formatearCop(analitica.costoPorKm!)
                          : '—',
                      icon: CupertinoIcons.speedometer,
                      iconColor: cm.accent,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _MetricaTile(
                      label: 'Próx. Servicio',
                      valor: analitica.presupuestoProximoServicio != null
                          ? formatearCop(analitica.presupuestoProximoServicio!)
                          : '—',
                      icon: CupertinoIcons.doc_text,
                      iconColor: cm.statusProximo,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _MetricaTile(
                      label: 'Ritmo Promedio',
                      valor: kmPorDia != null
                          ? '${kmPorDia!.toStringAsFixed(0)} km/d'
                          : '—',
                      icon: CupertinoIcons.chart_bar_alt_fill,
                      iconColor: cm.statusOk,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _MetricaTile(
                      label: 'Total Invertido',
                      valor: formatearCop(analitica.costoTotal),
                      icon: CupertinoIcons.money_dollar_circle,
                      iconColor: cm.textSecondary,
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 14),
              const IosHairlineDivider(),
              const SizedBox(height: 14),

              // Pasaporte Digital
              Row(
                children: [
                  Icon(
                    CupertinoIcons.checkmark_shield_fill,
                    size: 20,
                    color: cm.accent,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Pasaporte Digital',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '${pctVerificado.toStringAsFixed(0)}% verificado',
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: cm.accent,
                    ).tabular,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: SizedBox(
                  height: 6,
                  width: double.infinity,
                  child: Stack(
                    children: [
                      ColoredBox(
                        color: cm.secondarySurface,
                        child: const SizedBox.expand(),
                      ),
                      FractionallySizedBox(
                        widthFactor: analitica.totalRegistros > 0
                            ? (pctVerificado / 100.0)
                            : 0.0,
                        child: ColoredBox(
                          color: cm.accent,
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '${analitica.registrosSelladosTaller} sellados taller · ${analitica.registrosConEvidencia} con evidencia',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cm.textSecondary,
                  fontSize: 12,
                ).tabular,
              ),

              if (analitica.costoAnualEstimado != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: cm.secondarySurface.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        CupertinoIcons.lightbulb,
                        size: 15,
                        color: cm.textSecondary,
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          analitica.esEstimadoSegunUso
                              ? 'Estimado anual: ~${formatearCop(analitica.costoAnualEstimado!)}/año (${analitica.explicacionCostoAnual}). Se ajusta con tus registros.'
                              : 'Costo anual estimado: ~${formatearCop(analitica.costoAnualEstimado!)}/año (${analitica.explicacionCostoAnual}).',
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 11.5,
                            color: cm.textSecondary,
                          ).tabular,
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
    );
  }
}

class _MetricaTile extends StatelessWidget {
  const _MetricaTile({
    required this.label,
    required this.valor,
    required this.icon,
    required this.iconColor,
  });

  final String label;
  final String valor;
  final IconData icon;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      decoration: BoxDecoration(
        color: cm.secondarySurface.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 13, color: iconColor),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cm.textSecondary,
                    fontSize: 11.5,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            valor,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
              fontSize: 16,
              color: cm.textPrimary,
            ).tabular,
          ),
        ],
      ),
    );
  }
}

class _SeccionIngenieriaSwap extends StatelessWidget {
  const _SeccionIngenieriaSwap({required this.alertas});

  final List<AlertaIngenieria> alertas;

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    final theme = Theme.of(context);

    final altas =
        alertas.where((a) => a.severidad == SeveridadIngenieria.alta).length;
    final medias =
        alertas.where((a) => a.severidad == SeveridadIngenieria.media).length;
    final recomendaciones = alertas
        .where((a) => a.severidad == SeveridadIngenieria.recomendacion)
        .length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const IosSectionHeader(
          title: 'Ingeniería del Swap y Puntos Críticos',
        ),
        if (altas > 0 || medias > 0 || recomendaciones > 0) ...[
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 10),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (altas > 0)
                  _MiniBadge(
                    color: cm.statusVencido,
                    label: '$altas riesgo alto',
                  ),
                if (medias > 0)
                  _MiniBadge(
                    color: cm.statusProximo,
                    label: '$medias atención media',
                  ),
                if (recomendaciones > 0)
                  _MiniBadge(
                    color: cm.accent,
                    label: '$recomendaciones upgrade',
                  ),
              ],
            ),
          ),
        ],
        if (alertas.isEmpty)
          IosGroupedCard(
            padding: const EdgeInsets.all(16),
            child: Text(
              'Sin cuellos de botella detectados para esta configuración técnica.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: cm.textSecondary,
              ),
            ),
          )
        else
          IosGroupedCard(
            child: Column(
              children: [
                for (var i = 0; i < alertas.length; i++) ...[
                  if (i > 0) const IosHairlineDivider(indent: 16),
                  _AlertaSwapRow(alerta: alertas[i]),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

class _MiniBadge extends StatelessWidget {
  const _MiniBadge({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

class _AlertaSwapRow extends StatelessWidget {
  const _AlertaSwapRow({required this.alerta});

  final AlertaIngenieria alerta;

  Color _color(CarMainColors cm) => switch (alerta.severidad) {
        SeveridadIngenieria.alta => cm.statusVencido,
        SeveridadIngenieria.media => cm.statusProximo,
        SeveridadIngenieria.recomendacion => cm.accent,
      };

  IconData _icono() => switch (alerta.severidad) {
        SeveridadIngenieria.alta => CupertinoIcons.exclamationmark_triangle_fill,
        SeveridadIngenieria.media => CupertinoIcons.info_circle_fill,
        SeveridadIngenieria.recomendacion => CupertinoIcons.arrow_up_right_circle_fill,
      };

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    final theme = Theme.of(context);
    final color = _color(cm);

    return Padding(
      padding: const EdgeInsets.all(15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(_icono(), size: 15, color: color),
                    const SizedBox(width: 6),
                    Text(
                      alerta.severidad.label,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: color,
                      ),
                    ),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: cm.secondarySurface.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    alerta.componenteAfectado,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: cm.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text(
            alerta.titulo,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            alerta.diagnostico,
            style: theme.textTheme.bodySmall?.copyWith(
              color: cm.textSecondary,
            ),
          ),
          if (alerta.recomendacionUpgrade != null &&
              alerta.recomendacionUpgrade!.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: cm.secondarySurface.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(CupertinoIcons.wrench_fill, size: 14, color: cm.accent),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      'Upgrade sugerido: ${alerta.recomendacionUpgrade!}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: cm.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
