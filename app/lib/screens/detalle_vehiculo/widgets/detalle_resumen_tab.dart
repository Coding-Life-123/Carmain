import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/vehiculo_repository.dart';
import '../../../database/database.dart';
import '../../../models/enums.dart';
import '../../../models/plan_mantenimiento.dart';
import '../../../models/vehiculo.dart';
import '../../../providers/providers.dart';
import '../../../theme/ios_theme.dart';
import '../../../utils/formato.dart';
import '../../../utils/proyeccion_uso.dart';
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
    final cm = context.cmColors;
    final theme = Theme.of(context);
    final analiticaAsync = ref.watch(analiticaVehiculoProvider(vehiculo.id));
    final ritmoUso = ref.watch(ritmoUsoProvider(vehiculo.id)).value;
    final kmPorDia = ritmoUso?.kmPorDia;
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

        // ── Obligaciones legales (M-5): SOAT / RTM / rodamiento ──
        _SeccionObligaciones(vehiculo: vehiculo),

        // ── Proyección de uso calibrada (odómetro o cambios de aceite) ──
        _SeccionTuUso(
          vehiculo: vehiculo,
          plan: plan,
          ritmoUso: ritmoUso,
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

        // ── M-7: sugerencia proactiva de uso severo ──
        if (vehiculo.tipoUso == TipoUso.normal &&
            kmPorDia != null &&
            kmPorDia > 60) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: cm.statusProximo.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: cm.statusProximo.withValues(alpha: 0.3),
                width: 0.7,
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  CupertinoIcons.question_circle_fill,
                  size: 16,
                  color: cm.statusProximo,
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    'Vas a ~${kmPorDia.toStringAsFixed(0)} km/día. Si '
                    'remolcas, circulas por vías destapadas o haces muchos '
                    'trayectos cortos, considera marcar "uso severo" al '
                    'editar el vehículo: los intervalos se acortan a lo que '
                    'recomienda el fabricante para ese régimen.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cm.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],

        // ── Ingeniería del Swap y Puntos Críticos ──
        if (vehiculo.tieneSwap || alertas.isNotEmpty) ...[
          const SizedBox(height: 20),
          _SeccionIngenieriaSwap(alertas: alertas),
        ],
      ],
    );
  }
}

/// Sección de obligaciones legales con vencimiento (M-5): SOAT, RTM,
/// rodamiento. Multas reales por dejarlos vencer — con recordatorio en
/// notificaciones a 30 días y al vencer.
class _SeccionObligaciones extends ConsumerWidget {
  const _SeccionObligaciones({required this.vehiculo});

  final Vehiculo vehiculo;

  static const _tipos = {
    'soat': 'SOAT',
    'rtm': 'Revisión técnico-mecánica',
    'rodamiento': 'Impuesto de rodamiento',
    'otro': 'Otra obligación',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cm = context.cmColors;
    final theme = Theme.of(context);
    final obligAsync = ref.watch(obligacionesProvider(vehiculo.id));
    final obligaciones = obligAsync.value ?? const <ObligacionRow>[];
    final ahora = DateTime.now();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 20),
        Row(
          children: [
            const Expanded(child: IosSectionHeader(title: 'Obligaciones legales')),
            GestureDetector(
              onTap: () => _agregarOEditar(context, ref),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: cm.accentTint,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(CupertinoIcons.add, size: 13, color: cm.accent),
                    const SizedBox(width: 3),
                    Text(
                      'Agregar',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: cm.accent,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        if (obligaciones.isEmpty)
          Text(
            'Registra SOAT, RTM y rodamiento: te avisamos 30 días antes '
            'de que venzan.',
            style: theme.textTheme.bodySmall?.copyWith(color: cm.textSecondary),
          )
        else
          IosGroupedCard(
            child: Column(
              children: [
                for (var i = 0; i < obligaciones.length; i++) ...[
                  if (i > 0) const IosHairlineDivider(indent: 16),
                  _filaObligacion(
                    context,
                    ref,
                    theme,
                    cm,
                    obligaciones[i],
                    ahora,
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _filaObligacion(
    BuildContext context,
    WidgetRef ref,
    ThemeData theme,
    dynamic cm,
    ObligacionRow ob,
    DateTime ahora,
  ) {
    final dias = ob.venceEn.difference(ahora).inDays;
    final vencida = dias < 0;
    final proxima = !vencida && dias <= 30;
    final color = vencida
        ? cm.statusVencido
        : proxima
            ? cm.statusProximo
            : cm.statusOk;

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14),
      leading: Icon(
        vencida
            ? CupertinoIcons.exclamationmark_circle_fill
            : CupertinoIcons.doc_checkmark,
        color: color,
        size: 20,
      ),
      title: Text(
        _tipos[ob.tipo] ?? 'Obligación',
        style: theme.textTheme.bodyMedium
            ?.copyWith(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        vencida
            ? 'Venció el ${formatearFecha(ob.venceEn)} (hace ${-dias} días)'
            : 'Vence el ${formatearFecha(ob.venceEn)} '
                '(${dias == 0 ? 'hoy' : 'en $dias días'})',
        style: theme.textTheme.bodySmall?.copyWith(color: color),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            onTap: () => _agregarOEditar(context, ref, existente: ob),
            child: Icon(CupertinoIcons.pencil, size: 16, color: cm.textTertiary),
          ),
          const SizedBox(width: 12),
          GestureDetector(
            onTap: () async {
              await ref.read(repositoryProvider).deleteObligacion(ob.id);
              ref.invalidate(obligacionesProvider(vehiculo.id));
            },
            child: Icon(CupertinoIcons.trash, size: 16, color: cm.textTertiary),
          ),
        ],
      ),
    );
  }

  Future<void> _agregarOEditar(
    BuildContext context,
    WidgetRef ref, {
    ObligacionRow? existente,
  }) async {
    var tipoSel = existente?.tipo ?? 'soat';
    DateTime vence = existente?.venceEn ??
        DateTime.now().add(const Duration(days: 365));
    final notasCtrl = TextEditingController(text: existente?.notas ?? '');

    final confirmo = await showCupertinoDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setState) => CupertinoAlertDialog(
          title:
              Text(existente == null ? 'Nueva obligación' : 'Editar obligación'),
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: double.infinity,
                child: CupertinoSlidingSegmentedControl<String>(
                  groupValue: tipoSel,
                  children: {
                    for (final entry in _tipos.entries)
                      entry.key: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Text(
                          entry.key == 'rtm'
                              ? 'RTM'
                              : entry.key == 'soat'
                                  ? 'SOAT'
                                  : entry.key == 'rodamiento'
                                      ? 'Rod.'
                                      : 'Otra',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                  },
                  onValueChanged: (v) {
                    if (v != null) setState(() => tipoSel = v);
                  },
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'Vence: ${vence.day}/${vence.month}/${vence.year}',
                style: const TextStyle(fontSize: 13),
              ),
              CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: () async {
                  final picked = await showDatePicker(
                    context: dialogContext,
                    initialDate: vence,
                    firstDate: DateTime(2020),
                    lastDate: DateTime(2100),
                  );
                  if (picked != null) setState(() => vence = picked);
                },
                child: const Text('Cambiar fecha de vencimiento'),
              ),
              const SizedBox(height: 4),
              CupertinoTextField(
                controller: notasCtrl,
                placeholder: 'Nota (opcional): aseguradora, póliza…',
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
              ),
            ],
          ),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancelar'),
            ),
            CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Guardar'),
            ),
          ],
        ),
      ),
    );

    if (confirmo != true) return;
    await ref.read(repositoryProvider).saveObligacion(
          id: existente?.id ?? VehiculoRepository.newId(),
          vehiculoId: vehiculo.id,
          tipo: tipoSel,
          venceEn: vence,
          notas: notasCtrl.text.trim().isEmpty ? null : notasCtrl.text.trim(),
        );
    ref.invalidate(obligacionesProvider(vehiculo.id));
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

              // M-10: comparación contra el promedio del segmento del vehículo.
              if (analitica.pctVsSegmento != null &&
                  analitica.pctVsSegmento!.abs() >= 5) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: (analitica.pctVsSegmento! > 0
                            ? cm.statusVencido
                            : cm.statusOk)
                        .withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        analitica.pctVsSegmento! > 0
                            ? CupertinoIcons.arrow_up_circle
                            : CupertinoIcons.arrow_down_circle,
                        size: 15,
                        color: analitica.pctVsSegmento! > 0
                            ? cm.statusVencido
                            : cm.statusOk,
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          analitica.pctVsSegmento! > 0
                              ? 'Gastas ${analitica.pctVsSegmento!.abs().toStringAsFixed(0)}% más al año que el promedio de tu segmento (${analitica.segmentoVehiculo?.name ?? 'segmento'}).'
                              : 'Gastas ${analitica.pctVsSegmento!.abs().toStringAsFixed(0)}% menos al año que el promedio de tu segmento (${analitica.segmentoVehiculo?.name ?? 'segmento'}).',
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 11.5,
                            color: cm.textSecondary,
                          ),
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

/// Tarjeta "Tu uso": muestra el ritmo diario de conducción (odómetro o
/// cambios de aceite) junto a las fechas proyectadas del próximo aceite y el
/// siguiente servicio general.
class _SeccionTuUso extends StatelessWidget {
  const _SeccionTuUso({
    required this.vehiculo,
    required this.plan,
    required this.ritmoUso,
  });

  final Vehiculo vehiculo;
  final PlanMantenimiento? plan;
  final RitmoUso? ritmoUso;

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    final theme = Theme.of(context);
    final ahora = DateTime.now();
    final ritmo = ritmoUso;

    final proyeccion = ritmo == null
        ? null
        : calcularProyeccionServicios(
            plan: plan,
            kmActual: vehiculo.kilometrajeActual,
            tipoUso: vehiculo.tipoUso,
            kmPorDia: ritmo.kmPorDia,
            ahora: ahora,
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 20),
        const IosSectionHeader(title: 'Tu uso'),
        IosGroupedCard(
          padding: const EdgeInsets.all(16),
          child: ritmo == null
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      CupertinoIcons.speedometer,
                      size: 18,
                      color: cm.textTertiary,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Actualiza tu kilometraje o registra tus cambios de aceite para predecir fechas.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: cm.textSecondary,
                        ),
                      ),
                    ),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: cm.accentTint,
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Icon(
                            CupertinoIcons.chart_bar_alt_fill,
                            size: 17,
                            color: cm.accent,
                          ),
                        ),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '~${ritmo.kmPorDia.round()} km/día',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: cm.textPrimary,
                                ).tabular,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                ritmo.fuente == 'aceite'
                                    ? 'Calculado con tus últimos ${ritmo.segmentos + 1} cambios de aceite'
                                    : 'Según tus lecturas de odómetro',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: cm.textSecondary,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (proyeccion?.aceite != null) ...[
                      const SizedBox(height: 12),
                      const IosHairlineDivider(),
                      const SizedBox(height: 10),
                      _lineaProyeccionAceite(theme, cm, proyeccion!.aceite!),
                    ],
                    if (proyeccion?.siguienteGeneral != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Después: ${proyeccion!.siguienteGeneral!.item.descripcion} ~${formatearDiaMesCorto(proyeccion.siguienteGeneral!.fechaEstimada)}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: cm.textSecondary,
                          fontSize: 12.5,
                        ).tabular,
                      ),
                    ],
                  ],
                ),
        ),
      ],
    );
  }

  Widget _lineaProyeccionAceite(
    ThemeData theme,
    CarMainColors cm,
    ProyeccionItem aceite,
  ) {
    final String texto;
    if (aceite.diasRestantes > 0) {
      final fechaTxt = formatearDiaMesCorto(aceite.fechaEstimada);
      final parteKm = aceite.proximoKm != null
          ? ' o a ${formatearNumero(aceite.proximoKm!)} km — lo que ocurra primero'
          : '';
      texto =
          'Próximo cambio de aceite: ~$fechaTxt (en ~${aceite.diasRestantes} días)$parteKm';
    } else {
      final parteKm = aceite.proximoKm != null
          ? ' (${formatearKm(aceite.proximoKm!)})'
          : '';
      texto = 'Próximo cambio de aceite: ya cumple intervalo$parteKm';
    }

    return Text(
      texto,
      style: theme.textTheme.bodySmall?.copyWith(
        color: cm.textPrimary,
        fontWeight: FontWeight.w600,
        fontSize: 13,
      ).tabular,
    );
  }
}
