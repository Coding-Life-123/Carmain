import 'package:flutter/widgets.dart';
import 'package:image_picker/image_picker.dart';

Future<String> guardarFotoPlataforma(
  XFile picked, {
  required String subcarpeta,
  required String prefijoNombre,
}) {
  throw UnsupportedError('guardarFotoPlataforma no soportado');
}

Future<void> eliminarFotoPlataforma(String? ruta) async {}

Widget construirImagenArchivo(
  String ruta, {
  double? width,
  double? height,
  int? cacheWidth,
  BoxFit fit = BoxFit.cover,
  FilterQuality filterQuality = FilterQuality.medium,
  ImageErrorWidgetBuilder? errorBuilder,
}) {
  return errorBuilder != null
      ? Builder(
          builder: (context) => errorBuilder(
            context,
            UnsupportedError('Imagen de archivo no disponible'),
            null,
          ),
        )
      : const SizedBox.shrink();
}
