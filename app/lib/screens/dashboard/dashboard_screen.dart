import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/providers.dart';
import '../../providers/suscripcion_providers.dart';
import '../../services/api_client.dart';
import '../garage/garage_shell_screen.dart';

export '../garage/garaje_sidebar.dart' show FiltroEstadoDashboard;

/// Wrapper de compatibilidad sobre [GarageShellScreen] con el menú lateral de
/// garaje abierto inicialmente.
class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const GarageShellScreen(abrirMenuInicialmente: true);
  }
}

/// Diálogo de edición del servidor: URL + API key + probe de conexión.
/// Disponible para tests (@visibleForTesting). No expuesto en la UI del usuario.
@visibleForTesting
class EditarServidorDialog extends ConsumerStatefulWidget {
  const EditarServidorDialog({
    super.key,
    required this.initialUrl,
    required this.initialApiKey,
    this.probeOverride,
  });

  final String initialUrl;
  final String initialApiKey;
  final Future<Duration> Function()? probeOverride;

  @override
  ConsumerState<EditarServidorDialog> createState() =>
      _EditarServidorDialogState();
}

class _EditarServidorDialogState extends ConsumerState<EditarServidorDialog> {
  late final TextEditingController _urlController;
  late final TextEditingController _keyController;
  String? _error;
  _EstadoProbe _probe = _EstadoProbe.inactivo;
  int? _probeMs;
  String? _probeError;

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController(text: widget.initialUrl);
    _keyController = TextEditingController(text: widget.initialApiKey);
  }

  @override
  void dispose() {
    _urlController.dispose();
    _keyController.dispose();
    super.dispose();
  }

  Future<void> _probar() async {
    final url = _urlController.text.trim();
    final err = _validarUrl(url);
    if (err != null) {
      if (!mounted) return;
      setState(() {
        _error = err;
        _probe = _EstadoProbe.inactivo;
      });
      return;
    }
    if (!mounted) return;
    setState(() {
      _probe = _EstadoProbe.probando;
      _probeError = null;
    });
    final probe = widget.probeOverride ??
        () => ApiClient.probarConexion(
              baseUrl: ServidorUrlNotifier.normalizar(url),
              apiKey: _keyController.text.trim(),
            );
    try {
      final latencia = await probe();
      if (!mounted) return;
      setState(() {
        _probe = _EstadoProbe.ok;
        _probeMs = latencia.inMilliseconds;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _probe = _EstadoProbe.error;
        _probeError = _mensajeProbe(e);
      });
    }
  }

  Future<void> _guardar() async {
    final url = _urlController.text.trim();
    final err = _validarUrl(url);
    if (err != null) {
      setState(() => _error = err);
      return;
    }

    // S-18: cambiar de servidor redirige TODOS los datos (API key, snapshot,
    // peticiones) al destino nuevo. Exigir confirmación explícita y no
    // reenviar el token de cuenta al servidor nuevo: se cierra la sesión
    // y el usuario vuelve a autenticarse contra el nuevo destino.
    final normalizada = ServidorUrlNotifier.normalizar(url);
    final actual = ServidorUrlNotifier.normalizar(widget.initialUrl);
    if (normalizada != actual) {
      final confirmo = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('¿Apuntar a otro servidor?'),
          content: const Text(
            'La app enviará desde ahora tus datos de vehículo y todas las '
            'peticiones a este servidor nuevo.\n\n'
            'Por seguridad se cerrará tu sesión: deberás volver a iniciar '
            'sesión contra el nuevo servidor.\n\n'
            'Solo apunta a servidores de tu confianza.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Cambiar servidor'),
            ),
          ],
        ),
      );
      if (confirmo != true) return;
      // El token de la cuenta NUNCA viaja al servidor nuevo sin re-login.
      await ref.read(authTokenProvider.notifier).setToken(null);
      await ref.read(cuentaActualProvider.notifier).actualizarLocal(null);
    }

    await ref.read(servidorUrlProvider.notifier).setUrl(url);
    await ref
        .read(servidorApiKeyProvider.notifier)
        .setApiKey(_keyController.text);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Servidor Backend'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _urlController,
            autofocus: true,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              hintText: 'http://192.168.1.50:8080',
              errorText: _error,
            ),
            onChanged: (_) {
              // Reconstruir siempre: el indicador de "servidor no oficial"
              // (S-18) debe reaccionar en vivo mientras se escribe la URL.
              setState(() => _error = null);
            },
          ),
          if (_esUrlNoOficial(_urlController.text)) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(Icons.warning_amber_rounded,
                    size: 18, color: Theme.of(context).colorScheme.error),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Servidor no oficial: la app enviará tus datos aquí '
                    'y se cerrará tu sesión al guardar.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.error,
                        ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: _keyController,
            decoration: const InputDecoration(
              labelText: 'API Key (avanzado)',
              hintText: 'déjala vacía — solo para desarrollo',
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _probe == _EstadoProbe.probando ? null : _probar,
            icon: _probe == _EstadoProbe.probando
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.wifi_tethering),
            label: Text(_probe == _EstadoProbe.probando
                ? 'Probando…'
                : 'Probar conexión'),
          ),
          if (_probe == _EstadoProbe.ok)
            Text(
              'Conectado — $_probeMs ms',
              style: TextStyle(
                color: Theme.of(context).colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
            )
          else if (_probe == _EstadoProbe.error)
            Text(
              _probeError!,
              style: TextStyle(
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          const SizedBox(height: 12),
          Text(
            'Emulador Android: http://10.0.2.2:8080\n'
            'Dispositivo físico: IP LAN de este PC\n'
            'Desde cualquier red: IP de Tailscale (http://100.x.y.z:8080)\n'
            'Producción (VPS): https://<subdominio>.duckdns.org',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _guardar,
          child: const Text('Guardar'),
        ),
      ],
    );
  }

  /// true cuando la URL escrita difiere del servidor oficial del build
  /// (indicador visual S-18 mientras el override esté activo).
  bool _esUrlNoOficial(String valor) {
    final normalizada = ServidorUrlNotifier.normalizar(valor);
    return normalizada.isNotEmpty &&
        normalizada !=
            ServidorUrlNotifier.normalizar(ServidorUrlNotifier.urlPorDefecto);
  }

  String? _validarUrl(String valor) {
    final uri = Uri.tryParse(valor);
    if (uri == null || uri.host.isEmpty) return 'URL inválida';
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      return 'Debe iniciar con http:// o https://';
    }
    return null;
  }

  String _mensajeProbe(Object e) {
    if (e is DioException) {
      switch (e.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
          return 'Sin respuesta en 5 s (timeout)';
        case DioExceptionType.connectionError:
          return 'No se pudo conectar — revisa la URL o la red';
        case DioExceptionType.receiveTimeout:
          return 'El servidor tardó demasiado en responder';
        case DioExceptionType.badResponse:
          return 'El servidor respondió HTTP ${e.response?.statusCode}';
        default:
          return e.message ?? 'Error de conexión';
      }
    }
    return e.toString();
  }
}

enum _EstadoProbe { inactivo, probando, ok, error }
