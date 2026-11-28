import 'dart:ui';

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
