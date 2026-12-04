import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:image_picker/image_picker.dart';

import 'media_storage_stub.dart'
    if (dart.library.io) 'media_storage_native.dart'
    if (dart.library.js_interop) 'media_storage_web.dart' as impl;

final Map<String, Uint8List> _cacheDataUri = {};

/// Guarda una foto tomada/elegida por el usuario y devuelve la referencia
/// persistible en DB (ruta en disco en móvil, Data URI en Web).
Future<String> guardarFotoLocal(
  XFile picked, {
  required String subcarpeta,
  required String prefijoNombre,
}) =>
    impl.guardarFotoPlataforma(
      picked,
      subcarpeta: subcarpeta,
      prefijoNombre: prefijoNombre,
    );

/// Elimina una foto local si corresponde a un archivo en disco.
Future<void> eliminarFotoLocal(String? ruta) =>
    impl.eliminarFotoPlataforma(ruta);

/// Renderiza una foto local desde ruta en disco o Data URI (`data:image/...`).
Widget construirImagenLocal(
  String ruta, {
  double? width,
  double? height,
  int? cacheWidth,
  BoxFit fit = BoxFit.cover,
  FilterQuality filterQuality = FilterQuality.medium,
  ImageErrorWidgetBuilder? errorBuilder,
}) {
  if (ruta.startsWith('data:')) {
    try {
      var bytes = _cacheDataUri[ruta];
      if (bytes == null) {
        bytes = UriData.parse(ruta).contentAsBytes();
        if (_cacheDataUri.length >= 64) {
          _cacheDataUri.remove(_cacheDataUri.keys.first);
        }
        _cacheDataUri[ruta] = bytes;
      }
      return Image.memory(
        bytes,
        width: width,
        height: height,
        cacheWidth: cacheWidth,
        fit: fit,
        filterQuality: filterQuality,
        errorBuilder: errorBuilder,
      );
    } catch (e, st) {
      if (errorBuilder != null) {
        return Builder(builder: (context) => errorBuilder(context, e, st));
      }
      return const SizedBox.shrink();
    }
  }
  return impl.construirImagenArchivo(
    ruta,
    width: width,
    height: height,
    cacheWidth: cacheWidth,
    fit: fit,
    filterQuality: filterQuality,
    errorBuilder: errorBuilder,
  );
}
