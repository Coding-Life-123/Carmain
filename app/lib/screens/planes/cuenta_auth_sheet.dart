import 'package:dio/dio.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/plan_suscripcion.dart';
import '../../providers/suscripcion_providers.dart';
import '../../theme/ios_theme.dart';
import '../../widgets/ios_components.dart';

enum _ModoAuth { iniciarSesion, crearCuenta }

/// Hoja modal estilo iOS para iniciar sesión o crear cuenta en el servidor.
class CuentaAuthSheet extends ConsumerStatefulWidget {
  const CuentaAuthSheet({super.key, this.modoInicialRegistro = false});

  final bool modoInicialRegistro;

  static Future<CuentaUsuario?> mostrar(
    BuildContext context, {
    bool modoRegistro = false,
  }) {
    return showModalBottomSheet<CuentaUsuario>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => CuentaAuthSheet(modoInicialRegistro: modoRegistro),
    );
  }

  @override
  ConsumerState<CuentaAuthSheet> createState() => _CuentaAuthSheetState();
}

class _CuentaAuthSheetState extends ConsumerState<CuentaAuthSheet> {
  final _formKey = GlobalKey<FormState>();
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _nombreCtrl = TextEditingController();

  late _ModoAuth _modo = widget.modoInicialRegistro
      ? _ModoAuth.crearCuenta
      : _ModoAuth.iniciarSesion;
  bool _ocultarPassword = true;
  bool _cargando = false;
  String? _error;

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    _nombreCtrl.dispose();
    super.dispose();
  }

  Future<void> _enviar() async {
    if (!_formKey.currentState!.validate()) return;
    HapticFeedback.lightImpact();
    setState(() {
      _cargando = true;
      _error = null;
    });

    try {
      final notifier = ref.read(cuentaActualProvider.notifier);
      final cuenta = _modo == _ModoAuth.iniciarSesion
          ? await notifier.iniciarSesion(
              email: _emailCtrl.text.trim(),
              password: _passwordCtrl.text,
            )
          : await notifier.registrar(
              email: _emailCtrl.text.trim(),
              password: _passwordCtrl.text,
              nombre: _nombreCtrl.text.trim(),
            );

      if (!mounted) return;
      Navigator.of(context).pop(cuenta);
    } on DioException catch (e) {
      String msg = 'No se pudo conectar con el servidor.';
      final data = e.response?.data;
      if (data is Map && data['error'] is String) {
        msg = data['error'] as String;
      }
      if (mounted) {
        setState(() {
          _error = msg;
          _cargando = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Ocurrió un error inesperado: $e';
          _cargando = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final inset = MediaQuery.of(context).viewInsets.bottom;

    return Container(
      decoration: BoxDecoration(
        color: cm.background,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
      ),
      padding: EdgeInsets.fromLTRB(20, 10, 20, 20 + inset),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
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
              Text(
                _modo == _ModoAuth.iniciarSesion
                    ? 'Iniciar sesión en CarMain'
                    : 'Crear cuenta CarMain',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                _modo == _ModoAuth.iniciarSesion
                    ? 'Sincroniza tu plan y cupos en el servidor.'
                    : 'Las cuentas nuevas inician en el Plan Gratis (1 vehículo).',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cm.textSecondary,
                ),
              ),
              const SizedBox(height: 16),
              CupertinoSlidingSegmentedControl<_ModoAuth>(
                groupValue: _modo,
                backgroundColor: cm.secondarySurface.withValues(
                  alpha: isDark ? 0.65 : 0.85,
                ),
                thumbColor: cm.card,
                onValueChanged: (v) {
                  if (v == null) return;
                  HapticFeedback.selectionClick();
                  setState(() {
                    _modo = v;
                    _error = null;
                  });
                },
                children: const {
                  _ModoAuth.iniciarSesion: Padding(
                    padding: EdgeInsets.symmetric(vertical: 7),
                    child: Text(
                      'Iniciar sesión',
                      style:
                          TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ),
                  _ModoAuth.crearCuenta: Padding(
                    padding: EdgeInsets.symmetric(vertical: 7),
                    child: Text(
                      'Crear cuenta',
                      style:
                          TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ),
                },
              ),
              const SizedBox(height: 16),
              if (_modo == _ModoAuth.crearCuenta) ...[
                IosGroupedCard(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  child: TextFormField(
                    controller: _nombreCtrl,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      border: InputBorder.none,
                      labelText: 'Nombre (opcional)',
                      hintText: 'Ej. Juan Pérez',
                    ),
                  ),
                ),
                const SizedBox(height: 10),
              ],
              IosGroupedCard(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                child: Column(
                  children: [
                    TextFormField(
                      controller: _emailCtrl,
                      keyboardType: TextInputType.emailAddress,
                      autocorrect: false,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                        border: InputBorder.none,
                        labelText: 'Correo electrónico',
                        hintText: 'usuario@ejemplo.com',
                      ),
                      validator: (v) {
                        final val = (v ?? '').trim();
                        if (val.isEmpty || !val.contains('@') || !val.contains('.')) {
                          return 'Ingresa un correo válido.';
                        }
                        return null;
                      },
                    ),
                    const IosHairlineDivider(),
                    TextFormField(
                      controller: _passwordCtrl,
                      obscureText: _ocultarPassword,
                      textInputAction: TextInputAction.done,
                      onFieldSubmitted: (_) => _cargando ? null : _enviar(),
                      decoration: InputDecoration(
                        border: InputBorder.none,
                        labelText: 'Contraseña',
                        suffixIcon: IconButton(
                          icon: Icon(
                            _ocultarPassword
                                ? CupertinoIcons.eye
                                : CupertinoIcons.eye_slash,
                            size: 19,
                            color: cm.textSecondary,
                          ),
                          onPressed: () => setState(
                              () => _ocultarPassword = !_ocultarPassword),
                        ),
                      ),
                      validator: (v) {
                        if ((v ?? '').length < 6) {
                          return 'Mínimo 6 caracteres.';
                        }
                        return null;
                      },
                    ),
                  ],
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: cm.statusVencido.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    _error!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cm.statusVencido,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 18),
              FilledButton(
                onPressed: _cargando ? null : _enviar,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: _cargando
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Text(
                        _modo == _ModoAuth.iniciarSesion
                            ? 'Iniciar sesión'
                            : 'Crear cuenta gratis',
                        style: const TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
