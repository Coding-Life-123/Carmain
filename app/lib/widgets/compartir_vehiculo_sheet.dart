import 'package:dio/dio.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../data/vehiculo_repository.dart';
import '../database/database.dart';
import '../models/plan_suscripcion.dart';
import '../models/snapshot_mecanico.dart';
import '../models/vehiculo.dart';
import '../providers/providers.dart';
import '../providers/sesiones_providers.dart';
import '../providers/suscripcion_providers.dart';
import '../screens/planes/cuenta_auth_sheet.dart';
import '../screens/planes/planes_screen.dart';
import '../theme/ios_theme.dart';
import '../utils/formato.dart';
import 'ios_components.dart';

/// Modal para compartir la ficha técnica y plan de mantenimiento del vehículo
/// con el mecánico o taller mediante enlace web o código QR.
class CompartirVehiculoSheet extends ConsumerStatefulWidget {
  final Vehiculo vehiculo;

  const CompartirVehiculoSheet({super.key, required this.vehiculo});

  static Future<void> mostrar(BuildContext context, Vehiculo vehiculo) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => CompartirVehiculoSheet(vehiculo: vehiculo),
    );
  }

  @override
  ConsumerState<CompartirVehiculoSheet> createState() =>
      _CompartirVehiculoSheetState();
}

class _CompartirVehiculoSheetState extends ConsumerState<CompartirVehiculoSheet> {
  Duration _duracion = const Duration(hours: 24);
  bool _incluirPlaca = false;
  bool _incluirVin = false;
  bool _incluirNotas = false;
  bool _incluirHistorial = true;

  bool _generando = false;
  bool _esErrorCupo = false;
  bool _forzarMenuConfig = false;
  String? _error;
  final Set<String> _revocandoCodigos = {};
  ({String codigo, String? tokenLargo, DateTime expiraEn})? _sesionGenerada;

  @override
  void initState() {
    super.initState();
    Future.microtask(_conciliarSesionesConServidor);
  }

  Future<void> _conciliarSesionesConServidor() async {
    if (!mounted) return;
    ref.invalidate(sincronizarPropuestasRemotasProvider(widget.vehiculo.id));
    try {
      await ref.read(sincronizarPropuestasRemotasProvider(widget.vehiculo.id).future);
    } catch (_) {}
    if (!mounted) return;
    final activas =
        await ref.read(sesionesActivasProvider(widget.vehiculo.id).future);
    if (!mounted) return;
    if (_sesionGenerada != null &&
        !activas.any((s) => s.id == _sesionGenerada!.codigo)) {
      setState(() {
        _sesionGenerada = null;
        _forzarMenuConfig = false;
      });
    }
  }

  String _construirUrl(String base, String codigo, String? tokenLargo) {
    final token = tokenLargo != null && tokenLargo.isNotEmpty ? tokenLargo : codigo;
    return '$base/m?s=$token';
  }

  Future<String> _obtenerDeviceId() async {
    const key = 'carmain_dueno_device_id';
    final prefs = ref.read(sharedPreferencesProvider);
    final existente = prefs?.getString(key);
    if (existente != null && existente.isNotEmpty) return existente;
    final nuevo = 'dueno_${VehiculoRepository.newId()}';
    if (prefs != null) {
      await prefs.setString(key, nuevo);
    }
    return nuevo;
  }

  Future<void> _generarEnlace() async {
    setState(() {
      _generando = true;
      _esErrorCupo = false;
      _error = null;
    });

    try {
      final deviceId = await _obtenerDeviceId();
      final plan = await ref.read(planProvider(widget.vehiculo.id).future);
      final registros =
          await ref.read(registrosProvider(widget.vehiculo.id).future);

      final snapshot = SnapshotMecanico.generar(
        vehiculo: widget.vehiculo,
        plan: plan,
        registros: registros,
        incluirPlaca: _incluirPlaca,
        incluirVin: _incluirVin,
        incluirNotasUso: _incluirNotas,
        incluirHistorial: _incluirHistorial,
      );

      final api = ref.read(apiClientProvider);
      final res = await api.crearSesionDetallada(
        vehiculoId: widget.vehiculo.id,
        duracion: _duracion,
        snapshot: snapshot,
        deviceId: deviceId,
      );

      final repo = ref.read(repositoryProvider);
      await repo.saveSesionMecanico(
        codigo: res.codigo,
        tokenLargo: res.tokenLargo,
        vehiculoId: widget.vehiculo.id,
        duenoDeviceId: deviceId,
        expiresAt: res.expiraEn,
      );

      ref.invalidate(sesionesActivasProvider(widget.vehiculo.id));

      if (mounted) {
        setState(() {
          _sesionGenerada = res;
          _forzarMenuConfig = false;
          _generando = false;
        });
      }
    } on QuotaExceededException catch (e) {
      if (mounted) {
        setState(() {
          _esErrorCupo = true;
          _error = e.mensaje;
          _generando = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _esErrorCupo = false;
          _error = 'No se pudo conectar con el servidor: $e';
          _generando = false;
        });
      }
    }
  }

  Future<void> _revocarSesion(String codigo) async {
    if (_revocandoCodigos.contains(codigo)) return;
    setState(() {
      _revocandoCodigos.add(codigo);
      _error = null;
    });

    try {
      await ref.read(apiClientProvider).revocarSesion(codigo);
      await ref.read(repositoryProvider).revocarSesionMecanico(codigo);
      ref.invalidate(sesionesActivasProvider(widget.vehiculo.id));

      if (mounted) {
        setState(() {
          if (_sesionGenerada?.codigo == codigo) {
            _sesionGenerada = null;
          }
          _forzarMenuConfig = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Sesión revocada. El enlace dejó de estar activo.'),
          ),
        );
      }
    } on DioException catch (e) {
      if (mounted) {
        final status = e.response?.statusCode;
        final msg = status == 401
            ? 'Inicia sesión en tu cuenta para revocar el acceso en el servidor.'
            : 'No se pudo revocar la sesión en el servidor.';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg)),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error al revocar la sesión: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _revocandoCodigos.remove(codigo));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cm = context.cmColors;
    final serverUrl = ref.watch(servidorUrlProvider);
    final authToken = ref.watch(authTokenProvider);
    final sesionesAsync = ref.watch(sesionesActivasProvider(widget.vehiculo.id));
    final sesionesActuales = sesionesAsync.value ?? const <SesionMecanicoRow>[];
    final ({String codigo, String? tokenLargo, DateTime expiraEn})?
        sesionMostrada = _forzarMenuConfig
            ? null
            : (_sesionGenerada ??
                (sesionesActuales.isNotEmpty
                    ? (
                        codigo: sesionesActuales.first.id,
                        tokenLargo: sesionesActuales.first.tokenLargo,
                        expiraEn: sesionesActuales.first.expiresAt,
                      )
                    : null));

    return DraggableScrollableSheet(
      initialChildSize: 0.85,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      expand: false,
      builder: (context, scrollController) {
        return ListView(
          controller: scrollController,
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: cm.accentTint,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(CupertinoIcons.share, size: 18, color: cm.accent),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Compartir con taller',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  icon: Icon(CupertinoIcons.xmark_circle_fill,
                      color: cm.textTertiary),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'El mecánico abrirá la ficha técnica sin instalar nada y te enviará su propuesta de trabajo.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: cm.textSecondary,
              ),
            ),
            const SizedBox(height: 20),

            if (authToken == null) ...[
              IosGroupedCard(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(CupertinoIcons.lock_shield, color: cm.accent, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Inicia sesión para compartir con el taller',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Las sesiones seguras para el mecánico se asocian a tu cuenta para proteger tus datos y controlar accesos activos.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cm.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: () => CuentaAuthSheet.mostrar(context),
                      icon: const Icon(CupertinoIcons.person_crop_circle, size: 18),
                      label: const Text('Iniciar sesión'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),
              const IosHairlineDivider(),
              const SizedBox(height: 18),
            ] else if (sesionMostrada != null) ...[
              _buildResultadoSesion(context, serverUrl, sesionMostrada),
              const SizedBox(height: 22),
              const IosHairlineDivider(),
              const SizedBox(height: 18),
            ] else ...[
              _buildConfiguracionPrivacidad(context),
              const SizedBox(height: 20),
              if (_error != null) ...[
                IosGroupedCard(
                  borderColor: cm.statusVencido.withValues(alpha: 0.4),
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _error!,
                        style: TextStyle(color: cm.statusVencido, fontSize: 13),
                      ),
                      if (_esErrorCupo) ...[
                        const SizedBox(height: 8),
                        TextButton(
                          onPressed: () {
                            Navigator.of(context).pop();
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => PlanesScreen(
                                  mensajeMotivoLimite: _error,
                                ),
                              ),
                            );
                          },
                          child: const Text('Ver CarMain Plus'),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 14),
              ],
              FilledButton.icon(
                onPressed: _generando ? null : _generarEnlace,
                icon: _generando
                    ? const CupertinoActivityIndicator(radius: 9)
                    : const Icon(CupertinoIcons.link, size: 18),
                label: Text(
                  _generando ? 'Generando...' : 'Generar enlace y código QR',
                ),
              ),
              const SizedBox(height: 22),
              const IosHairlineDivider(),
              const SizedBox(height: 18),
            ],

            // Lista de sesiones activas
            const IosSectionHeader(title: 'Sesiones activas'),
            sesionesAsync.when(
              loading: () => const Center(child: CupertinoActivityIndicator()),
              error: (err, _) => Text('Error cargando sesiones: $err'),
              data: (sesiones) {
                if (sesiones.isEmpty) {
                  return Text(
                    'No hay sesiones activas para este vehículo.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cm.textSecondary,
                    ),
                  );
                }
                return IosGroupedCard(
                  child: Column(
                    children: [
                      for (var i = 0; i < sesiones.length; i++) ...[
                        if (i > 0) const IosHairlineDivider(indent: 16),
                        ListTile(
                          onTap: () {
                            setState(() {
                              _forzarMenuConfig = false;
                              _sesionGenerada = (
                                codigo: sesiones[i].id,
                                tokenLargo: sesiones[i].tokenLargo,
                                expiraEn: sesiones[i].expiresAt,
                              );
                            });
                          },
                          title: Text(
                            'Código: ${sesiones[i].id}',
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          subtitle: Text(
                            'Vence: ${formatearFecha(sesiones[i].expiresAt)} ${sesiones[i].expiresAt.hour.toString().padLeft(2, '0')}:${sesiones[i].expiresAt.minute.toString().padLeft(2, '0')}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: cm.textSecondary,
                            ).tabular,
                          ),
                          trailing: TextButton(
                            style: TextButton.styleFrom(
                              foregroundColor: cm.statusVencido,
                            ),
                            onPressed: _revocandoCodigos.contains(sesiones[i].id)
                                ? null
                                : () => _revocarSesion(sesiones[i].id),
                            child: _revocandoCodigos.contains(sesiones[i].id)
                                ? const CupertinoActivityIndicator(radius: 9)
                                : const Text('Revocar'),
                          ),
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
          ],
        );
      },
    );
  }

  Widget _buildConfiguracionPrivacidad(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const IosSectionHeader(title: 'Duración del enlace'),
        SizedBox(
          width: double.infinity,
          child: CarMainSegmentedControl<Duration>(
            groupValue: _duracion,
            onValueChanged: (val) => setState(() => _duracion = val),
            children: {
              const Duration(hours: 1): const Padding(
                padding: EdgeInsets.symmetric(vertical: 7),
                child: Text('1 hora', style: TextStyle(fontSize: 13)),
              ),
              const Duration(hours: 24): const Padding(
                padding: EdgeInsets.symmetric(vertical: 7),
                child: Text('24 horas', style: TextStyle(fontSize: 13)),
              ),
              const Duration(days: 7): const Padding(
                padding: EdgeInsets.symmetric(vertical: 7),
                child: Text('7 días', style: TextStyle(fontSize: 13)),
              ),
            },
          ),
        ),
        const SizedBox(height: 18),
        const IosSectionHeader(title: 'Privacidad y datos'),
        IosGroupedCard(
          child: Column(
            children: [
              SwitchListTile.adaptive(
                contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                title: const Text('Incluir historial previo'),
                subtitle: const Text(
                    'Permite al mecánico ver fechas y mantenimientos anteriores'),
                value: _incluirHistorial,
                onChanged: (v) => setState(() => _incluirHistorial = v),
              ),
              const IosHairlineDivider(indent: 14),
              SwitchListTile.adaptive(
                contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                title: const Text('Incluir placa'),
                subtitle: const Text(
                    'Identifica el vehículo ante tránsito y aseguradoras'),
                value: _incluirPlaca,
                onChanged: (v) => setState(() => _incluirPlaca = v),
              ),
              const IosHairlineDivider(indent: 14),
              SwitchListTile.adaptive(
                contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                title: const Text('Incluir VIN / Número de chasis'),
                subtitle:
                    const Text('Útil para compra de repuestos en concesionario'),
                value: _incluirVin,
                onChanged: (v) => setState(() => _incluirVin = v),
              ),
              const IosHairlineDivider(indent: 14),
              SwitchListTile.adaptive(
                contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                title: const Text('Incluir notas de uso'),
                value: _incluirNotas,
                onChanged: (v) => setState(() => _incluirNotas = v),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildResultadoSesion(
    BuildContext context,
    String baseUrl,
    ({String codigo, String? tokenLargo, DateTime expiraEn}) sesion,
  ) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final url = _construirUrl(baseUrl, sesion.codigo, sesion.tokenLargo);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(
        children: [
          Center(
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
              ),
              child: QrImageView(
                data: url,
                version: QrVersions.auto,
                size: 170.0,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'Código corto para el mecánico',
            style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                sesion.codigo,
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  letterSpacing: 4,
                  fontFamily: 'monospace',
                  color: cs.primary,
                ),
              ),
              IconButton(
                icon: const Icon(Icons.copy, size: 20),
                tooltip: 'Copiar código',
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: sesion.codigo));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Código copiado al portapapeles')),
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: () {
                    final texto =
                        '¡Hola! Te comparto la ficha técnica y el plan de mantenimiento de mi ${widget.vehiculo.nombreCompleto}:\n\n$url\n\nCódigo de acceso: ${sesion.codigo}';
                    Share.share(texto);
                  },
                  icon: const Icon(Icons.send_rounded),
                  label: const Text('Enviar WhatsApp'),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                icon: const Icon(Icons.link),
                tooltip: 'Copiar enlace completo',
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: url));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Enlace copiado al portapapeles')),
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
              runSpacing: 4,
              children: [
                TextButton.icon(
                  onPressed: () => setState(() => _forzarMenuConfig = true),
                  icon: const Icon(CupertinoIcons.add, size: 16),
                  label: const Text('Nuevo enlace'),
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: context.cmColors.statusVencido,
                  ),
                  onPressed: _revocandoCodigos.contains(sesion.codigo)
                      ? null
                      : () => _revocarSesion(sesion.codigo),
                  icon: _revocandoCodigos.contains(sesion.codigo)
                      ? const CupertinoActivityIndicator(radius: 8)
                      : const Icon(CupertinoIcons.xmark_circle, size: 16),
                  label: const Text('Revocar'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

