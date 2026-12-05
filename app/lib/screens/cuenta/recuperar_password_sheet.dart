import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/providers.dart';
import '../../theme/ios_theme.dart';
import '../../widgets/ios_components.dart';

/// Hoja modal en 2 pasos para recuperar la contraseña mediante código OTP de 6 dígitos.
class RecuperarPasswordSheet extends ConsumerStatefulWidget {
  const RecuperarPasswordSheet({super.key, this.emailInicial = ''});

  final String emailInicial;

  /// Abre la hoja y retorna el correo cuya contraseña fue restablecida (o `null`).
  static Future<String?> mostrar(
    BuildContext context, {
    String emailInicial = '',
  }) {
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => RecuperarPasswordSheet(emailInicial: emailInicial),
    );
  }

  @override
  ConsumerState<RecuperarPasswordSheet> createState() =>
      _RecuperarPasswordSheetState();
}

class _RecuperarPasswordSheetState
    extends ConsumerState<RecuperarPasswordSheet> {
  final _formEmailKey = GlobalKey<FormState>();
  final _formConfirmKey = GlobalKey<FormState>();

  late final TextEditingController _emailCtrl =
      TextEditingController(text: widget.emailInicial);
  final _codigoCtrl = TextEditingController();
  final _nuevaPassCtrl = TextEditingController();
  final _confirmPassCtrl = TextEditingController();

  bool _pasoCodigo = false;
  bool _cargando = false;
  bool _ocultarPass = true;
  String? _error;
  int _segundosReenvio = 0;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    _emailCtrl.dispose();
    _codigoCtrl.dispose();
    _nuevaPassCtrl.dispose();
    _confirmPassCtrl.dispose();
    super.dispose();
  }

  void _iniciarCooldown() {
    _timer?.cancel();
    setState(() => _segundosReenvio = 60);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_segundosReenvio <= 1) {
        t.cancel();
        setState(() => _segundosReenvio = 0);
      } else {
        setState(() => _segundosReenvio--);
      }
    });
  }

  Future<void> _solicitarCodigo() async {
    if (!_formEmailKey.currentState!.validate()) return;
    HapticFeedback.lightImpact();
    setState(() {
      _cargando = true;
      _error = null;
    });

    try {
      await ref
          .read(apiClientProvider)
          .solicitarRecuperacionPassword(_emailCtrl.text.trim());
      if (!mounted) return;
      _iniciarCooldown();
      setState(() {
        _pasoCodigo = true;
        _cargando = false;
      });
    } on DioException catch (e) {
      final data = e.response?.data;
      final msg = (data is Map && data['error'] is String)
          ? data['error'] as String
          : 'No pudimos conectar con el servidor.';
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

  Future<void> _confirmarCambio() async {
    if (!_formConfirmKey.currentState!.validate()) return;
    HapticFeedback.lightImpact();
    setState(() {
      _cargando = true;
      _error = null;
    });

    try {
      final email = _emailCtrl.text.trim();
      await ref.read(apiClientProvider).confirmarRecuperacionPassword(
            email: email,
            codigo: _codigoCtrl.text.trim(),
            nuevaPassword: _nuevaPassCtrl.text,
          );
      if (!mounted) return;
      Navigator.of(context).pop(email);
    } on DioException catch (e) {
      final data = e.response?.data;
      final msg = (data is Map && data['error'] is String)
          ? data['error'] as String
          : 'No pudimos validar el código en el servidor.';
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
    final inset = MediaQuery.of(context).viewInsets.bottom;

    return Container(
      decoration: BoxDecoration(
        color: cm.background,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
      ),
      padding: EdgeInsets.fromLTRB(20, 10, 20, 22 + inset),
      child: SingleChildScrollView(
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
              _pasoCodigo ? 'Ingresa tu código' : 'Recuperar contraseña',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              _pasoCodigo
                  ? 'Si ${_emailCtrl.text.trim()} está registrado, enviamos un código de 6 dígitos (revisa también Spam).'
                  : 'Te enviaremos un código temporal de 6 dígitos por correo para definir una nueva contraseña.',
              style: theme.textTheme.bodySmall?.copyWith(color: cm.textSecondary),
            ),
            const SizedBox(height: 16),
            if (!_pasoCodigo)
              Form(
                key: _formEmailKey,
                child: IosGroupedCard(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  child: TextFormField(
                    controller: _emailCtrl,
                    keyboardType: TextInputType.emailAddress,
                    autocorrect: false,
                    textInputAction: TextInputAction.done,
                    onFieldSubmitted: (_) =>
                        _cargando ? null : _solicitarCodigo(),
                    decoration: const InputDecoration(
                      border: InputBorder.none,
                      labelText: 'Correo electrónico',
                      hintText: 'usuario@ejemplo.com',
                    ),
                    validator: (v) {
                      final val = (v ?? '').trim();
                      if (val.isEmpty ||
                          !val.contains('@') ||
                          !val.contains('.')) {
                        return 'Ingresa un correo válido.';
                      }
                      return null;
                    },
                  ),
                ),
              )
            else
              Form(
                key: _formConfirmKey,
                child: Column(
                  children: [
                    IosGroupedCard(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 4),
                      child: Column(
                        children: [
                          TextFormField(
                            controller: _codigoCtrl,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                              LengthLimitingTextInputFormatter(6),
                            ],
                            textInputAction: TextInputAction.next,
                            decoration: const InputDecoration(
                              border: InputBorder.none,
                              labelText: 'Código de 6 dígitos',
                              hintText: '123456',
                            ),
                            validator: (v) {
                              if ((v ?? '').trim().length != 6) {
                                return 'Ingresa el código de 6 dígitos.';
                              }
                              return null;
                            },
                          ),
                          const IosHairlineDivider(),
                          TextFormField(
                            controller: _nuevaPassCtrl,
                            obscureText: _ocultarPass,
                            textInputAction: TextInputAction.next,
                            decoration: InputDecoration(
                              border: InputBorder.none,
                              labelText: 'Nueva contraseña',
                              suffixIcon: IconButton(
                                icon: Icon(
                                  _ocultarPass
                                      ? CupertinoIcons.eye
                                      : CupertinoIcons.eye_slash,
                                  size: 19,
                                  color: cm.textSecondary,
                                ),
                                onPressed: () => setState(
                                    () => _ocultarPass = !_ocultarPass),
                              ),
                            ),
                            validator: (v) {
                              if ((v ?? '').length < 8) {
                                return 'Mínimo 8 caracteres.';
                              }
                              return null;
                            },
                          ),
                          const IosHairlineDivider(),
                          TextFormField(
                            controller: _confirmPassCtrl,
                            obscureText: _ocultarPass,
                            textInputAction: TextInputAction.done,
                            onFieldSubmitted: (_) =>
                                _cargando ? null : _confirmarCambio(),
                            decoration: const InputDecoration(
                              border: InputBorder.none,
                              labelText: 'Confirmar contraseña',
                            ),
                            validator: (v) {
                              if (v != _nuevaPassCtrl.text) {
                                return 'Las contraseñas no coinciden.';
                              }
                              return null;
                            },
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        TextButton(
                          onPressed: _cargando
                              ? null
                              : () => setState(() {
                                    _pasoCodigo = false;
                                    _error = null;
                                  }),
                          child: const Text('Cambiar correo'),
                        ),
                        TextButton(
                          onPressed: (_cargando || _segundosReenvio > 0)
                              ? null
                              : _solicitarCodigo,
                          child: Text(
                            _segundosReenvio > 0
                                ? 'Reenviar en ${_segundosReenvio}s'
                                : 'Reenviar código',
                          ),
                        ),
                      ],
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
              onPressed: _cargando
                  ? null
                  : (_pasoCodigo ? _confirmarCambio : _solicitarCodigo),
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
                      _pasoCodigo
                          ? 'Guardar nueva contraseña'
                          : 'Enviar código de recuperación',
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
