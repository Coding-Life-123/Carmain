import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Escribe [bytes] en el directorio temporal del dispositivo y abre el share sheet.
Future<String?> exportarYCompartirBytes({
  required Uint8List bytes,
  required String nombreArchivo,
  required String mimeType,
  required String asunto,
}) async {
  final tempDir = await getTemporaryDirectory();
  final ruta = p.join(tempDir.path, nombreArchivo);
  await File(ruta).writeAsBytes(bytes, flush: true);

  await Share.shareXFiles(
    [XFile(ruta, mimeType: mimeType)],
    subject: asunto,
  );
  return ruta;
}

/// Lee el contenido de texto de un archivo local.
Future<String> leerArchivoTexto(String ruta) => File(ruta).readAsString();
