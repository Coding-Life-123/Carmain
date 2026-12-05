import 'package:dio/dio.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/providers.dart';
import '../../providers/suscripcion_providers.dart';
import '../../theme/ios_theme.dart';
import '../../widgets/ios_components.dart';
import '../planes/planes_screen.dart';

/// Pantalla "Mi Cuenta": perfil, verificación de correo, seguridad, sesiones y baja.
class CuentaScreen extends ConsumerStatefulWidget {
  const CuentaScreen({super.key});

  @override
  ConsumerState<CuentaScreen> createState() => _CuentaScreenState();
}

class _CuentaScreenState extends ConsumerState<CuentaScreen> {
  bool _ocupado = false;

  Future<void> _editarNombre(String nombreActual) async {
    final ctrl = TextEditingController(text: nombreActual);
    final formKey = GlobalKey<FormState>();
    final nuevo = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Editar nombre'),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: ctrl,
            autofocus: true,
            maxLength: 80,
            decoration: const InputDecoration(
              labelText: 'Nombre visible',
              hintText: 'Ej. Juan Pérez',
            ),
            validator: (v) {
              if ((v ?? '').trim().isEmpty) return 'Ingresa un nombre válido.';
              return null;
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.pop(ctx, ctrl.text.trim());
              }
            },
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (nuevo == null || !mounted) return;

    setState(() => _ocupado = true);
    try {
      await ref.read(cuentaActualProvider.notifier).actualizarNombre(nuevo);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Nombre actualizado')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_mensajeError(e, 'No se pudo actualizar'))),
      );
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  Future<void> _verificarCorreo() async {
    setState(() => _ocupado = true);
    try {
      final yaVerificado =
          await ref.read(apiClientProvider).enviarVerificacionEmail();
      if (!mounted) return;
      if (yaVerificado) {
        await ref.read(cuentaActualProvider.notifier).refrescar();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Tu correo ya está verificado.')),
        );
        return;
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(_mensajeError(e, 'No se pudo enviar el código'))),
      );
      setState(() => _ocupado = false);
      return;
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }

    final codeCtrl = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final codigo = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Verificar correo'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Enviamos un código de 6 dígitos a tu correo para confirmar que puedes recibir mensajes de recuperación.',
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: codeCtrl,
                autofocus: true,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(6),
                ],
                decoration: const InputDecoration(
                  labelText: 'Código de 6 dígitos',
                  hintText: '123456',
                ),
                validator: (v) {
                  if ((v ?? '').trim().length != 6) {
                    return 'Ingresa los 6 dígitos.';
                  }
                  return null;
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.pop(ctx, codeCtrl.text.trim());
              }
            },
            child: const Text('Confirmar'),
          ),
        ],
      ),
    );
    codeCtrl.dispose();
    if (codigo == null || !mounted) return;

    setState(() => _ocupado = true);
    try {
      await ref
          .read(cuentaActualProvider.notifier)
          .confirmarVerificacionEmail(codigo);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Correo verificado correctamente')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_mensajeError(e, 'Código inválido o expirado'))),
      );
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  Future<void> _cambiarPassword() async {
    final actualCtrl = TextEditingController();
    final nuevaCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    final formKey = GlobalKey<FormState>();

    final resultado = await showDialog<({String actual, String nueva})>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cambiar contraseña'),
        content: Form(
          key: formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: actualCtrl,
                  obscureText: true,
                  decoration:
                      const InputDecoration(labelText: 'Contraseña actual'),
                  validator: (v) =>
                      (v ?? '').isEmpty ? 'Ingresa tu contraseña actual.' : null,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: nuevaCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Nueva contraseña (mín. 8 caracteres)',
                  ),
                  validator: (v) =>
                      (v ?? '').length < 8 ? 'Mínimo 8 caracteres.' : null,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: confirmCtrl,
                  obscureText: true,
                  decoration:
                      const InputDecoration(labelText: 'Confirmar nueva'),
                  validator: (v) =>
                      v != nuevaCtrl.text ? 'No coincide la contraseña.' : null,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.pop(
                  ctx,
                  (actual: actualCtrl.text, nueva: nuevaCtrl.text),
                );
              }
            },
            child: const Text('Actualizar'),
          ),
        ],
      ),
    );
    actualCtrl.dispose();
    nuevaCtrl.dispose();
    confirmCtrl.dispose();
    if (resultado == null || !mounted) return;

    setState(() => _ocupado = true);
    try {
      final revocadas = await ref.read(apiClientProvider).cambiarPassword(
            passwordActual: resultado.actual,
            nuevaPassword: resultado.nueva,
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            revocadas > 0
                ? 'Contraseña actualizada. Se cerraron $revocadas sesión(es) en otros dispositivos.'
                : 'Contraseña actualizada correctamente.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content:
                Text(_mensajeError(e, 'No se pudo cambiar la contraseña'))),
      );
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  Future<void> _cerrarTodasSesiones() async {
    final confirmo = await mostrarConfirmacionAdaptativa(
      context: context,
      titulo: 'Cerrar todas las sesiones',
      mensaje:
          'Se cerrará tu sesión en este y en todos los demás dispositivos, además de enlaces compartidos con talleres.',
      textoConfirmar: 'Cerrar todas',
      esDestructivo: true,
    );
    if (!confirmo || !mounted) return;

    setState(() => _ocupado = true);
    try {
      await ref.read(cuentaActualProvider.notifier).cerrarTodasSesiones();
      if (!mounted) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
    } catch (e) {
      if (!mounted) return;
      setState(() => _ocupado = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(_mensajeError(e, 'No se pudieron cerrar sesiones'))),
      );
    }
  }

  Future<void> _cerrarSesion() async {
    final cuenta = ref.read(cuentaActualProvider);
    final vehiculos = ref.read(vehiculosProvider).value ?? const [];

    if (kIsWeb &&
        vehiculos.isNotEmpty &&
        cuenta != null &&
        !cuenta.entitlements.backupNube) {
      final accion = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Cerrar sesión en Web'),
          content: const Text(
            'Al cerrar sesión en el navegador se borrarán los datos locales de este equipo por privacidad. Tu plan actual no usa nube: ¿quieres descargar un respaldo JSON antes de salir?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'cancelar'),
              child: const Text('Cancelar'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'exportar'),
              child: const Text('Exportar y salir'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, 'salir'),
              child: const Text('Salir'),
            ),
          ],
        ),
      );
      if (accion == null || accion == 'cancelar' || !mounted) return;
      if (accion == 'exportar') {
        await ref.read(backupServiceProvider).exportarTodo();
        if (!mounted) return;
      }
    }

    setState(() => _ocupado = true);
    await ref.read(cuentaActualProvider.notifier).cerrarSesion();
    if (!mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  Future<void> _respaldarEnNube() async {
    setState(() => _ocupado = true);
    try {
      final bytes = await ref
          .read(backupServiceProvider)
          .respaldarEnNube(ref.read(apiClientProvider));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              'Backup en la nube guardado (${(bytes / 1024).toStringAsFixed(0)} KB)'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al respaldar: $e')),
      );
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  Future<void> _eliminarCuenta() async {
    final cuenta = ref.read(cuentaActualProvider);
    final avisoTienda = cuenta?.suscripcion?.esDeTienda == true
        ? '\n\nImportante: tienes una suscripción activa en tienda (${cuenta!.suscripcion!.proveedor == 'google_play' ? 'Google Play' : 'App Store'}); cancélala desde los ajustes de tu tienda para evitar futuros cobros.'
        : '';

    final passCtrl = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final password = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminar cuenta definitivamente'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Se eliminará tu cuenta, sesiones activas y respaldo en la nube. Esta acción no se puede deshacer.$avisoTienda',
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: passCtrl,
                obscureText: true,
                decoration:
                    const InputDecoration(labelText: 'Confirma tu contraseña'),
                validator: (v) =>
                    (v ?? '').isEmpty ? 'Ingresa tu contraseña actual.' : null,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.pop(ctx, passCtrl.text);
              }
            },
            child: const Text('Eliminar cuenta'),
          ),
        ],
      ),
    );
    passCtrl.dispose();
    if (password == null || !mounted) return;

    setState(() => _ocupado = true);
    try {
      await ref.read(cuentaActualProvider.notifier).eliminarCuenta(password);
      if (!mounted) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
    } catch (e) {
      if (!mounted) return;
      setState(() => _ocupado = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(_mensajeError(e, 'No se pudo eliminar la cuenta'))),
      );
    }
  }

  String _mensajeError(Object e, String fallback) {
    if (e is DioException) {
      final data = e.response?.data;
      if (data is Map && data['error'] is String) {
        return data['error'] as String;
      }
    }
    return fallback;
  }

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    final theme = Theme.of(context);
    final cuenta = ref.watch(cuentaActualProvider);
    final cupo = ref.watch(cupoVehiculosProvider);

    if (cuenta == null) {
      return Scaffold(
        backgroundColor: cm.background,
        appBar: AppBar(title: const Text('Mi Cuenta')),
        body: const Center(child: Text('Sesión no iniciada')),
      );
    }

    final inicial = (cuenta.nombre.isNotEmpty ? cuenta.nombre : cuenta.email)
        .substring(0, 1)
        .toUpperCase();

    return Scaffold(
      backgroundColor: cm.background,
      appBar: AppBar(title: const Text('Mi Cuenta')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
        children: [
          const IosSectionHeader(title: 'Perfil'),
          IosGroupedCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 24,
                      backgroundColor: cm.accentTint,
                      child: Text(
                        inicial,
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 18,
                          color: cm.accent,
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  cuenta.nombre.isNotEmpty
                                      ? cuenta.nombre
                                      : cuenta.email,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              if (cuenta.esAdmin) ...[
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: cm.accentTint,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    'ADMIN',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                      color: cm.accent,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            cuenta.email,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: cm.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Editar nombre',
                      onPressed:
                          _ocupado ? null : () => _editarNombre(cuenta.nombre),
                      icon: const Icon(CupertinoIcons.pencil, size: 19),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const IosHairlineDivider(),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Icon(
                      cuenta.emailVerificado
                          ? CupertinoIcons.checkmark_seal_fill
                          : CupertinoIcons.exclamationmark_circle,
                      size: 17,
                      color: cuenta.emailVerificado
                          ? cm.statusOk
                          : cm.statusProximo,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        cuenta.emailVerificado
                            ? 'Correo verificado para recuperación'
                            : 'Correo pendiente de verificación',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: cm.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (!cuenta.emailVerificado)
                      TextButton(
                        onPressed: _ocupado ? null : _verificarCorreo,
                        child: const Text('Verificar'),
                      ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 20),
          const IosSectionHeader(title: 'Plan y cupos'),
          IosGroupedCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      cuenta.esAdmin
                          ? 'Administrador · Sin límites'
                          : cupo.plan.label,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      cupo.maximo != null
                          ? '${cupo.usados}/${cupo.maximo} vehículos'
                          : '${cupo.usados} / ∞ vehículos',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cm.textSecondary,
                        fontWeight: FontWeight.w600,
                      ).tabular,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  cuenta.esAdmin
                      ? 'IA, sesiones de taller, backup en nube y reportes PDF sin restricciones.'
                      : (cuenta.entitlements.iaHabilitada
                          ? 'IA habilitada (${cuenta.entitlements.maxConsultasIaMes} consultas/mes) · ${cuenta.entitlements.backupNube ? 'Con backup en nube' : 'Sin backup en nube'}'
                          : 'Plan base sin consultas IA ni backup en nube.'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cm.textSecondary,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) => const PlanesScreen()),
                          );
                        },
                        icon: const Icon(CupertinoIcons.sparkles, size: 16),
                        label: const Text('Ver planes'),
                      ),
                    ),
                    if (cuenta.entitlements.backupNube) ...[
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed: _ocupado ? null : _respaldarEnNube,
                          icon: const Icon(CupertinoIcons.cloud_upload,
                              size: 16),
                          label: const Text('Respaldar'),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 20),
          const IosSectionHeader(title: 'Seguridad'),
          IosGroupedCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                ListTile(
                  leading: Icon(CupertinoIcons.lock_rotation, color: cm.accent),
                  title: const Text('Cambiar contraseña'),
                  subtitle: const Text('Cierra automáticamente otras sesiones'),
                  trailing: const Icon(CupertinoIcons.chevron_right, size: 16),
                  onTap: _ocupado ? null : _cambiarPassword,
                ),
                const IosHairlineDivider(),
                ListTile(
                  leading: Icon(CupertinoIcons.device_phone_portrait,
                      color: cm.statusProximo),
                  title: const Text('Cerrar sesión en todos los dispositivos'),
                  subtitle: const Text('Revoca tokens y sesiones de taller'),
                  trailing: const Icon(CupertinoIcons.chevron_right, size: 16),
                  onTap: _ocupado ? null : _cerrarTodasSesiones,
                ),
                const IosHairlineDivider(),
                ListTile(
                  leading: Icon(CupertinoIcons.square_arrow_right,
                      color: cm.textPrimary),
                  title: const Text('Cerrar sesión'),
                  onTap: _ocupado ? null : _cerrarSesion,
                ),
              ],
            ),
          ),

          const SizedBox(height: 24),
          const IosSectionHeader(title: 'Zona de peligro'),
          IosGroupedCard(
            borderColor: cm.statusVencido.withValues(alpha: 0.35),
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: ListTile(
              leading:
                  Icon(CupertinoIcons.trash_fill, color: cm.statusVencido),
              title: Text(
                'Eliminar mi cuenta',
                style: TextStyle(
                  color: cm.statusVencido,
                  fontWeight: FontWeight.w700,
                ),
              ),
              subtitle: const Text(
                'Borra permanentemente tu cuenta, sesiones y copia en nube',
              ),
              onTap: _ocupado ? null : _eliminarCuenta,
            ),
          ),
        ],
      ),
    );
  }
}
