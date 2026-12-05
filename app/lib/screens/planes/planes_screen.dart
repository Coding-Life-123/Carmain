import 'package:dio/dio.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/plan_suscripcion.dart';
import '../../providers/providers.dart';
import '../../providers/suscripcion_providers.dart';
import '../../services/compras_tienda_service.dart';
import '../../theme/ios_theme.dart';
import '../../utils/formato.dart';
import '../../widgets/ios_components.dart';
import '../cuenta/cuenta_screen.dart';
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
        child: Consumer(
          builder: (_, ref, _) {
            final plusOferta =
                ref.watch(catalogoPlanesProvider).oferta(TipoPlanSuscripcion.plus);
            final maxPlus = plusOferta.entitlements.maxVehiculos;
            final textoCupoPlus = maxPlus != null
                ? 'Pasa a CarMain Plus para guardar hasta $maxPlus vehículos.'
                : 'Pasa a CarMain Plus para ampliar tu garaje.';
            return Column(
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
                            'Límite de tu plan ($maximo/$maximo)',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            textoCupoPlus,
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
                      MaterialPageRoute(
                        builder: (_) => PlanesScreen(
                          mensajeMotivoLimite:
                              'Alcanzaste el tope de $maximo vehículo(s) de tu plan actual.',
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
                    'Ver CarMain Plus (${formatearCop(plusOferta.mensualCop)}/mes)',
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
            );
          },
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
  bool _procesandoPago = false;

  /// Builds de tienda (Android/iOS): las suscripciones digitales se cobran
  /// con la pasarela de la tienda (política de Google/Apple) — el flujo
  /// Mercado Pago queda para Web (incluyendo Safari en iOS) y otros canales.
  static bool get _esBuildDeTienda =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  ComprasTiendaService? _compras;
  final Map<String, ProductDetails> _productos = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(catalogoPlanesProvider.notifier).refrescar();
      }
    });
    if (_esBuildDeTienda) {
      _compras = ComprasTiendaService(onVerificar: _verificarCompraServidor);
      _compras!.resultados.listen(_onResultadoCompra);
      _cargarProductos();
    }
  }

  @override
  void dispose() {
    _compras?.dispose();
    super.dispose();
  }

  /// Carga los 6 productos de tienda para mostrar el precio localizado
  /// (la tienda decide moneda y monto según el país del usuario).
  Future<void> _cargarProductos() async {
    final compras = _compras;
    if (compras == null) return;
    if (!await compras.disponible()) return;
    for (final id in [
      'carmain.basico.mensual',
      'carmain.basico.anual',
      'carmain.plus.mensual',
      'carmain.plus.anual',
      'carmain.taller.mensual',
      'carmain.taller.anual',
    ]) {
      final producto = await compras.producto(id);
      if (producto != null && mounted) {
        setState(() => _productos[id] = producto);
      }
    }
  }

  /// Verificación de una compra de tienda contra NUESTRO servidor (la
  /// única fuente de verdad del plan): Google consulta la Play Developer
  /// API; Apple valida el JWS firmado contra la raíz de Apple.
  Future<bool> _verificarCompraServidor(PurchaseDetails compra) async {
    try {
      final cuentaID = ref.read(cuentaActualProvider)?.id;
      if (cuentaID == null) return false;
      final api = ref.read(apiClientProvider);

      CuentaUsuario cuenta;
      if (defaultTargetPlatform == TargetPlatform.android) {
        cuenta = await api.verificarSuscripcionGoogle(
          purchaseToken: compra.verificationData.serverVerificationData,
          productoId: compra.productID,
        );
      } else {
        cuenta = await api.verificarSuscripcionApple(
          jws: compra.verificationData.serverVerificationData,
          productoId: compra.productID,
        );
      }
      await ref.read(cuentaActualProvider.notifier).actualizarLocal(cuenta);
      return true;
    } catch (e) {
      debugPrint('[compras] verificación con servidor falló: $e');
      return false;
    }
  }

  void _onResultadoCompra(ResultadoCompra resultado) {
    if (!mounted) return;
    switch (resultado) {
      case ResultadoCompra.verificada:
        setState(() => _procesandoPago = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('¡Compra verificada! Plan activado.'),
            backgroundColor: Color(0xFF10B981),
          ),
        );
      case ResultadoCompra.pendiente:
        setState(() => _procesandoPago = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
                'Pago en proceso — la tienda te avisará cuando se complete.'),
          ),
        );
      case ResultadoCompra.error:
        setState(() => _procesandoPago = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No se pudo completar la compra — intenta de nuevo.'),
          ),
        );
    }
  }

  /// Compra con la pasarela de la tienda (Android: Google Play Billing,
  /// iOS: Apple IAP). El cuentaID viaja en la compra para que el servidor
  /// la vincule; la tienda muestra su propio checkout con el precio
  /// localizado.
  Future<void> _suscribirseTienda(TipoPlanSuscripcion plan) async {
    final compras = _compras;
    if (compras == null) return;

    var cuenta = ref.read(cuentaActualProvider);
    if (cuenta == null) {
      final nueva = await CuentaAuthSheet.mostrar(context, modoRegistro: true);
      if (nueva == null || !mounted) return;
      cuenta = nueva;
    }

    final productoId = _productoIdDe(plan, _ciclo);
    final producto = _productos[productoId] ?? await compras.producto(productoId);
    if (producto == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('El producto no está disponible en tu tienda.'),
        ),
      );
      return;
    }

    setState(() => _procesandoPago = true);
    final ok = await compras.comprar(producto, cuenta!.id);
    if (!ok && mounted) {
      setState(() => _procesandoPago = false);
    }
    // El resto del flujo llega por el stream (verificada/pendiente/error).
  }

  /// ID de producto de tienda para un plan+ciclo (idéntico en Play y ASC).
  String _productoIdDe(TipoPlanSuscripcion plan, CicloFacturacion ciclo) {
    final sufijo = switch (plan) {
      TipoPlanSuscripcion.basico => 'basico',
      TipoPlanSuscripcion.plus => 'plus',
      TipoPlanSuscripcion.tallerPro => 'taller',
      TipoPlanSuscripcion.gratis => 'basico',
    };
    return 'carmain.$sufijo.'
        '${ciclo == CicloFacturacion.anual ? 'anual' : 'mensual'}';
  }

  /// Punto de entrada del botón: tienda en builds de tienda, MP en el resto.
  Future<void> _activarPlan(TipoPlanSuscripcion plan) {
    if (_esBuildDeTienda) return _suscribirseTienda(plan);
    return _suscribirse(plan);
  }

  Future<void> _abrirAuth({bool registro = false}) async {
    final estabaSinCuenta = ref.read(cuentaActualProvider) == null;
    final cuenta =
        await CuentaAuthSheet.mostrar(context, modoRegistro: registro);
    if (cuenta != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Sesión activa: ${cuenta.email} (${cuenta.plan.label})'),
        ),
      );
      if (estabaSinCuenta) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    }
  }

  /// Suscripción con Mercado Pago: el servidor crea el preapproval y
  /// devuelve el init_point del checkout hospedado — el pago (y la
  /// vinculación de la tarjeta para los cobros automáticos) ocurre en el
  /// navegador, nunca dentro de la app.
  Future<void> _suscribirse(TipoPlanSuscripcion plan) async {
    // Requiere cuenta: sin ella, primero crear/iniciar sesión.
    var cuenta = ref.read(cuentaActualProvider);
    if (cuenta == null) {
      final nueva = await CuentaAuthSheet.mostrar(context, modoRegistro: true);
      if (nueva == null || !mounted) return;
      cuenta = nueva;
    }

    setState(() => _procesandoPago = true);
    try {
      final url = await ref.read(apiClientProvider).iniciarSuscripcion(
            plan: plan,
            ciclo: _ciclo,
          );
      if (!mounted) return;

      final abrio = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
      if (!mounted) return;
      if (!abrio) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No pudimos abrir el navegador. Intenta de nuevo.'),
          ),
        );
        return;
      }

      // Al volver de pagar: invitar a verificar el estado.
      _mostrarDialogoYaPague(plan);
    } on DioException catch (e) {
      if (!mounted) return;
      final status = e.response?.statusCode;
      String msg;
      if (status == 409) {
        msg = 'Ya tienes una suscripción activa.';
      } else if (status == 503) {
        msg = 'Los pagos en línea no están configurados en este servidor.';
      } else if (status == 401) {
        msg = 'Tu sesión expiró — inicia sesión de nuevo.';
      } else {
        msg = 'No se pudo iniciar el pago: ${e.message ?? e}';
      }
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo iniciar el pago: $e')),
      );
    } finally {
      if (mounted) setState(() => _procesandoPago = false);
    }
  }

  /// Diálogo post-checkout: el usuario vuelve del navegador y confirma.
  void _mostrarDialogoYaPague(TipoPlanSuscripcion plan) {
    showCupertinoDialog<void>(
      context: context,
      builder: (dialogContext) => CupertinoAlertDialog(
        title: Text('¿Ya completaste el pago?'),
        content: Text(
          'Cuando termines el pago en Mercado Pago, vuelve aquí y verifica '
          'para activar tu plan ${plan.label} al instante.',
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Aún no'),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () {
              Navigator.pop(dialogContext);
              _verificarPago();
            },
            child: const Text('Ya pagué'),
          ),
        ],
      ),
    );
  }

  /// "Ya pagué": el servidor consulta Mercado Pago en vivo y sincroniza.
  Future<void> _verificarPago() async {
    setState(() => _procesandoPago = true);
    try {
      final res = await ref.read(apiClientProvider).verificarSuscripcion();
      await ref.read(cuentaActualProvider.notifier).actualizarLocal(res.cuenta);
      if (!mounted) return;

      final sus = res.cuenta.suscripcion;
      if (sus?.activa == true) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '¡Suscripción activa! Plan ${res.cuenta.plan.label} desbloqueado.',
            ),
            backgroundColor: const Color(0xFF10B981),
          ),
        );
      } else if (sus?.estado == 'pending') {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
                'Tu pago aún está en proceso — verifica en unos segundos.'),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                'Estado de suscripción: ${sus?.estado ?? 'sin suscripción'}'),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo verificar: $e')),
      );
    } finally {
      if (mounted) setState(() => _procesandoPago = false);
    }
  }

  /// Cancela la suscripción (entitlements hasta el fin del período pagado).
  /// Las suscripciones de TIENDA no se pueden cancelar programáticamente:
  /// se gestionan en los ajustes de la tienda (el webhook de cancelación
  /// hace el resto). Las de Mercado Pago se cancelan contra el servidor.
  Future<void> _cancelarSuscripcion() async {
    final sus = ref.read(cuentaActualProvider)?.suscripcion;
    final esTienda =
        sus?.proveedor == 'google_play' || sus?.proveedor == 'app_store';

    if (esTienda) {
      final confirmo = await mostrarConfirmacionAdaptativa(
        context: context,
        titulo: 'Cancelar suscripción',
        mensaje:
            'Las suscripciones de ${sus!.proveedor == 'google_play' ? 'Google Play' : 'App Store'} '
            'se gestionan desde tu cuenta de la tienda. Te llevamos a los '
            'ajustes de suscripciones — tu plan sigue activo hasta el fin '
            'del período ya pagado.',
        textoConfirmar: 'Abrir ajustes',
      );
      if (!confirmo || !mounted) return;
      final url = sus.proveedor == 'google_play'
          ? 'https://play.google.com/store/account/subscriptions'
          : 'itms-apps://apps.apple.com/account/subscriptions';
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
      return;
    }

    final confirmo = await mostrarConfirmacionAdaptativa(
      context: context,
      titulo: 'Cancelar suscripción',
      mensaje:
          'Se cancelará el cobro automático en Mercado Pago. Tu plan sigue '
          'activo hasta el final del período ya pagado. ¿Continuar?',
      textoConfirmar: 'Cancelar suscripción',
      esDestructivo: true,
    );
    if (!confirmo || !mounted) return;

    setState(() => _procesandoPago = true);
    try {
      await ref.read(apiClientProvider).cancelarSuscripcion();
      await ref.read(cuentaActualProvider.notifier).refrescar();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'Suscripción cancelada. Tu plan sigue activo hasta el fin del período pagado.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo cancelar: $e')),
      );
    } finally {
      if (mounted) setState(() => _procesandoPago = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final cuenta = ref.watch(cuentaActualProvider);
    final cupo = ref.watch(cupoVehiculosProvider);
    final catalogo = ref.watch(catalogoPlanesProvider);
    final ofertaGratis = catalogo.oferta(TipoPlanSuscripcion.gratis);
    final ofertaBasico = catalogo.oferta(TipoPlanSuscripcion.basico);
    final ofertaPlus = catalogo.oferta(TipoPlanSuscripcion.plus);
    final ofertaTaller = catalogo.oferta(TipoPlanSuscripcion.tallerPro);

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
                        cuenta?.plan != null &&
                                cuenta!.plan != TipoPlanSuscripcion.gratis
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
                                : 'Vista previa de planes',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            cuenta != null
                                ? cuenta.email
                                : 'Inicia sesión o crea tu cuenta para suscribirte',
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
                        color: cupo.plan == TipoPlanSuscripcion.gratis &&
                                cuenta?.esAdmin != true
                            ? cm.secondarySurface
                            : cm.accentTint,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        cuenta?.esAdmin == true ? 'Admin (∞)' : cupo.plan.label,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: cupo.plan == TipoPlanSuscripcion.gratis &&
                                  cuenta?.esAdmin != true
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
                            : 'Vehículos usados: ${cupo.usados} (ilimitado)',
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
                        child: OutlinedButton.icon(
                          onPressed: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const CuentaScreen(),
                              ),
                            );
                          },
                          icon: const Icon(
                            CupertinoIcons.person_crop_circle,
                            size: 16,
                          ),
                          label: const Text('Mi Cuenta'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      TextButton(
                        onPressed: () async {
                          await ref
                              .read(cuentaActualProvider.notifier)
                              .cerrarSesion();
                          if (context.mounted) {
                            Navigator.of(context)
                                .popUntil((route) => route.isFirst);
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

          // ── Estado de la suscripción de pago (Mercado Pago) ──
          if (cuenta?.suscripcion != null) ...[
            const IosSectionHeader(title: 'Tu suscripción'),
            _TarjetaSuscripcion(
              suscripcion: cuenta!.suscripcion!,
              procesando: _procesandoPago,
              onVerificar: _verificarPago,
              onCancelar: _cancelarSuscripcion,
            ),
            const SizedBox(height: 20),
          ],

          // ── Selector Dueños / Talleres ──
          CarMainSegmentedControl<_SegmentoAudiencia>(
            groupValue: _audiencia,
            onValueChanged: (v) => setState(() => _audiencia = v),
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
          CarMainSegmentedControl<CicloFacturacion>(
            groupValue: _ciclo,
            onValueChanged: (v) => setState(() => _ciclo = v),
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
              titulo: ofertaPlus.nombre,
              badge: cupo.plan == TipoPlanSuscripcion.plus
                  ? 'Plan activo'
                  : 'Recomendado',
              esActivo: cupo.plan == TipoPlanSuscripcion.plus,
              precioTexto: _ciclo == CicloFacturacion.anual
                  ? '${formatearCop(ofertaPlus.anualCop)} / año'
                  : '${formatearCop(ofertaPlus.mensualCop)} / mes',
              subprecioTexto: _ciclo == CicloFacturacion.anual
                  ? 'Equivale a ${formatearCop(ofertaPlus.equivalenteMensualAnualCop)} / mes'
                  : 'Facturación mensual en COP',
              beneficios: [
                'Hasta ${ofertaPlus.entitlements.maxVehiculos ?? 10} vehículos activos en tu garaje',
                'Plan IA personalizado y búsqueda de motores (${ofertaPlus.entitlements.maxConsultasIaMes}/mes)',
                'Backup y sincronización automática en la nube',
                'Pasaporte Digital exportable en PDF con QR',
                'Alertas completas de ingeniería Swap y recomendaciones',
                'Hasta ${ofertaPlus.entitlements.maxSesionesActivas ?? 10} sesiones activas en Web del Mecánico',
              ],
              textoBoton: cupo.plan == TipoPlanSuscripcion.plus
                  ? 'Ya tienes CarMain Plus'
                  : _esBuildDeTienda
                      ? 'Suscribirme'
                      : 'Suscribirme con Mercado Pago',
              cargando: _procesandoPago,
              onPressed: cupo.plan == TipoPlanSuscripcion.plus
                  ? null
                  : () => _activarPlan(TipoPlanSuscripcion.plus),
            ),
            const SizedBox(height: 14),
            _TarjetaPlanDestacada(
              titulo: ofertaBasico.nombre,
              badge: cupo.plan == TipoPlanSuscripcion.basico
                  ? 'Plan activo'
                  : 'Esencial IA',
              esActivo: cupo.plan == TipoPlanSuscripcion.basico,
              precioTexto: _ciclo == CicloFacturacion.anual
                  ? '${formatearCop(ofertaBasico.anualCop)} / año'
                  : '${formatearCop(ofertaBasico.mensualCop)} / mes',
              subprecioTexto: _ciclo == CicloFacturacion.anual
                  ? 'Equivale a ${formatearCop(ofertaBasico.equivalenteMensualAnualCop)} / mes'
                  : 'Facturación mensual en COP',
              beneficios: [
                '${ofertaBasico.entitlements.maxVehiculos ?? 1} vehículo activo en tu garaje',
                'Plan IA personalizado y búsqueda de motores (${ofertaBasico.entitlements.maxConsultasIaMes}/mes)',
                'Backup en la nube de tu historial y plan',
                'Web del Mecánico (${ofertaBasico.entitlements.maxSesionesActivas ?? 1} sesión activa a la vez)',
              ],
              textoBoton: cupo.plan == TipoPlanSuscripcion.basico
                  ? 'Ya tienes CarMain Básico'
                  : _esBuildDeTienda
                      ? 'Suscribirme'
                      : 'Suscribirme con Mercado Pago',
              cargando: _procesandoPago,
              onPressed: cupo.plan == TipoPlanSuscripcion.basico
                  ? null
                  : () => _activarPlan(TipoPlanSuscripcion.basico),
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
                          'Plan ${ofertaGratis.nombre}',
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
                    'Gestión local de ${ofertaGratis.entitlements.maxVehiculos ?? 1} vehículo con plan base, sin IA ni nube.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cm.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  const IosHairlineDivider(),
                  const SizedBox(height: 12),
                  _BeneficioRow(
                      texto:
                          '${ofertaGratis.entitlements.maxVehiculos ?? 1} vehículo activo'),
                  const _BeneficioRow(
                      texto: 'Plan base local y recordatorios (sin IA)'),
                  _BeneficioRow(
                      texto:
                          'Web del Mecánico (${ofertaGratis.entitlements.maxSesionesActivas ?? 1} sesión activa a la vez)'),
                  const _BeneficioRow(
                      texto: 'Backup local manual (.json) en tu dispositivo'),
                ],
              ),
            ),
          ] else ...[
            _TarjetaPlanDestacada(
              titulo: ofertaTaller.nombre,
              badge: cupo.plan == TipoPlanSuscripcion.tallerPro
                  ? 'Plan activo'
                  : 'Para Talleres',
              esActivo: cupo.plan == TipoPlanSuscripcion.tallerPro,
              precioTexto: _ciclo == CicloFacturacion.anual
                  ? '${formatearCop(ofertaTaller.anualCop)} / año'
                  : '${formatearCop(ofertaTaller.mensualCop)} / mes',
              subprecioTexto: _ciclo == CicloFacturacion.anual
                  ? 'Equivale a ${formatearCop(ofertaTaller.equivalenteMensualAnualCop)} / mes'
                  : 'Ideal para talleres independientes y centros de servicio',
              beneficios: [
                'Hasta ${ofertaTaller.entitlements.maxVehiculos ?? 50} vehículos activos y ${ofertaTaller.entitlements.maxSesionesActivas ?? 50} sesiones simultáneas',
                'Sello verificado con nombre y logo en Pasaporte Digital',
                'Investigación IA prioritaria (${ofertaTaller.entitlements.maxConsultasIaMes} consultas/mes)',
                'Panel de clientes e historial de órdenes enviadas',
                'Plantillas rápidas de servicios frecuentes',
                'Historial y adjuntos de servicio respaldados',
              ],
              textoBoton: cupo.plan == TipoPlanSuscripcion.tallerPro
                  ? 'Plan Taller Pro activo'
                  : _esBuildDeTienda
                      ? 'Suscribirme'
                      : 'Suscribirme con Mercado Pago',
              cargando: _procesandoPago,
              onPressed: cupo.plan == TipoPlanSuscripcion.tallerPro
                  ? null
                  : () => _activarPlan(TipoPlanSuscripcion.tallerPro),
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

/// Tarjeta de estado de la suscripción de Mercado Pago: estado vigente,
/// próximo cobro, banner de cobro rechazado (past_due) y acciones.
class _TarjetaSuscripcion extends StatelessWidget {
  const _TarjetaSuscripcion({
    required this.suscripcion,
    required this.procesando,
    required this.onVerificar,
    required this.onCancelar,
  });

  final SuscripcionUsuario suscripcion;
  final bool procesando;
  final VoidCallback onVerificar;
  final VoidCallback onCancelar;

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    final theme = Theme.of(context);

    final pastDue = suscripcion.estado == 'past_due';
    final activa = suscripcion.estado == 'activa';
    final color = pastDue
        ? cm.statusVencido
        : activa
            ? cm.statusOk
            : cm.textTertiary;

    final etiquetaEstado = switch (suscripcion.estado) {
      'activa' => 'Activa',
      'past_due' => 'Cobro rechazado — en gracia',
      'pending' => 'Pago pendiente',
      'cancelada' => 'Cancelada',
      'expirada' => 'Expirada',
      _ => suscripcion.estado,
    };

    return IosGroupedCard(
      padding: const EdgeInsets.all(16),
      borderColor: pastDue ? cm.statusVencido.withValues(alpha: 0.4) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                activa
                    ? CupertinoIcons.checkmark_shield_fill
                    : pastDue
                        ? CupertinoIcons.exclamationmark_triangle_fill
                        : CupertinoIcons.clock_fill,
                color: color,
                size: 20,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  etiquetaEstado,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
              ),
              Text(
                suscripcion.ciclo == 'anual' ? 'Anual' : 'Mensual',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cm.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          if (suscripcion.fechaFin != null && activa) ...[
            const SizedBox(height: 8),
            Text(
              'Próximo cobro automático: ${formatearFecha(suscripcion.fechaFin!)}',
              style: theme.textTheme.bodySmall?.copyWith(color: cm.textSecondary),
            ),
          ],
          if (pastDue) ...[
            const SizedBox(height: 8),
            Text(
              'Tu último cobro fue rechazado. Mercado Pago reintentará '
              'automáticamente — actualiza tu medio de pago en la app de '
              'Mercado Pago si es necesario. Tu plan sigue activo durante '
              'la gracia.',
              style: theme.textTheme.bodySmall?.copyWith(color: color),
            ),
          ],
          if (suscripcion.estado == 'pending') ...[
            const SizedBox(height: 8),
            Text(
              'Iniciaste una suscripción pero el pago aún no se ha '
              'completado. Ábrela desde tu navegador y vuelve aquí.',
              style: theme.textTheme.bodySmall?.copyWith(color: cm.textSecondary),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: procesando ? null : onVerificar,
                  icon: procesando
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CupertinoActivityIndicator(),
                        )
                      : const Icon(CupertinoIcons.arrow_clockwise, size: 15),
                  label: const Text('Ya pagué · Verificar'),
                ),
              ),
              if (activa || pastDue) ...[
                const SizedBox(width: 10),
                TextButton(
                  onPressed: procesando ? null : onCancelar,
                  child: Text(
                    'Cancelar',
                    style: TextStyle(color: cm.statusVencido),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
