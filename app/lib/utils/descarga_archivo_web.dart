import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Descarga [bytes] directamente en el navegador mediante un Blob URL.
Future<String?> exportarYCompartirBytes({
  required Uint8List bytes,
  required String nombreArchivo,
  required String mimeType,
  required String asunto,
}) async {
  final blob = web.Blob(
    [bytes.toJS].toJS,
    web.BlobPropertyBag(type: mimeType),
  );
  final url = web.URL.createObjectURL(blob);
  final anchor = web.document.createElement('a') as web.HTMLAnchorElement
    ..href = url
    ..download = nombreArchivo
    ..style.display = 'none';
  web.document.body?.appendChild(anchor);
  anchor.click();
  anchor.remove();
  Future<void>.delayed(const Duration(seconds: 10), () {
    web.URL.revokeObjectURL(url);
  });
  return nombreArchivo;
}

Future<String> leerArchivoTexto(String ruta) {
  throw UnsupportedError('Usa importarBytes() para archivos en Web');
}
