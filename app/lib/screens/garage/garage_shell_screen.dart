import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/vehiculo.dart';
import '../../providers/providers.dart';
import '../../providers/suscripcion_providers.dart';
import '../../theme/ios_theme.dart';
import '../../widgets/actualizar_km_dialog.dart';
import '../../widgets/eliminar_vehiculo_dialog.dart';
import '../crear_vehiculo/crear_vehiculo_screen.dart';
import '../detalle_vehiculo/detalle_vehiculo_screen.dart';
import '../planes/planes_screen.dart';
import 'garaje_sidebar.dart';

/// Shell principal de CarMain con arquitectura de **menú lateral casi pantalla
/// completa (~88%)** y foco directo en el último vehículo activo al iniciar.
class GarageShellScreen extends ConsumerStatefulWidget {
  const GarageShellScreen({
    super.key,
    this.abrirMenuInicialmente = false,
  });

  final bool abrirMenuInicialmente;

  @override
  ConsumerState<GarageShellScreen> createState() => _GarageShellScreenState();
}

class _GarageShellScreenState extends ConsumerState<GarageShellScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _drawerController;
  late final Animation<double> _curvedProgress;
  bool _draggingFromEdge = false;

  @override
  void initState() {
    super.initState();
    _drawerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
      value: widget.abrirMenuInicialmente ? 1.0 : 0.0,
    );
    _curvedProgress = CurvedAnimation(
      parent: _drawerController,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(cuentaActualProvider.notifier).refrescar();
        ref.read(catalogoPlanesProvider.notifier).refrescar();
      }
    });
  }

  @override
  void dispose() {
    _drawerController.dispose();
    super.dispose();
  }

  void _abrirMenu() {
    HapticFeedback.lightImpact();
    _drawerController.forward();
  }

  void _cerrarMenu() {
    _drawerController.reverse();
  }

  void _toggleMenu() {
    if (_drawerController.value > 0.5) {
      _cerrarMenu();
    } else {
      _abrirMenu();
    }
  }

  void _onDragStart(DragStartDetails details, double drawerWidth) {
    final isClosed = _drawerController.value < 0.05;
    if (isClosed && details.localPosition.dx > 32) {
      _draggingFromEdge = false;
      return;
    }
    _draggingFromEdge = true;
  }

  void _onDragUpdate(DragUpdateDetails details, double drawerWidth) {
    if (!_draggingFromEdge) return;
    final delta = details.primaryDelta ?? 0.0;
    _drawerController.value =
        (_drawerController.value + delta / drawerWidth).clamp(0.0, 1.0);
  }

  void _onDragEnd(DragEndDetails details) {
    if (!_draggingFromEdge) return;
    _draggingFromEdge = false;
    final vx = details.velocity.pixelsPerSecond.dx;
    if (vx > 350) {
      _drawerController.forward();
    } else if (vx < -350) {
      _drawerController.reverse();
    } else if (_drawerController.value >= 0.45) {
      _drawerController.forward();
    } else {
      _drawerController.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final drawerWidth = calcularAnchoGarajeSidebar(screenWidth);
    final garajeAsync = ref.watch(vehiculosGarajeProvider);
    final activoAsync = ref.watch(vehiculoActivoProvider);
    final vehiculoActivo = activoAsync.value;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: (d) => _onDragStart(d, drawerWidth),
      onHorizontalDragUpdate: (d) => _onDragUpdate(d, drawerWidth),
      onHorizontalDragEnd: _onDragEnd,
      child: Stack(
        children: [
          // ── Capa 1: Menú lateral de Garaje (~88% de pantalla) ──
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: drawerWidth,
            child: AnimatedBuilder(
              animation: _curvedProgress,
              builder: (context, child) {
                final t = _curvedProgress.value;
                return Visibility(
                  visible: t > 0.01,
                  maintainState: true,
                  child: IgnorePointer(
                    ignoring: t < 0.5,
                    child: Opacity(
                      opacity: (0.4 + 0.6 * t).clamp(0.0, 1.0),
                      child: Transform.translate(
                        offset: Offset(-24 * (1 - t), 0),
                        child: child,
                      ),
                    ),
                  ),
                );
              },
              child: RepaintBoundary(
                child: GarajeSidebar(
                  vehiculoActivoId: vehiculoActivo?.id,
                  onCerrar: _cerrarMenu,
                  onSeleccionarVehiculo: (vehiculo) {
                    HapticFeedback.selectionClick();
                    ref
                        .read(vehiculoActivoIdProvider.notifier)
                        .setVehiculoActivo(vehiculo.id);
                    _cerrarMenu();
                  },
                  onCrearVehiculo: () {
                    _cerrarMenu();
                    _navegarCrearVehiculo(context);
                  },
                  onAbrirPlanes: () {
                    _cerrarMenu();
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const PlanesScreen()),
                    );
                  },
                  onEditarVehiculo: (vehiculo) {
                    _cerrarMenu();
                    _navegarEditar(context, vehiculo);
                  },
                  onActualizarKm: (vehiculo) {
                    actualizarKilometraje(context, ref, vehiculo);
                  },
                  onEliminarVehiculo: (vehiculo) async {
                    final eliminado = await confirmarYEliminarVehiculo(
                        context, ref, vehiculo);
                    if (eliminado && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('${vehiculo.nombreCompleto} eliminado'),
                        ),
                      );
                    }
                  },
                ),
              ),
            ),
          ),

          // ── Capa 2: Contenido principal (Vehículo activo / Estado vacío) ──
          // RepaintBoundary mantiene rasterizada la pantalla mientras se desliza
          // y escala al abrir/cerrar el menú lateral (60–120 fps constantes).
          AnimatedBuilder(
            animation: _curvedProgress,
            builder: (context, child) {
              final t = _curvedProgress.value;
              final tx = drawerWidth * t;
              final scale = 1.0 - (0.08 * t);
              final radius = 28.0 * t;

              return Transform(
                alignment: Alignment.centerLeft,
                transform: Matrix4.identity()
                  ..translateByDouble(tx, 0.0, 0.0, 1.0)
                  ..scaleByDouble(scale, scale, 1.0, 1.0),
                child: Container(
                  decoration: t > 0.01
                      ? BoxDecoration(
                          borderRadius: BorderRadius.circular(radius),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.22 * t),
                              blurRadius: 28,
                              offset: const Offset(-8, 0),
                            ),
                          ],
                        )
                      : null,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(radius),
                    child: Stack(
                      children: [
                        child!,
                        if (t > 0.01)
                          Positioned.fill(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: _cerrarMenu,
                              child: ColoredBox(
                                color: Colors.black
                                    .withValues(alpha: 0.14 * t),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              );
            },
            child: RepaintBoundary(
              child: garajeAsync.when(
                loading: () => _EmptyOrLoadingScaffold(
                  onAbrirMenu: _toggleMenu,
                  body: const Center(
                    child: CupertinoActivityIndicator(radius: 14),
                  ),
                ),
                error: (error, _) => _EmptyOrLoadingScaffold(
                  onAbrirMenu: _toggleMenu,
                  body: _ShellErrorState(
                    message: error.toString(),
                    onReintentar: () => ref.invalidate(vehiculosProvider),
                  ),
                ),
                data: (items) {
                  if (items.isEmpty || vehiculoActivo == null) {
                    return _EmptyOrLoadingScaffold(
                      onAbrirMenu: _toggleMenu,
                      body: _EmptyGarageView(
                        onCrear: () => _navegarCrearVehiculo(context),
                      ),
                    );
                  }
                  return DetalleVehiculoScreen(
                    key: ValueKey(vehiculoActivo.id),
                    vehiculoId: vehiculoActivo.id,
                    onAbrirGaraje: _abrirMenu,
                    totalVehiculosGaraje: items.length,
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _navegarCrearVehiculo(BuildContext context) {
    final cupo = ref.read(cupoVehiculosProvider);
    if (!cupo.puedeAgregar) {
      mostrarPaywallLimiteVehiculo(context, cupo: cupo);
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const CrearVehiculoScreen()),
    );
  }

  void _navegarEditar(BuildContext context, Vehiculo vehiculo) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CrearVehiculoScreen(vehiculoExistente: vehiculo),
      ),
    );
  }
}

class _EmptyOrLoadingScaffold extends ConsumerWidget {
  const _EmptyOrLoadingScaffold({
    required this.onAbrirMenu,
    required this.body,
  });

  final VoidCallback onAbrirMenu;
  final Widget body;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cm = context.cmColors;
    final conexionAsync = ref.watch(conexionServidorProvider);
    final conectado = conexionAsync.value == true;

    return Scaffold(
      appBar: AppBar(
        leadingWidth: 140,
        leading: Padding(
          padding: const EdgeInsets.only(left: 12),
          child: Center(
            child: InkWell(
              onTap: onAbrirMenu,
              borderRadius: BorderRadius.circular(20),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: cm.secondarySurface.withValues(alpha: 0.8),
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
                        'Garaje',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: cm.accent,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        title: const Text('CarMain'),
        actions: [
          IconButton(
            icon: conexionAsync.isLoading
                ? const CupertinoActivityIndicator(radius: 9)
                : Icon(
                    conectado
                        ? CupertinoIcons.cloud_fill
                        : CupertinoIcons.cloud,
                    size: 20,
                    color: conectado ? cm.statusOk : cm.textTertiary,
                  ),
            tooltip: conectado
                ? 'Servidor conectado'
                : 'Sin conexión — modo local',
            onPressed: () => ref.invalidate(conexionServidorProvider),
          ),
        ],
      ),
      body: body,
    );
  }
}

class _EmptyGarageView extends StatelessWidget {
  const _EmptyGarageView({required this.onCrear});

  final VoidCallback onCrear;

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    final theme = Theme.of(context);

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 108,
              height: 108,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(26),
                border: Border.all(color: cm.hairline, width: 0.8),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.08),
                    blurRadius: 20,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: Image.asset(
                'assets/images/logo_square.png',
                cacheWidth: 256,
                cacheHeight: 256,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(height: 24),
            Text(
              'Bienvenido a CarMain',
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              'Agrega tu primer vehículo para generar su plan preventivo y llevar su historial al día.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: cm.textSecondary,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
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

class _ShellErrorState extends StatelessWidget {
  const _ShellErrorState({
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
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              CupertinoIcons.exclamationmark_circle,
              size: 48,
              color: cm.statusVencido,
            ),
            const SizedBox(height: 14),
            Text(
              'No se pudieron cargar los vehículos.\n$message',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: cm.textSecondary,
                  ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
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
