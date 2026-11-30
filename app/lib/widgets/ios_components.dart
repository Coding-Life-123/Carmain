import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/ios_theme.dart';

/// Contenedor agrupado estilo Ajustes / Salud de iOS: fondo neutro elevado,
/// radio generoso y borde hairline sutil sin sombras pesadas ni exceso de color.
class IosGroupedCard extends StatelessWidget {
  const IosGroupedCard({
    super.key,
    required this.child,
    this.padding,
    this.margin,
    this.borderRadius = 18,
    this.color,
    this.borderColor,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double borderRadius;
  final Color? color;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    final content = padding != null
        ? Padding(padding: padding!, child: child)
        : child;
    final card = Material(
      color: color ?? cm.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(borderRadius),
        side: BorderSide(
          color: borderColor ?? cm.hairline,
          width: 0.6,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: content,
    );
    if (margin != null) {
      return Padding(padding: margin!, child: card);
    }
    return card;
  }
}

/// Encabezado discreto de sección estilo Apple Grouped Table (texto secundario
/// en minúsculas/título limpio con buen aire superior).
class IosSectionHeader extends StatelessWidget {
  const IosSectionHeader({
    super.key,
    required this.title,
    this.trailing,
    this.padding = const EdgeInsets.fromLTRB(4, 0, 4, 8),
  });

  final String title;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    return Padding(
      padding: padding,
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: cm.textSecondary,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                    letterSpacing: -0.1,
                  ),
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// Divisor hairline ultrafino estilo iOS con sangría opcional.
class IosHairlineDivider extends StatelessWidget {
  const IosHairlineDivider({
    super.key,
    this.indent = 0,
    this.endIndent = 0,
  });

  final double indent;
  final double endIndent;

  @override
  Widget build(BuildContext context) {
    return Divider(
      height: 0.6,
      thickness: 0.6,
      indent: indent,
      endIndent: endIndent,
      color: context.cmColors.hairline,
    );
  }
}

/// Barra translúcida estática con efecto vidrio esmerilado de iOS.
/// Solo debe usarse en headers/footers fijos (no animada frame a frame).
class IosFrostedSurface extends StatelessWidget {
  const IosFrostedSurface({
    super.key,
    required this.child,
    this.showBottomBorder = true,
    this.showTopBorder = false,
  });

  final Widget child;
  final bool showBottomBorder;
  final bool showTopBorder;

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          decoration: BoxDecoration(
            color: (isDark ? const Color(0xFF0A0A0C) : cm.background)
                .withValues(alpha: 0.82),
            border: Border(
              bottom: showBottomBorder
                  ? BorderSide(color: cm.hairline, width: 0.6)
                  : BorderSide.none,
              top: showTopBorder
                  ? BorderSide(color: cm.hairline, width: 0.6)
                  : BorderSide.none,
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Envoltorio táctil con micro-escala suave (0.98x) y respuesta háptica ligera,
/// replicando el tacto fluido de las apps nativas de iPhone.
class IosTactileTap extends StatefulWidget {
  const IosTactileTap({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.haptic = true,
    this.borderRadius,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool haptic;
  final BorderRadius? borderRadius;

  @override
  State<IosTactileTap> createState() => _IosTactileTapState();
}

class _IosTactileTapState extends State<IosTactileTap> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.onTap == null && widget.onLongPress == null) {
      return widget.child;
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _setPressed(true),
      onTapUp: (_) => _setPressed(false),
      onTapCancel: () => _setPressed(false),
      onTap: widget.onTap == null
          ? null
          : () {
              if (widget.haptic) HapticFeedback.selectionClick();
              widget.onTap!();
            },
      onLongPress: widget.onLongPress == null
          ? null
          : () {
              _setPressed(false);
              if (widget.haptic) HapticFeedback.mediumImpact();
              widget.onLongPress!();
            },
      child: AnimatedScale(
        scale: _pressed ? 0.975 : 1.0,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}

/// Control segmentado tipo píldora adaptable a Android y iOS sin forzar la
/// sombra/caja rígida nativa de Cupertino.
class CarMainSegmentedControl<T> extends StatelessWidget {
  const CarMainSegmentedControl({
    super.key,
    required this.groupValue,
    required this.children,
    required this.onValueChanged,
    this.padding = const EdgeInsets.all(3),
  });

  final T groupValue;
  final Map<T, Widget> children;
  final ValueChanged<T> onValueChanged;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final cm = context.cmColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: cm.secondarySurface.withValues(alpha: isDark ? 0.72 : 0.92),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          for (final entry in children.entries)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  if (entry.key == groupValue) return;
                  HapticFeedback.selectionClick();
                  onValueChanged(entry.key);
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  decoration: BoxDecoration(
                    color: entry.key == groupValue ? cm.card : Colors.transparent,
                    borderRadius: BorderRadius.circular(9.5),
                    border: entry.key == groupValue
                        ? Border.all(color: cm.hairline, width: 0.6)
                        : null,
                  ),
                  child: DefaultTextStyle.merge(
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: entry.key == groupValue
                          ? cm.textPrimary
                          : cm.textSecondary,
                      fontWeight: entry.key == groupValue
                          ? FontWeight.w600
                          : FontWeight.w500,
                    ),
                    child: Center(child: entry.value),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Diálogo de confirmación adaptable: usa estilo Material limpio en Android y
/// Cupertino en iOS, evitando botones apilados tipo iPhone fuera de lugar.
Future<bool> mostrarConfirmacionAdaptativa({
  required BuildContext context,
  required String titulo,
  required String mensaje,
  String textoCancelar = 'Cancelar',
  String textoConfirmar = 'Confirmar',
  bool esDestructivo = false,
}) async {
  final cm = context.cmColors;
  final platform = Theme.of(context).platform;
  final esApple =
      platform == TargetPlatform.iOS || platform == TargetPlatform.macOS;

  final confirmado = await showAdaptiveDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog.adaptive(
      title: Text(titulo),
      content: Text(mensaje),
      actions: esApple
          ? [
              CupertinoDialogAction(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text(textoCancelar),
              ),
              CupertinoDialogAction(
                isDestructiveAction: esDestructivo,
                isDefaultAction: !esDestructivo,
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text(textoConfirmar),
              ),
            ]
          : [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text(textoCancelar),
              ),
              FilledButton(
                style: esDestructivo
                    ? FilledButton.styleFrom(
                        backgroundColor: cm.statusVencido,
                        foregroundColor: Colors.white,
                      )
                    : null,
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text(textoConfirmar),
              ),
            ],
    ),
  );
  return confirmado == true;
}

/// Elemento de menú para [mostrarMenuAccionesAdaptativo].
class AccionMenuAdaptativa {
  const AccionMenuAdaptativa({
    required this.titulo,
    required this.onTap,
    this.icono,
    this.esDestructiva = false,
  });

  final String titulo;
  final VoidCallback onTap;
  final IconData? icono;
  final bool esDestructiva;
}

/// Hoja de acciones adaptativa: modal bottom sheet limpio en Android y
/// CupertinoActionSheet nativo en iOS/macOS.
Future<void> mostrarMenuAccionesAdaptativo({
  required BuildContext context,
  required String titulo,
  String? subtitulo,
  required List<AccionMenuAdaptativa> acciones,
}) async {
  final cm = context.cmColors;
  final platform = Theme.of(context).platform;
  final esApple =
      platform == TargetPlatform.iOS || platform == TargetPlatform.macOS;

  if (esApple) {
    await showCupertinoModalPopup<void>(
      context: context,
      builder: (sheetCtx) => CupertinoActionSheet(
        title: Text(titulo),
        message: subtitulo != null ? Text(subtitulo) : null,
        actions: [
          for (final a in acciones)
            CupertinoActionSheetAction(
              isDestructiveAction: a.esDestructiva,
              onPressed: () {
                Navigator.pop(sheetCtx);
                a.onTap();
              },
              child: Text(
                a.titulo,
                style: a.esDestructiva ? null : TextStyle(color: cm.accent),
              ),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(sheetCtx),
          child: const Text('Cancelar'),
        ),
      ),
    );
    return;
  }

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: cm.card,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (sheetCtx) {
      final theme = Theme.of(sheetCtx);
      final maxAltura = MediaQuery.sizeOf(sheetCtx).height * 0.85;
      return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxAltura),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 2, 8, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      titulo,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (subtitulo != null && subtitulo.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitulo,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: cm.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const IosHairlineDivider(),
              const SizedBox(height: 4),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final a in acciones)
                        ListTile(
                          dense: true,
                          visualDensity: const VisualDensity(vertical: -1),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 2,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          leading: a.icono != null
                              ? Icon(
                                  a.icono,
                                  size: 20,
                                  color: a.esDestructiva
                                      ? cm.statusVencido
                                      : cm.accent,
                                )
                              : null,
                          title: Text(
                            a.titulo,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: a.esDestructiva
                                  ? cm.statusVencido
                                  : cm.textPrimary,
                            ),
                          ),
                          onTap: () {
                            Navigator.pop(sheetCtx);
                            a.onTap();
                          },
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
