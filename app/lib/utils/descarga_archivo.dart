export 'descarga_archivo_stub.dart'
    if (dart.library.io) 'descarga_archivo_native.dart'
    if (dart.library.js_interop) 'descarga_archivo_web.dart';
