import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../models/propuesta_mecanico.dart';
import '../../../models/vehiculo.dart';
import '../../../providers/providers.dart';
import '../../../providers/sesiones_providers.dart';
import '../../../providers/suscripcion_providers.dart';
import '../../../theme/ios_theme.dart';
import '../../../utils/formato.dart';
import '../../../widgets/actualizar_km_dialog.dart';
import '../../../widgets/compartir_vehiculo_sheet.dart';
import '../../../widgets/eliminar_vehiculo_dialog.dart';
import '../../../widgets/estado_plan.dart';
import '../../../widgets/ios_components.dart';
import '../crear_vehiculo/crear_vehiculo_screen.dart';
import '../planes/planes_screen.dart';
import '../registrar_mantenimiento/registrar_mantenimiento_screen.dart';
import '../revisar_propuesta/revisar_propuesta_screen.dart';
import 'widgets/detalle_historial_tab.dart';
import 'widgets/detalle_plan_tab.dart';
import 'widgets/detalle_resumen_tab.dart';
import 'widgets/vehiculo_hero_card.dart';

enum DetalleVehiculoTab { resumen, plan, historial }

/// Pantalla principal / detalle de un vehículo con estética iPhone:
/// - Header limpio con botón de menú lateral de Garaje (cuando vive en el shell)
/// - Hero card neutra con odómetro protagonista y estado
/// - Segmented Control deslizante (`Resumen | Plan | Historial`)
/// - Botón inferior pill para registrar mantenimiento
class DetalleVehiculoScreen extends ConsumerStatefulWidget {
  const DetalleVehiculoScreen({
    super.key,
    required this.vehiculoId,
    this.onAbrirGaraje,
    this.totalVehiculosGaraje,
  });

  final String vehiculoId;
  final VoidCallback? onAbrirGaraje;
  final int? totalVehiculosGaraje;

  @override
  ConsumerState<DetalleVehiculoScreen> createState() =>
      _DetalleVehiculoScreenState();
}

class _DetalleVehiculoScreenState extends ConsumerState<DetalleVehiculoScreen> {
  DetalleVehiculoTab _tab = DetalleVehiculoTab.resumen;

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    final vehiculoAsync = ref.watch(vehiculoProvider(widget.vehiculoId));
    final planEvaluadoAsync =
        ref.watch(planEvaluadoProvider(widget.vehiculoId));
    final registrosAsync = ref.watch(registrosProvider(widget.vehiculoId));
    final propuestasAsync =
        ref.watch(propuestasPendientesProvider(widget.vehiculoId));
    final vehiculo = vehiculoAsync.value;

    return Scaffold(
      appBar: AppBar(
        leadingWidth: widget.onAbrirGaraje != null ? 156 : null,
        leading: widget.onAbrirGaraje != null
            ? Padding(
                padding: const EdgeInsets.only(left: 12),
                child: Center(
                  child: InkWell(
                    onTap: widget.onAbrirGaraje,
                    borderRadius: BorderRadius.circular(20),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: cm.secondarySurface.withValues(alpha: 0.75),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            CupertinoIcons.sidebar_left,
                            size: 16,
                            color: cm.accent,
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              widget.totalVehiculosGaraje != null
                                  ? 'Garaje (${widget.totalVehiculosGaraje})'
                                  : 'Garaje',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: cm.accent,
                              ).tabular,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              )
            : null,
        title: Text(
          vehiculo != null ? '${vehiculo.marca} ${vehiculo.modelo}' : 'Vehículo',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          if (vehiculo != null) ...[
            IconButton(
              icon: Icon(CupertinoIcons.share, size: 20, color: cm.accent),
              tooltip: 'Compartir con taller',
              onPressed: () =>
                  CompartirVehiculoSheet.mostrar(context, vehiculo),
            ),
            IconButton(
              icon: Icon(
                CupertinoIcons.ellipsis_circle,
                size: 22,
                color: cm.accent,
              ),
              tooltip: 'Más opciones',
              onPressed: () => _mostrarMenuOpciones(context, vehiculo),
            ),
          ],
        ],
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      floatingActionButton: vehiculo == null
          ? null
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: IosTactileTap(
                onTap: () => _abrirRegistrar(context),
                child: Container(
                  height: 50,
                  padding: const EdgeInsets.symmetric(horizontal: 22),
                  decoration: BoxDecoration(
                    color: cm.accent,
                    borderRadius: BorderRadius.circular(25),
                    boxShadow: [
                      BoxShadow(
                        color: cm.accent.withValues(alpha: 0.28),
                        blurRadius: 16,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(CupertinoIcons.add, size: 18, color: Colors.white),
                      SizedBox(width: 8),
                      Text(
                        'Registrar mantenimiento',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.2,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
      body: vehiculoAsync.when(
        loading: () => const Center(
          child: CupertinoActivityIndicator(radius: 14),
        ),
        error: (error, _) => _EstadoError(mensaje: error.toString()),
        data: (vehiculo) {
          if (vehiculo == null) {
            return const _EstadoError(mensaje: 'No se encontró el vehículo.');
          }

          final resumen = planEvaluadoAsync.value?.resumen ??
              const ResumenPlan(vencidos: 0, proximos: 0, alDia: 0);

          return RefreshIndicator.adaptive(
            onRefresh: () async {
              ref.invalidate(vehiculoProvider(widget.vehiculoId));
              ref.invalidate(allPlanesMapProvider);
              ref.invalidate(planProvider(widget.vehiculoId));
              ref.invalidate(registrosProvider(widget.vehiculoId));
              ref.invalidate(kmPorDiaProvider(widget.vehiculoId));
              ref.invalidate(analiticaVehiculoProvider(widget.vehiculoId));
              ref.invalidate(propuestasPendientesProvider(widget.vehiculoId));
              ref.invalidate(sesionesActivasProvider(widget.vehiculoId));
              try {
                await ref.read(
                    sincronizarPropuestasRemotasProvider(widget.vehiculoId)
                        .future);
              } catch (_) {}
            },
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
              children: [
                if (propuestasAsync.value != null &&
                    propuestasAsync.value!.isNotEmpty) ...[
                  for (final propuesta in propuestasAsync.value!) ...[
                    _BannerPropuesta(
                      vehiculo: vehiculo,
                      propuesta: propuesta,
                    ),
                    const SizedBox(height: 12),
                  ],
                ],

                VehiculoHeroCard(
                  vehiculo: vehiculo,
                  resumen: resumen,
                  onCambiarFoto: () => _mostrarOpcionesFoto(context, vehiculo),
                  onActualizarKm: () =>
                      actualizarKilometraje(context, ref, vehiculo),
                ),
                const SizedBox(height: 16),

                // Control segmentado adaptativo
                SizedBox(
                  width: double.infinity,
                  child: CarMainSegmentedControl<DetalleVehiculoTab>(
                    groupValue: _tab,
                    onValueChanged: (val) => setState(() => _tab = val),
                    children: {
                      DetalleVehiculoTab.resumen: const _TabLabel(text: 'Resumen'),
                      DetalleVehiculoTab.plan: _TabLabel(
                        text: resumen.total > 0
                            ? 'Plan (${resumen.total})'
                            : 'Plan',
                      ),
                      DetalleVehiculoTab.historial: _TabLabel(
                        text: (registrosAsync.value?.isNotEmpty ?? false)
                            ? 'Historial (${registrosAsync.value!.length})'
                            : 'Historial',
                      ),
                    },
                  ),
                ),
                const SizedBox(height: 16),

                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  child: switch (_tab) {
                    DetalleVehiculoTab.resumen => KeyedSubtree(
                        key: const ValueKey('tab-resumen'),
                        child: DetalleResumenTab(
                          vehiculo: vehiculo,
                          planEvaluadoAsync: planEvaluadoAsync,
                          onVerPlan: () {
                            HapticFeedback.selectionClick();
                            setState(() => _tab = DetalleVehiculoTab.plan);
                          },
                          onRegistrarItem: (itemId) => _abrirRegistrar(
                            context,
                            initialItemIds: {itemId},
                          ),
                        ),
                      ),
                    DetalleVehiculoTab.plan => KeyedSubtree(
                        key: const ValueKey('tab-plan'),
                        child: DetallePlanTab(
                          vehiculo: vehiculo,
                          planEvaluadoAsync: planEvaluadoAsync,
                          onRegistrarItem: (itemId) => _abrirRegistrar(
                            context,
                            initialItemIds: {itemId},
                          ),
                        ),
                      ),
                    DetalleVehiculoTab.historial => KeyedSubtree(
                        key: const ValueKey('tab-historial'),
                        child: DetalleHistorialTab(
                          registrosAsync: registrosAsync,
                        ),
                      ),
                  },
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _abrirRegistrar(BuildContext context, {Set<String>? initialItemIds}) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => RegistrarMantenimientoScreen(
          vehiculoId: widget.vehiculoId,
          initialSelectedItemIds: initialItemIds,
        ),
      ),
    );
  }

  void _mostrarMenuOpciones(BuildContext context, Vehiculo vehiculo) {
    HapticFeedback.lightImpact();
    mostrarMenuAccionesAdaptativo(
      context: context,
      titulo: vehiculo.nombreCompleto,
      acciones: [
        AccionMenuAdaptativa(
          titulo: 'Actualizar kilometraje',
          icono: CupertinoIcons.speedometer,
          onTap: () => actualizarKilometraje(context, ref, vehiculo),
        ),
        AccionMenuAdaptativa(
          titulo: 'Editar vehículo',
          icono: CupertinoIcons.pencil,
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) =>
                    CrearVehiculoScreen(vehiculoExistente: vehiculo),
              ),
            );
          },
        ),
        AccionMenuAdaptativa(
          titulo: 'Compartir con taller',
          icono: CupertinoIcons.share,
          onTap: () => CompartirVehiculoSheet.mostrar(context, vehiculo),
        ),
        AccionMenuAdaptativa(
          titulo: 'Exportar backup',
          icono: CupertinoIcons.arrow_up_doc,
          onTap: () async {
            try {
              // M-2: respaldo JSON del vehículo (config + plan + historial)
              // compartible como archivo — migración de teléfono y archivo.
              await ref
                  .read(backupServiceProvider)
                  .exportarVehiculo(vehiculo.id);
            } catch (e) {
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('No se pudo exportar: $e')),
                );
              }
            }
          },
        ),
        AccionMenuAdaptativa(
          // M-9: Pasaporte Digital en PDF — beneficio Plus (reportePdf).
          titulo: 'Pasaporte Digital (PDF)',
          icono: CupertinoIcons.doc_plaintext,
          onTap: () => _exportarPasaporte(context, vehiculo),
        ),
        AccionMenuAdaptativa(
          // M-13: archivar conserva TODO el historial (valor de reventa del
          // pasaporte digital); eliminar es destructivo y va aparte.
          titulo: vehiculo.archivado
              ? 'Desarchivar vehículo'
              : 'Archivar vehículo (vendido)',
          icono: CupertinoIcons.archivebox,
          onTap: () async {
            await ref
                .read(repositoryProvider)
                .archivarVehiculo(vehiculo.id, !vehiculo.archivado);
            ref.invalidate(vehiculosProvider);
            ref.invalidate(vehiculoProvider(vehiculo.id));
            ref.invalidate(allPlanesMapProvider);
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    vehiculo.archivado
                        ? 'Vehículo desarchivado'
                        : 'Vehículo archivado — el historial se conserva',
                  ),
                ),
              );
            }
          },
        ),
        AccionMenuAdaptativa(
          titulo: 'Eliminar vehículo',
          icono: CupertinoIcons.trash,
          esDestructiva: true,
          onTap: () async {
            final eliminado =
                await confirmarYEliminarVehiculo(context, ref, vehiculo);
            if (eliminado && context.mounted && widget.onAbrirGaraje == null) {
              Navigator.of(context).pop();
            }
          },
        ),
      ],
    );
  }

  /// M-9: exporta el Pasaporte Digital en PDF. Beneficio Plus: si la
  /// cuenta no tiene `reportePdf`, ofrece el plan en vez de fallar.
  Future<void> _exportarPasaporte(
    BuildContext context,
    Vehiculo vehiculo,
  ) async {
    final entitlements = ref.read(entitlementsActualesProvider);
    if (!entitlements.reportePdf) {
      if (!mounted) return;
      final abrirPlan = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => CupertinoAlertDialog(
          title: const Text('Pasaporte Digital en PDF'),
          content: const Text(
            'El Pasaporte exportable con tu historial verificado y QR '
            'es parte de CarMain Plus.',
          ),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Ahora no'),
            ),
            CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Ver CarMain Plus'),
            ),
          ],
        ),
      );
      if (abrirPlan == true && mounted) {
        Navigator.push(
          context,
          CupertinoPageRoute(builder: (_) => const PlanesScreen()),
        );
      }
      return;
    }

    try {
      final analitica =
          await ref.read(analiticaVehiculoProvider(vehiculo.id).future);
      final registros =
          await ref.read(registrosProvider(vehiculo.id).future);
      final plan = await ref.read(planProvider(vehiculo.id).future);

      // QR a la ficha pública si hay sesión de taller activa.
      String? urlCompartido;
      final sesiones =
          await ref.read(sesionesActivasProvider(vehiculo.id).future);
      if (sesiones.isNotEmpty) {
        final token = sesiones.first.tokenLargo;
        if (token != null && token.isNotEmpty) {
          urlCompartido = '${ref.read(servidorUrlProvider)}/m?s=$token';
        }
      }

      await ref.read(pasaportePdfServiceProvider).generarYCompartir(
            vehiculo: vehiculo,
            analitica: analitica,
            registros: registros,
            plan: plan,
            urlCompartido: urlCompartido,
          );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo generar el PDF: $e')),
        );
      }
    }
  }

  void _mostrarOpcionesFoto(BuildContext context, Vehiculo vehiculo) {
    final tieneFoto =
        vehiculo.fotoPath != null && vehiculo.fotoPath!.isNotEmpty;

    mostrarMenuAccionesAdaptativo(
      context: context,
      titulo: 'Foto del vehículo',
      subtitulo:
          'Personaliza la imagen de tu ${vehiculo.marca} ${vehiculo.modelo}.',
      acciones: [
        AccionMenuAdaptativa(
          titulo: 'Tomar foto con la cámara',
          icono: CupertinoIcons.camera,
          onTap: () => _cambiarFoto(context, vehiculo, ImageSource.camera),
        ),
        AccionMenuAdaptativa(
          titulo: 'Elegir foto de la galería',
          icono: CupertinoIcons.photo,
          onTap: () => _cambiarFoto(context, vehiculo, ImageSource.gallery),
        ),
        if (tieneFoto)
          AccionMenuAdaptativa(
            titulo: 'Eliminar foto',
            icono: CupertinoIcons.trash,
            esDestructiva: true,
            onTap: () => _eliminarFoto(context, vehiculo),
          ),
      ],
    );
  }

  Future<void> _cambiarFoto(
    BuildContext context,
    Vehiculo vehiculo,
    ImageSource source,
  ) async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: source,
        maxWidth: 1280,
        maxHeight: 960,
        imageQuality: 85,
      );
      if (picked == null) return;

      final appDir = await getApplicationDocumentsDirectory();
      final fotosDir = Directory(p.join(appDir.path, 'vehiculos_fotos'));
      if (!await fotosDir.exists()) {
        await fotosDir.create(recursive: true);
      }

      final ext =
          p.extension(picked.path).isEmpty ? '.jpg' : p.extension(picked.path);
      final fileName =
          '${vehiculo.id}_${DateTime.now().millisecondsSinceEpoch}$ext';
      final targetPath = p.join(fotosDir.path, fileName);

      final savedFile = await File(picked.path).copy(targetPath);

      if (vehiculo.fotoPath != null && vehiculo.fotoPath != savedFile.path) {
        try {
          final fAnt = File(vehiculo.fotoPath!);
          if (await fAnt.exists()) await fAnt.delete();
        } catch (_) {}
      }

      await ref
          .read(repositoryProvider)
          .actualizarFotoVehiculo(vehiculo.id, savedFile.path);
      ref.invalidate(vehiculosProvider);
      ref.invalidate(vehiculoProvider(vehiculo.id));

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Foto del vehículo guardada con éxito')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo procesar la foto: $e')),
        );
      }
    }
  }

  Future<void> _eliminarFoto(BuildContext context, Vehiculo vehiculo) async {
    if (vehiculo.fotoPath != null) {
      try {
        final f = File(vehiculo.fotoPath!);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    await ref.read(repositoryProvider).actualizarFotoVehiculo(vehiculo.id, null);
    ref.invalidate(vehiculosProvider);
    ref.invalidate(vehiculoProvider(vehiculo.id));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Foto eliminada. Se mostrará el logo oficial.'),
        ),
      );
    }
  }
}

class _TabLabel extends StatelessWidget {
  const _TabLabel({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          text,
          maxLines: 1,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: context.cmColors.textPrimary,
          ).tabular,
        ),
      ),
    );
  }
}

class _EstadoError extends StatelessWidget {
  const _EstadoError({required this.mensaje});

  final String mensaje;

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              CupertinoIcons.exclamationmark_circle,
              size: 46,
              color: cm.statusVencido,
            ),
            const SizedBox(height: 12),
            Text('Ocurrió un error', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              mensaje,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: cm.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BannerPropuesta extends StatelessWidget {
  const _BannerPropuesta({
    required this.vehiculo,
    required this.propuesta,
  });

  final Vehiculo vehiculo;
  final PropuestaMecanicoModel propuesta;

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    final theme = Theme.of(context);

    return IosGroupedCard(
      borderColor: cm.statusOk.withValues(alpha: 0.45),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: cm.statusOk.withValues(alpha: 0.14),
              shape: BoxShape.circle,
            ),
            child: Icon(
              CupertinoIcons.envelope_badge_fill,
              size: 18,
              color: cm.statusOk,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Propuesta de taller recibida',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  '${propuesta.taller ?? 'Taller'} · ${formatearNumero(propuesta.kilometraje)} km · ${propuesta.itemsRealizados.length} trabajos',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cm.textSecondary,
                  ).tabular,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: cm.statusOk,
              foregroundColor: Colors.white,
              minimumSize: const Size(0, 36),
              padding: const EdgeInsets.symmetric(horizontal: 14),
            ),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => RevisarPropuestaScreen(
                    vehiculo: vehiculo,
                    propuesta: propuesta,
                  ),
                ),
              );
            },
            child: const Text('Revisar'),
          ),
        ],
      ),
    );
  }
}
