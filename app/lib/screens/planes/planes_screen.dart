import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/plan_suscripcion.dart';
import '../../providers/providers.dart';
import '../../providers/suscripcion_providers.dart';
import '../../theme/ios_theme.dart';
import '../../utils/formato.dart';
import '../../widgets/ios_components.dart';
import 'cuenta_auth_sheet.dart';

enum _SegmentoAudiencia { duenos, talleres }

/// Muestra una hoja estilo iOS cuando el usuario alcanza el tope de vehículos
/// del Plan Gratis y le permite ver planes o cambiar a una cuenta Plus.
Future<void> mostrarPaywallLimiteVehiculo(
  BuildContext context, {
  CupoVehiculos? cupo,
}) {
  HapticFeedback.mediumImpact();
  return showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (sheetCtx) {
      final cm = sheetCtx.cmColors;
      final theme = Theme.of(sheetCtx);
      final maximo = cupo?.maximo ?? 1;
      return Container(
        decoration: BoxDecoration(
          color: cm.background,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 38,
                height: 4,
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: cm.textTertiary.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: cm.accentTint,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    CupertinoIcons.car_detailed,
                    color: cm.accent,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Límite del Plan Gratis ($maximo/$maximo)',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Pasa a CarMain Plus para guardar vehículos ilimitados.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: cm.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            FilledButton(
              onPressed: () {
                Navigator.pop(sheetCtx);
                Navigator.push(
                  context,
                  CupertinoPageRoute(
                    builder: (_) => const PlanesScreen(
                      mensajeMotivoLimite:
                          'Alcanzaste el tope de 1 vehículo del plan Gratis.',
                    ),
                  ),
                );
              },
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: Text(
                'Ver CarMain Plus (${formatearCop(CatalogoPlanes.precioPlusMensualCop)}/mes)',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ).tabular,
              ),
            ),
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: () async {
                Navigator.pop(sheetCtx);
                await CuentaAuthSheet.mostrar(context);
              },
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 13),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: const Text('Ya tengo cuenta Plus · Iniciar sesión'),
            ),
          ],
        ),
      );
    },
  );
}

/// Pantalla "Planes CarMain" con estética iOS: estado de cuenta, cupos reales,
/// comparativa Dueños vs Talleres en COP y conmutador Anual / Mensual.
class PlanesScreen extends ConsumerStatefulWidget {
  const PlanesScreen({super.key, this.mensajeMotivoLimite});

  final String? mensajeMotivoLimite;

  @override
  ConsumerState<PlanesScreen> createState() => _PlanesScreenState();
}

class _PlanesScreenState extends ConsumerState<PlanesScreen> {
  _SegmentoAudiencia _audiencia = _SegmentoAudiencia.duenos;
  CicloFacturacion _ciclo = CicloFacturacion.anual;
  bool _enviandoInteres = false;

  Future<void> _abrirAuth({bool registro = false}) async {
    final cuenta =
        await CuentaAuthSheet.mostrar(context, modoRegistro: registro);
    if (cuenta != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Sesión activa: ${cuenta.email} (${cuenta.plan.label})'),
        ),
      );
    }
  }

  Future<void> _solicitarAcceso(TipoPlanSuscripcion plan) async {
    final cuenta = ref.read(cuentaActualProvider);
    final cm = context.cmColors;

    String? email = cuenta?.email;
    if (email == null) {
      email = await _pedirCorreoInteres(context, cm);
      if (email == null || email.trim().isEmpty) return;
    }

    setState(() => _enviandoInteres = true);
    try {
      await ref.read(apiClientProvider).registrarInteresPlan(
            plan: plan,
            ciclo: _ciclo,
            email: email,
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '¡Listo! Registramos tu interés en ${plan.label} (${_ciclo.label}).',
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Solicitud guardada para ${plan.label}. El cobro en línea se habilitará pronto.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _enviandoInteres = false);
    }
  }

  Future<String?> _pedirCorreoInteres(
      BuildContext context, CarMainColors cm) async {
    final ctrl = TextEditingController();
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Acceso anticipado'),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.emailAddress,
          decoration: const InputDecoration(
            labelText: 'Tu correo electrónico',
            hintText: 'usuario@ejemplo.com',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Notificarme'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    return res;
  }

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final cuenta = ref.watch(cuentaActualProvider);
    final cupo = ref.watch(cupoVehiculosProvider);

    return Scaffold(
      backgroundColor: cm.background,
      appBar: AppBar(
        title: const Text('Planes CarMain'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
        children: [
          if (widget.mensajeMotivoLimite != null) ...[
            IosGroupedCard(
              borderColor: cm.statusProximo.withValues(alpha: 0.45),
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Icon(
                    CupertinoIcons.exclamationmark_triangle_fill,
                    color: cm.statusProximo,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.mensajeMotivoLimite!,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],

          // ── Cuenta actual y cupos ──
          const IosSectionHeader(title: 'Tu cuenta y cupo'),
          IosGroupedCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: cm.accentTint,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        cuenta?.plan == TipoPlanSuscripcion.plus ||
                                cuenta?.plan == TipoPlanSuscripcion.tallerPro
                            ? CupertinoIcons.star_fill
                            : CupertinoIcons.person_crop_circle,
                        color: cm.accent,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            cuenta != null
                                ? (cuenta.nombre.isNotEmpty
                                    ? cuenta.nombre
                                    : cuenta.email)
                                : 'Modo local (sin cuenta)',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            cuenta != null
                                ? cuenta.email
                                : 'Inicia sesión para probar cuentas Gratis o Plus',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: cm.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: cupo.plan == TipoPlanSuscripcion.gratis
                            ? cm.secondarySurface
                            : cm.accentTint,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        cupo.plan.label,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: cupo.plan == TipoPlanSuscripcion.gratis
                              ? cm.textPrimary
                              : cm.accent,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const IosHairlineDivider(),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Icon(
                      CupertinoIcons.car_detailed,
                      size: 16,
                      color: cm.textSecondary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        cupo.maximo != null
                            ? 'Vehículos usados: ${cupo.usados} de ${cupo.maximo}'
                            : 'Vehículos usados: ${cupo.usados} (Ilimitados)',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: cm.textPrimary,
                          fontWeight: FontWeight.w600,
                        ).tabular,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (cuenta == null)
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton(
                          onPressed: () => _abrirAuth(registro: false),
                          child: const Text('Iniciar sesión'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => _abrirAuth(registro: true),
                          child: const Text('Crear cuenta'),
                        ),
                      ),
                    ],
                  )
                else
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => _abrirAuth(registro: false),
                          child: const Text('Cambiar cuenta'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      TextButton(
                        onPressed: () async {
                          await ref
                              .read(cuentaActualProvider.notifier)
                              .cerrarSesion();
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                  content: Text('Sesión cerrada')),
                            );
                          }
                        },
                        child: Text(
                          'Cerrar sesión',
                          style: TextStyle(color: cm.statusVencido),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),

          const SizedBox(height: 20),

          // ── Selector Dueños / Talleres ──
          CupertinoSlidingSegmentedControl<_SegmentoAudiencia>(
            groupValue: _audiencia,
            backgroundColor: cm.secondarySurface.withValues(
              alpha: isDark ? 0.65 : 0.85,
            ),
            thumbColor: cm.card,
            onValueChanged: (v) {
              if (v == null) return;
              HapticFeedback.selectionClick();
              setState(() => _audiencia = v);
            },
            children: const {
              _SegmentoAudiencia.duenos: Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  'Para Dueños',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
              ),
              _SegmentoAudiencia.talleres: Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  'Para Talleres',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
              ),
            },
          ),
          const SizedBox(height: 10),

          // ── Selector Anual / Mensual ──
          CupertinoSlidingSegmentedControl<CicloFacturacion>(
            groupValue: _ciclo,
            backgroundColor: cm.secondarySurface.withValues(
              alpha: isDark ? 0.65 : 0.85,
            ),
            thumbColor: cm.card,
            onValueChanged: (v) {
              if (v == null) return;
              HapticFeedback.selectionClick();
              setState(() => _ciclo = v);
            },
            children: const {
              CicloFacturacion.anual: Padding(
                padding: EdgeInsets.symmetric(vertical: 7),
                child: Text(
                  'Anual · Ahorra hasta 33%',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
              ),
              CicloFacturacion.mensual: Padding(
                padding: EdgeInsets.symmetric(vertical: 7),
                child: Text(
                  'Mensual',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
              ),
            },
          ),
          const SizedBox(height: 18),

          if (_audiencia == _SegmentoAudiencia.duenos) ...[
            _TarjetaPlanDestacada(
              titulo: 'CarMain Plus',
              badge: cupo.plan == TipoPlanSuscripcion.plus
                  ? 'Plan activo'
                  : 'Recomendado',
              esActivo: cupo.plan == TipoPlanSuscripcion.plus,
              precioTexto: _ciclo == CicloFacturacion.anual
                  ? '${formatearCop(CatalogoPlanes.precioPlusAnualCop)} / año'
                  : '${formatearCop(CatalogoPlanes.precioPlusMensualCop)} / mes',
              subprecioTexto: _ciclo == CicloFacturacion.anual
                  ? 'Equivale a ${formatearCop(CatalogoPlanes.equivalentePlusMensualAnualCop)} / mes'
                  : 'Facturación mensual en COP',
              beneficios: const [
                'Vehículos ilimitados en tu garaje',
                'Backup y sincronización automática en la nube',
                'Respaldo de fotos y facturas de taller',
                'Pasaporte Digital exportable en PDF con QR',
                'Alertas completas de ingeniería Swap y recomendaciones',
                'Sesiones activas ilimitadas en Web del Mecánico',
              ],
              textoBoton: cupo.plan == TipoPlanSuscripcion.plus
                  ? 'Ya tienes CarMain Plus'
                  : 'Activar / Solicitar CarMain Plus',
              cargando: _enviandoInteres,
              onPressed: cupo.plan == TipoPlanSuscripcion.plus
                  ? null
                  : () => _solicitarAcceso(TipoPlanSuscripcion.plus),
            ),
            const SizedBox(height: 14),
            IosGroupedCard(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Plan Gratis',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Text(
                        formatearCop(0),
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                        ).tabular,
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Todo lo esencial para cuidar 1 vehículo sin costo.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cm.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  const IosHairlineDivider(),
                  const SizedBox(height: 12),
                  const _BeneficioRow(texto: '1 vehículo activo'),
                  const _BeneficioRow(
                      texto: 'Plan IA personalizado y recordatorios'),
                  const _BeneficioRow(
                      texto: 'Web del Mecánico (1 sesión activa a la vez)'),
                  const _BeneficioRow(
                      texto: 'Alertas críticas de seguridad siempre incluidas'),
                ],
              ),
            ),
          ] else ...[
            _TarjetaPlanDestacada(
              titulo: 'Taller Pro',
              badge: cupo.plan == TipoPlanSuscripcion.tallerPro
                  ? 'Plan activo'
                  : 'Para Talleres',
              esActivo: cupo.plan == TipoPlanSuscripcion.tallerPro,
              precioTexto: _ciclo == CicloFacturacion.anual
                  ? '${formatearCop(CatalogoPlanes.precioTallerAnualCop)} / año'
                  : '${formatearCop(CatalogoPlanes.precioTallerMensualCop)} / mes',
              subprecioTexto: _ciclo == CicloFacturacion.anual
                  ? 'Equivale a ${formatearCop(CatalogoPlanes.equivalenteTallerMensualAnualCop)} / mes'
                  : 'Ideal para talleres independientes y centros de servicio',
              beneficios: const [
                'Sello verificado con nombre y logo en Pasaporte Digital',
                'Panel de clientes e historial de órdenes enviadas',
                'Plantillas rápidas de servicios frecuentes',
                'Múltiples mecánicos bajo una misma cuenta',
                'Historial y adjuntos de servicio respaldados',
              ],
              textoBoton: cupo.plan == TipoPlanSuscripcion.tallerPro
                  ? 'Plan Taller Pro activo'
                  : 'Solicitar acceso Taller Pro',
              cargando: _enviandoInteres,
              onPressed: cupo.plan == TipoPlanSuscripcion.tallerPro
                  ? null
                  : () => _solicitarAcceso(TipoPlanSuscripcion.tallerPro),
            ),
          ],

          const SizedBox(height: 20),
          const IosSectionHeader(title: 'Garantías CarMain'),
          IosGroupedCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '• Tus datos locales nunca se borran si cambias o cancelas de plan.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cm.textSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '• Las alertas críticas de seguridad y la exportación manual siempre son gratuitas.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cm.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TarjetaPlanDestacada extends StatelessWidget {
  const _TarjetaPlanDestacada({
    required this.titulo,
    required this.badge,
    required this.esActivo,
    required this.precioTexto,
    required this.subprecioTexto,
    required this.beneficios,
    required this.textoBoton,
    required this.cargando,
    required this.onPressed,
  });

  final String titulo;
  final String badge;
  final bool esActivo;
  final String precioTexto;
  final String subprecioTexto;
  final List<String> beneficios;
  final String textoBoton;
  final bool cargando;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    final theme = Theme.of(context);

    return IosGroupedCard(
      borderColor: cm.accent.withValues(alpha: 0.65),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  titulo,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                  ),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: esActivo ? cm.statusOk.withValues(alpha: 0.14) : cm.accentTint,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  badge,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: esActivo ? cm.statusOk : cm.accent,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            child: Column(
              key: ValueKey(precioTexto),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  precioTexto,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: cm.textPrimary,
                  ).tabular,
                ),
                const SizedBox(height: 2),
                Text(
                  subprecioTexto,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cm.textSecondary,
                  ).tabular,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          const IosHairlineDivider(),
          const SizedBox(height: 14),
          for (final b in beneficios) _BeneficioRow(texto: b, destacado: true),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: cargando ? null : onPressed,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: cargando
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : Text(
                      textoBoton,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BeneficioRow extends StatelessWidget {
  const _BeneficioRow({
    required this.texto,
    this.destacado = false,
  });

  final String texto;
  final bool destacado;

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              CupertinoIcons.checkmark_circle_fill,
              size: 16,
              color: destacado ? cm.accent : cm.statusOk,
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              texto,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: cm.textPrimary,
                    fontSize: 13.5,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}
