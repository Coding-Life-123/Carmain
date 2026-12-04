import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:image_picker/image_picker.dart';

/// En Web no hay sistema de archivos persistente tradicional: almacena la foto
/// compactada como Data URI para persistirla en Drift/IndexedDB.
Future<String> guardarFotoPlataforma(
  XFile picked, {
  required String subcarpeta,
  required String prefijoNombre,
}) async {
  final bytes = await picked.readAsBytes();
  final nombreLower = picked.name.toLowerCase();
  final mime = nombreLower.endsWith('.png')
      ? 'image/png'
      : nombreLower.endsWith('.webp')
          ? 'image/webp'
          : 'image/jpeg';
  return 'data:$mime;base64,${base64Encode(bytes)}';
}

Future<void> eliminarFotoPlataforma(String? ruta) async {}

/// En Web una ruta de archivo nativo (p. ej. backup importado desde Android)
/// no existe localmente: invoca [errorBuilder] para mostrar el fallback de marca.
Widget construirImagenArchivo(
  String ruta, {
  double? width,
  double? height,
  int? cacheWidth,
  BoxFit fit = BoxFit.cover,
  FilterQuality filterQuality = FilterQuality.medium,
  ImageErrorWidgetBuilder? errorBuilder,
}) {
  if (errorBuilder != null) {
    return Builder(
      builder: (context) => errorBuilder(
        context,
        StateError('Ruta local no disponible en Web: $ruta'),
        null,
      ),
    );
  }
  return const SizedBox.shrink();
}
