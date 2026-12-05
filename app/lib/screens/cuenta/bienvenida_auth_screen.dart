import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/suscripcion_providers.dart';
import '../../theme/ios_theme.dart';
import '../../widgets/ios_components.dart';
import '../planes/cuenta_auth_sheet.dart';
import '../planes/planes_screen.dart';

/// Pantalla inicial obligatoria cuando el usuario no tiene sesión activa.
///
/// Impide usar la app en modo anónimo (especialmente riesgoso en Web por
/// purgas de IndexedDB y falta de identidad para cupos, respaldos y pagos).
class BienvenidaAuthScreen extends ConsumerStatefulWidget {
  const BienvenidaAuthScreen({super.key});

  @override
  ConsumerState<BienvenidaAuthScreen> createState() =>
      _BienvenidaAuthScreenState();
}

class _BienvenidaAuthScreenState extends ConsumerState<BienvenidaAuthScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(catalogoPlanesProvider.notifier).refrescar();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    final theme = Theme.of(context);
    final aviso = ref.watch(avisoSesionExpiradaProvider);

    return Scaffold(
      backgroundColor: cm.background,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(20),
                      child: Image.asset(
                        'assets/images/logo_square.png',
                        width: 72,
                        height: 72,
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'CarMain',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.6,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Inicia sesión o crea tu cuenta gratis para proteger tu historial vehicular entre móvil y navegador.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: cm.textSecondary,
                      height: 1.35,
                    ),
                  ),
                  if (aviso != null && aviso.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    IosGroupedCard(
                      borderColor: cm.statusProximo.withValues(alpha: 0.45),
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        children: [
                          Icon(
                            CupertinoIcons.info_circle_fill,
                            color: cm.statusProximo,
                            size: 20,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              aviso,
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            icon: Icon(
                              CupertinoIcons.xmark,
                              size: 16,
                              color: cm.textTertiary,
                            ),
                            onPressed: () => ref
                                .read(avisoSesionExpiradaProvider.notifier)
                                .limpiar(),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 22),
                  const CuentaAuthFormulario(mostrarEncabezado: false),
                  const SizedBox(height: 14),
                  Center(
                    child: TextButton.icon(
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const PlanesScreen(),
                          ),
                        );
                      },
                      icon: const Icon(CupertinoIcons.sparkles, size: 17),
                      label: const Text('Ver planes y precios vigentes'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
