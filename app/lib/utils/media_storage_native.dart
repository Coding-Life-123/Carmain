import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Guarda la imagen seleccionada en `<Documents>/<subcarpeta>/` y devuelve la ruta.
Future<String> guardarFotoPlataforma(
  XFile picked, {
  required String subcarpeta,
  required String prefijoNombre,
}) async {
  final appDir = await getApplicationDocumentsDirectory();
  final dir = Directory(p.join(appDir.path, subcarpeta));
  if (!await dir.exists()) {
    await dir.create(recursive: true);
  }
  final ext = p.extension(picked.path).isEmpty ? '.jpg' : p.extension(picked.path);
  final fileName = '${prefijoNombre}_${DateTime.now().millisecondsSinceEpoch}$ext';
  final targetPath = p.join(dir.path, fileName);
  final saved = await File(picked.path).copy(targetPath);
  return saved.path;
}

/// Elimina un archivo local de imagen si existe en disco.
Future<void> eliminarFotoPlataforma(String? ruta) async {
  if (ruta == null || ruta.isEmpty || ruta.startsWith('data:')) return;
  try {
    final f = File(ruta);
    if (await f.exists()) await f.delete();
  } catch (_) {}
}

/// Renderiza una imagen almacenada en el sistema de archivos local.
Widget construirImagenArchivo(
  String ruta, {
  double? width,
  double? height,
  int? cacheWidth,
  BoxFit fit = BoxFit.cover,
  FilterQuality filterQuality = FilterQuality.medium,
  ImageErrorWidgetBuilder? errorBuilder,
}) {
  return Image.file(
    File(ruta),
    width: width,
    height: height,
    cacheWidth: cacheWidth,
    fit: fit,
    filterQuality: filterQuality,
    errorBuilder: errorBuilder,
  );
}
