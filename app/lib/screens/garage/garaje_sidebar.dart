import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/plan_suscripcion.dart';
import '../../models/vehiculo.dart';
import '../../providers/providers.dart';
import '../../providers/suscripcion_providers.dart';
import '../../theme/ios_theme.dart';
import '../../utils/formato.dart';
import '../../widgets/estado_plan.dart';
import '../../widgets/ios_components.dart';
import '../../widgets/vehiculo_avatar.dart';
import '../cuenta/cuenta_screen.dart';
import '../planes/planes_screen.dart';

/// Filtro de estado de vehículos en el menú lateral de garaje.
enum FiltroEstadoDashboard { todos, pendientes, alDia }

/// Menú lateral de garaje (~88% del ancho de pantalla) estilo iPhone.
///
/// Muestra tarjetas compactas y ligeras (sin inundación de color) con búsqueda
/// en vivo, control segmentado deslizante y menú contextual estilo iOS.
class GarajeSidebar extends ConsumerStatefulWidget {
  const GarajeSidebar({
    super.key,
    required this.vehiculoActivoId,
    required this.onSeleccionarVehiculo,
    required this.onCrearVehiculo,
    required this.onEditarVehiculo,
    required this.onActualizarKm,
    required this.onEliminarVehiculo,
    this.onAbrirPlanes,
    this.onCerrar,
  });

  final String? vehiculoActivoId;
  final ValueChanged<Vehiculo> onSeleccionarVehiculo;
  final VoidCallback onCrearVehiculo;
  final ValueChanged<Vehiculo> onEditarVehiculo;
  final ValueChanged<Vehiculo> onActualizarKm;
  final ValueChanged<Vehiculo> onEliminarVehiculo;
  final VoidCallback? onAbrirPlanes;
  final VoidCallback? onCerrar;

  @override
  ConsumerState<GarajeSidebar> createState() => _GarajeSidebarState();
}

class _GarajeSidebarState extends ConsumerState<GarajeSidebar> {
  final _busquedaController = TextEditingController();
  FiltroEstadoDashboard _filtroEstado = FiltroEstadoDashboard.todos;

  @override
  void dispose() {
    _busquedaController.dispose();
    super.dispose();
  }

  /// Importa un backup de CarMain (.json) elegido por el usuario (M-2).
  Future<void> _importarBackup() async {
    HapticFeedback.lightImpact();
    try {
      final resultado = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
        withData: kIsWeb,
      );
      final archivo = resultado?.files.single;
      if (archivo == null) return;

      final servicio = ref.read(backupServiceProvider);
      final int importados;
      if (archivo.bytes != null) {
        importados = await servicio.importarBytes(archivo.bytes!);
      } else if (archivo.path != null) {
        importados = await servicio.importarArchivo(archivo.path!);
      } else {
        return;
      }

      ref.invalidate(vehiculosProvider);
      ref.invalidate(allPlanesMapProvider);

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$importados vehículo(s) importado(s)')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo importar: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    final theme = Theme.of(context);
    final garajeAsync = ref.watch(vehiculosGarajeProvider);
    final conexionAsync = ref.watch(conexionServidorProvider);
    final servidorUrl = ref.watch(servidorUrlProvider);
    final esServidorNoOficial = servidorUrl !=
        ServidorUrlNotifier.normalizar(ServidorUrlNotifier.urlPorDefecto);
    final isDark = theme.brightness == Brightness.dark;

    return Material(
      color: isDark ? const Color(0xFF0B0B0E) : const Color(0xFFF2F2F7),
      child: SafeArea(
        right: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── Header del Garaje ──
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 14, 10),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(9),
                    child: Image.asset(
                      'assets/images/logo_square.png',
                      width: 28,
                      height: 28,
                      cacheWidth: 84,
                      cacheHeight: 84,
                      fit: BoxFit.cover,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Mi Garaje',
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.5,
                      ),
                    ),
                  ),
                  _EstadoNubePill(
                    conexionAsync: conexionAsync,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      ref.invalidate(conexionServidorProvider);
                    },
                  ),
                  const SizedBox(width: 6),
                  _CircleIconButton(
                    icon: CupertinoIcons.person_crop_circle,
                    tooltip: 'Mi Cuenta',
                    onTap: () {
                      HapticFeedback.lightImpact();
                      widget.onCerrar?.call();
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const CuentaScreen(),
                        ),
                      );
                    },
                  ),
                  const SizedBox(width: 6),
                  if (widget.onCerrar != null)
                    _CircleIconButton(
                      icon: CupertinoIcons.xmark,
                      tooltip: 'Cerrar garaje',
                      onTap: widget.onCerrar!,
                    ),
                ],
              ),
            ),

            // ── Aviso persistente cuando apunta a un servidor personalizado (S-18) ──
            if (esServidorNoOficial)
              Container(
                margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: cm.statusVencido.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: cm.statusVencido.withValues(alpha: 0.35),
                    width: 0.7,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      CupertinoIcons.exclamationmark_triangle_fill,
                      size: 14,
                      color: cm.statusVencido,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Servidor personalizado activo (no oficial)',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: cm.statusVencido,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

            // ── Cuerpo con buscador, segmentado y lista ──
            Expanded(
              child: garajeAsync.when(
                loading: () => const Center(
                  child: CupertinoActivityIndicator(radius: 14),
                ),
                error: (error, _) => _SidebarErrorState(
                  message: error.toString(),
                  onReintentar: () => ref.invalidate(vehiculosProvider),
                ),
                data: (items) {
                  if (items.isEmpty) {
                    return _SidebarEmptyState(onCrear: widget.onCrearVehiculo);
                  }

                  final totalPendientes =
                      items.where((i) => i.tienePendientes).length;
                  final totalAlDia = items.length - totalPendientes;

                  final query = _busquedaController.text.trim().toLowerCase();
                  final filtrados = items.where((item) {
                    final v = item.vehiculo;
                    if (query.isNotEmpty) {
                      final texto =
                          '${v.marca} ${v.modelo} ${v.anio} ${v.placa ?? ''} ${v.vin ?? ''} ${v.trim ?? ''}'
                              .toLowerCase();
                      if (!texto.contains(query)) return false;
                    }
                    if (_filtroEstado == FiltroEstadoDashboard.pendientes) {
                      return item.tienePendientes;
                    } else if (_filtroEstado == FiltroEstadoDashboard.alDia) {
                      return !item.tienePendientes;
                    }
                    return true;
                  }).toList();

                  return Column(
                    children: [
                      // Buscador estilo iOS
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                        child: CupertinoSearchTextField(
                          controller: _busquedaController,
                          placeholder: 'Buscar marca, modelo, placa...',
                          backgroundColor: cm.secondarySurface.withValues(
                            alpha: isDark ? 0.75 : 0.9,
                          ),
                          style: TextStyle(
                            color: cm.textPrimary,
                            fontSize: 15,
                          ),
                          placeholderStyle: TextStyle(
                            color: cm.textTertiary,
                            fontSize: 14.5,
                          ),
                          prefixIcon: Icon(
                            CupertinoIcons.search,
                            size: 18,
                            color: cm.textTertiary,
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),

                      // Control segmentado adaptativo
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        child: SizedBox(
                          width: double.infinity,
                          child: CarMainSegmentedControl<FiltroEstadoDashboard>(
                            groupValue: _filtroEstado,
                            onValueChanged: (val) =>
                                setState(() => _filtroEstado = val),
                            children: {
                              FiltroEstadoDashboard.todos: _SegmentLabel(
                                text: 'Todos (${items.length})',
                              ),
                              FiltroEstadoDashboard.pendientes: _SegmentLabel(
                                text: 'Con pendientes ($totalPendientes)',
                              ),
                              FiltroEstadoDashboard.alDia: _SegmentLabel(
                                text: 'Al día ($totalAlDia)',
                              ),
                            },
                          ),
                        ),
                      ),

                      // Lista compacta de vehículos
                      Expanded(
                        child: filtrados.isEmpty
                            ? _NoMatchState(
                                query: query,
                                onReset: () {
                                  setState(() {
                                    _busquedaController.clear();
                                    _filtroEstado = FiltroEstadoDashboard.todos;
                                  });
                                },
                              )
                            : ListView.separated(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 2, 16, 16),
                                itemCount: filtrados.length,
                                separatorBuilder: (_, _) =>
                                    const SizedBox(height: 10),
                                itemBuilder: (context, index) {
                                  final item = filtrados[index];
                                  final seleccionado =
                                      item.vehiculo.id == widget.vehiculoActivoId;
                                  return _GarajeVehiculoCard(
                                    item: item,
                                    seleccionado: seleccionado,
                                    onTap: () => widget
                                        .onSeleccionarVehiculo(item.vehiculo),
                                    onAbrirAcciones: () =>
                                        _mostrarAccionesVehiculo(
                                      context,
                                      item.vehiculo,
                                    ),
                                  );
                                },
                              ),
                      ),
                    ],
                  );
                },
              ),
            ),

            // ── Pie fijo: Mi Plan + Agregar nuevo vehículo ──
            Builder(
              builder: (context) {
                final cupo = ref.watch(cupoVehiculosProvider);
                final cuenta = ref.watch(cuentaActualProvider);
                final limiteAlcanzado = !cupo.puedeAgregar;
                return Container(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                  decoration: BoxDecoration(
                    border: Border(
                      top: BorderSide(color: cm.hairline, width: 0.6),
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      InkWell(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          if (widget.onAbrirPlanes != null) {
                            widget.onAbrirPlanes!();
                          } else {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const PlanesScreen(),
                              ),
                            );
                          }
                        },
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 9,
                          ),
                          decoration: BoxDecoration(
                            color: cm.card,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: cupo.plan == TipoPlanSuscripcion.gratis
                                  ? cm.hairline
                                  : cm.accent.withValues(alpha: 0.4),
                              width: 0.7,
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                cupo.plan == TipoPlanSuscripcion.gratis
                                    ? CupertinoIcons.shield_lefthalf_fill
                                    : CupertinoIcons.star_fill,
                                size: 16,
                                color: cm.accent,
                              ),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      cuenta?.esAdmin == true
                                          ? 'Mi Plan · Admin (∞)'
                                          : 'Mi Plan · ${cupo.plan.label}',
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        fontWeight: FontWeight.w700,
                                        color: cm.textPrimary,
                                      ),
                                    ),
                                    Text(
                                      cuenta != null
                                          ? (cuenta.suscripcion?.activa == true &&
                                                  cuenta.suscripcion!.fechaFin != null
                                              ? '${cuenta.email} · próximo cobro ${formatearFecha(cuenta.suscripcion!.fechaFin!)}'
                                              : '${cuenta.email} · ${cupo.maximo != null ? '${cupo.usados}/${cupo.maximo}' : '${cupo.usados}/∞'}')
                                          : 'Sesión requerida',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        fontSize: 11.5,
                                        color: cm.textSecondary,
                                      ).tabular,
                                    ),
                                  ],
                                ),
                              ),
                              Icon(
                                CupertinoIcons.chevron_right,
                                size: 14,
                                color: cm.textTertiary,
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      // ── Backup y datos (M-2): exportar/importar garaje ──
                      Wrap(
                        spacing: 4,
                        runSpacing: 0,
                        children: [
                          TextButton.icon(
                            onPressed: () async {
                              HapticFeedback.lightImpact();
                              try {
                                await ref
                                    .read(backupServiceProvider)
                                    .exportarTodo();
                              } catch (e) {
                                if (!mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                      content: Text('No se pudo exportar: $e')),
                                );
                              }
                            },
                            icon: Icon(
                              CupertinoIcons.arrow_up_doc,
                              size: 15,
                              color: cm.textSecondary,
                            ),
                            label: Text(
                              'Exportar',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: cm.textSecondary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          TextButton.icon(
                            onPressed: _importarBackup,
                            icon: Icon(
                              CupertinoIcons.arrow_down_doc,
                              size: 15,
                              color: cm.textSecondary,
                            ),
                            label: Text(
                              'Importar',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: cm.textSecondary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          // M-2 fase nube: backup en la cuenta (Plus).
                          if (ref.watch(entitlementsActualesProvider).backupNube)
                            TextButton.icon(
                              onPressed: () async {
                                HapticFeedback.lightImpact();
                                try {
                                  final bytes = await ref
                                      .read(backupServiceProvider)
                                      .respaldarEnNube(
                                          ref.read(apiClientProvider));
                                  if (!mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                        content: Text(
                                            'Backup en la nube guardado (${(bytes / 1024).toStringAsFixed(0)} KB)')),
                                  );
                                } on DioException catch (e) {
                                  if (!mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                        content: Text(
                                            'No se pudo subir el backup: ${e.response?.statusCode == 403 ? 'requiere CarMain Plus' : e.message}')),
                                  );
                                } catch (e) {
                                  if (!mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                        content:
                                            Text('No se pudo subir: $e')),
                                  );
                                }
                              },
                              icon: Icon(
                                CupertinoIcons.cloud_upload,
                                size: 15,
                                color: cm.textSecondary,
                              ),
                              label: Text(
                                'Nube',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: cm.textSecondary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: () {
                            HapticFeedback.lightImpact();
                            widget.onCrearVehiculo();
                          },
                          icon: Icon(
                            limiteAlcanzado
                                ? CupertinoIcons.lock_fill
                                : CupertinoIcons.add,
                            size: 17,
                          ),
                          label: Text(
                            limiteAlcanzado
                                ? 'Nuevo vehículo (Límite ${cupo.maximo}/${cupo.maximo})'
                                : 'Nuevo vehículo',
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  void _mostrarAccionesVehiculo(BuildContext context, Vehiculo vehiculo) {
    HapticFeedback.mediumImpact();
    mostrarMenuAccionesAdaptativo(
      context: context,
      titulo: vehiculo.nombreCompleto,
      subtitulo: [
        if (vehiculo.placa != null && vehiculo.placa!.isNotEmpty)
          vehiculo.placa!,
        formatearKm(vehiculo.kilometrajeActual),
      ].join(' · '),
      acciones: [
        AccionMenuAdaptativa(
          titulo: 'Actualizar kilometraje',
          icono: CupertinoIcons.speedometer,
          onTap: () => widget.onActualizarKm(vehiculo),
        ),
        AccionMenuAdaptativa(
          titulo: 'Editar vehículo',
          icono: CupertinoIcons.pencil,
          onTap: () => widget.onEditarVehiculo(vehiculo),
        ),
        AccionMenuAdaptativa(
          titulo: 'Eliminar vehículo',
          icono: CupertinoIcons.trash,
          esDestructiva: true,
          onTap: () => widget.onEliminarVehiculo(vehiculo),
        ),
      ],
    );
  }
}

class _SegmentLabel extends StatelessWidget {
  const _SegmentLabel({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          text,
          maxLines: 1,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: context.cmColors.textPrimary,
          ).tabular,
        ),
      ),
    );
  }
}

class _GarajeVehiculoCard extends StatelessWidget {
  const _GarajeVehiculoCard({
    required this.item,
    required this.seleccionado,
    required this.onTap,
    required this.onAbrirAcciones,
  });

  final VehiculoResumen item;
  final bool seleccionado;
  final VoidCallback onTap;
  final VoidCallback onAbrirAcciones;

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    final theme = Theme.of(context);
    final v = item.vehiculo;
    final resumen = item.resumen;

    final (statusColor, statusLabel) = _statusCompacto(cm, resumen);

    return IosTactileTap(
      onTap: onTap,
      onLongPress: onAbrirAcciones,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: seleccionado
              ? Color.alphaBlend(
                  cm.accentTint.withValues(alpha: 0.55),
                  cm.card,
                )
              : cm.card,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: seleccionado ? cm.accent : cm.hairline,
            width: seleccionado ? 1.4 : 0.6,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            // Silueta muy sutil para textura visual sin ruido
            Positioned(
              right: -6,
              bottom: -4,
              child: IgnorePointer(
                child: VehiculoSiluetaFondo(
                  vehiculo: v,
                  color: cm.textPrimary,
                  opacity: 0.045,
                  width: 96,
                  height: 46,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
              child: Row(
                children: [
                  VehiculoAvatar(
                    marca: v.marca,
                    vehiculo: v,
                    size: 48,
                    borderRadius: 12,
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
                                '${v.marca} ${v.modelo}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 15,
                                  color: cm.textPrimary,
                                ),
                              ),
                            ),
                            // M-13: badge de archivado (vendido) — al fondo
                            // del garaje, historial conservado.
                            if (v.archivado) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: cm.textTertiary.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  'Archivado',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w700,
                                    color: cm.textTertiary,
                                  ),
                                ),
                              ),
                            ],
                            if (seleccionado) ...[
                              const SizedBox(width: 6),
                              Icon(
                                CupertinoIcons.checkmark_circle_fill,
                                size: 17,
                                color: cm.accent,
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          [
                            '${v.anio}',
                            if (v.placa != null && v.placa!.isNotEmpty)
                              v.placa!,
                            formatearKm(v.kilometrajeActual),
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cm.textSecondary,
                            fontSize: 12.5,
                          ).tabular,
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 7,
                                  height: 7,
                                  decoration: BoxDecoration(
                                    color: statusColor,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    statusLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: statusColor,
                                      fontWeight: FontWeight.w600,
                                      fontSize: 12,
                                    ).tabular,
                                  ),
                                ),
                              ],
                            ),
                            if (item.fechaProximoServicio != null)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: cm.secondarySurface.withValues(alpha: 0.75),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  'próx. servicio ~${formatearDiaMesCorto(item.fechaProximoServicio!)}',
                                  style: TextStyle(
                                    color: cm.textSecondary,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600,
                                  ).tabular,
                                ),
                              ),
                            if (v.tieneSwap)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: cm.statusOk.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  'Swap',
                                  style: TextStyle(
                                    color: cm.statusOk,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(
                      CupertinoIcons.ellipsis,
                      size: 18,
                      color: cm.textTertiary,
                    ),
                    tooltip: 'Acciones',
                    visualDensity: VisualDensity.compact,
                    onPressed: onAbrirAcciones,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  (Color, String) _statusCompacto(CarMainColors cm, ResumenPlan resumen) {
    if (resumen.total == 0) {
      return (cm.textTertiary, 'Sin plan asignado');
    }
    if (resumen.vencidos > 0 && resumen.proximos > 0) {
      return (
        cm.statusVencido,
        '${resumen.vencidos} venc. · ${resumen.proximos} próx.',
      );
    }
    if (resumen.vencidos > 0) {
      return (
        cm.statusVencido,
        resumen.vencidos == 1 ? '1 vencido' : '${resumen.vencidos} vencidos',
      );
    }
    if (resumen.proximos > 0) {
      return (
        cm.statusProximo,
        resumen.proximos == 1 ? '1 próximo' : '${resumen.proximos} próximos',
      );
    }
    if (resumen.desconocidos > 0 && resumen.alDia == 0) {
      return (cm.statusDesconocido, 'Sin línea base');
    }
    return (cm.statusOk, 'Todo al día');
  }
}

class _EstadoNubePill extends StatelessWidget {
  const _EstadoNubePill({
    required this.conexionAsync,
    required this.onTap,
  });

  final AsyncValue<bool> conexionAsync;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    final conectado = conexionAsync.value == true;
    final color = conectado ? cm.statusOk : cm.textTertiary;

    return Tooltip(
      message: conectado
          ? 'Servidor conectado'
          : 'Sin conexión — modo local activo',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            color: cm.secondarySurface.withValues(alpha: 0.7),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (conexionAsync.isLoading)
                const CupertinoActivityIndicator(radius: 6)
              else
                Icon(
                  conectado
                      ? CupertinoIcons.cloud_fill
                      : CupertinoIcons.cloud,
                  size: 14,
                  color: color,
                ),
              const SizedBox(width: 4),
              Text(
                conectado ? 'Online' : 'Local',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: conectado ? cm.textPrimary : cm.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CircleIconButton extends StatelessWidget {
  const _CircleIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: cm.secondarySurface.withValues(alpha: 0.8),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 15, color: cm.textPrimary),
        ),
      ),
    );
  }
}

class _NoMatchState extends StatelessWidget {
  const _NoMatchState({
    required this.query,
    required this.onReset,
  });

  final String query;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: SingleChildScrollView(
          // El pie del sidebar (plan + backup + nuevo vehículo) creció: en
          // pantallas cortas el estado vacío necesita poder comprimirse.
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                CupertinoIcons.search,
                size: 36,
                color: cm.textTertiary,
              ),
              const SizedBox(height: 10),
              Text(
                'No se encontraron vehículos',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Text(
                query.isNotEmpty
                    ? 'Ningún vehículo coincide con "$query".'
                    : 'No hay vehículos con el filtro seleccionado.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cm.textSecondary,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 10),
              TextButton.icon(
                onPressed: onReset,
                icon: const Icon(CupertinoIcons.refresh, size: 16),
                label: const Text('Restablecer filtros'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SidebarEmptyState extends StatelessWidget {
  const _SidebarEmptyState({required this.onCrear});

  final VoidCallback onCrear;

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(CupertinoIcons.car_detailed, size: 46, color: cm.textTertiary),
            const SizedBox(height: 14),
            Text(
              'Tu garaje está vacío',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 6),
            Text(
              'Agrega tu primer vehículo para llevar sus mantenimientos.',
              style: Theme.of(context).textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onCrear,
              icon: const Icon(CupertinoIcons.add, size: 18),
              label: const Text('Agregar vehículo'),
            ),
          ],
        ),
      ),
    );
  }
}

class _SidebarErrorState extends StatelessWidget {
  const _SidebarErrorState({
    required this.message,
    required this.onReintentar,
  });

  final String message;
  final VoidCallback onReintentar;

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              CupertinoIcons.exclamationmark_triangle,
              size: 40,
              color: cm.statusVencido,
            ),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: onReintentar,
              icon: const Icon(CupertinoIcons.refresh, size: 16),
              label: const Text('Reintentar'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Calcula el ancho óptimo del menú lateral (~88% en teléfonos, tope 420px).
double calcularAnchoGarajeSidebar(double screenWidth) {
  return math.min(screenWidth * 0.88, 420.0);
}
