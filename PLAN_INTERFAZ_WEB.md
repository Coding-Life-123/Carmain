# Plan: Interfaz Web (PWA) de CarMain para soporte temporal en iOS

> **Fecha:** 4 de diciembre de 2026 · **Estado:** ✅ IMPLEMENTADO (lista para probar en navegador / iPhone Safari)
> **Contexto:** Publicar la app nativa en iOS App Store requiere macOS/Xcode, cuenta Apple Developer y revisión de tienda. Mientras tanto, la app Flutter actual ([app/](app/)) puede adaptarse para compilar a **Flutter Web (PWA)** y servirse desde [servidor-go/](servidor-go/) bajo el mismo origen HTTPS, permitiendo que usuarios de iPhone la usen en Safari (y la instalen en la pantalla de inicio) reutilizando prácticamente toda la UI y lógica de negocio existente.

---

## 1. Diagnóstico actual (por qué hoy no compila a Web)

Tras auditar `app/lib/` y `servidor-go/`, los bloqueadores concretos son:

1. **Sin carpeta `app/web/` ni guardas `kIsWeb`**: no existe soporte web inicializado ni ramas condicionales por plataforma.
2. **7 archivos importan `dart:io` directamente** (fallan al compilar a JS/Wasm):
   - [database.dart](app/lib/database/database.dart): `NativeDatabase.createInBackground` + `getApplicationDocumentsDirectory()` + `File`.
   - [vehiculo_avatar.dart](app/lib/widgets/vehiculo_avatar.dart): `Image.file(File(rutaEfectiva))` para la foto personalizada.
   - [detalle_vehiculo_screen.dart](app/lib/screens/detalle_vehiculo/detalle_vehiculo_screen.dart): `_cambiarFoto` y `_eliminarFoto` leen/copian/borran en `Directory`/`File`.
   - [registrar_mantenimiento_screen.dart](app/lib/screens/registrar_mantenimiento/registrar_mantenimiento_screen.dart): `_agregarEvidencia`, `_quitarEvidencia` e `Image.file` para fotos de factura/evidencia.
   - [backup_service.dart](app/lib/services/backup_service.dart): `exportarVehiculo`, `exportarTodo` e `importarArchivo` usan `getTemporaryDirectory()` y `File`.
   - [pasaporte_pdf_service.dart](app/lib/services/pasaporte_pdf_service.dart): `exportarPdf` escribe en `File` temporal antes de llamar `Share.shareXFiles`.
   - [relay_client.dart](app/lib/services/relay_client.dart): usa `WebSocket.connect` de `dart:io` (actualmente **no se importa** en ningún otro archivo porque el relay WS está desactivado por defecto en [router.go](servidor-go/router.go#L221-L225)).
3. **Detección errónea de tienda en iOS Web**: en [planes_screen.dart](app/lib/screens/planes/planes_screen.dart#L163-L165), `_esBuildDeTienda` evalúa `defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS`. En Safari sobre iPhone, `defaultTargetPlatform` también devuelve `TargetPlatform.iOS`, por lo que intentaría usar Apple IAP (`in_app_purchase`) en lugar de Mercado Pago si no se añade `!kIsWeb`.
4. **Plugins sin soporte Web**: `flutter_local_notifications` y `flutter_timezone` en [notificaciones_service.dart](app/lib/services/notificaciones_service.dart) y [main.dart](app/lib/main.dart).

---

## 2. Arquitectura objetivo

```
  iPhone (Safari / PWA) ──┐
                          ├──► https://<servidor-go>
  Android (APK nativa)  ──┘       ├── /app/*  → Flutter Web (PWA estática + CSP)
                                  ├── /m/*    → Web del Mecánico (ya existente)
                                  ├── /api/*  → REST + Backup + Mercado Pago
                                  └── /pagos/resultado
```

- **Mismo origen (`Uri.base.origin`)**: servir Flutter Web desde `servidor-go` (p. ej. bajo `/app/` o `/`) evita configurar CORS, hereda el certificado HTTPS del Funnel/proxy y permite usar `WebCrypto` (`flutter_secure_storage` en Web) y Web Workers de Drift.
- **Persistencia local en el navegador**: Drift sobre `WasmDatabase` (IndexedDB/OPFS) conserva el modelo *local-first* sin reescribir repositorios ni providers.
- **Continuidad en iOS**: como Safari puede purgar IndexedDB tras ~7 días sin abrir una web (salvo instalada como PWA), y al migrar luego a iOS nativo el usuario cambiará de almacenamiento, se integra respaldo en la nube y/o flujo guiado de backup.

---

## 3. Cambios en Flutter (`app/`)

### 3.1. Base de datos multiplataforma (`lib/database/`)
Extraer `_openConnection()` de [database.dart](app/lib/database/database.dart) a un selector con *conditional imports*:
- `connection.dart` (exporta según `dart.library.io` vs `dart.library.js_interop`)
- `connection_native.dart`: mantiene intacto `NativeDatabase.createInBackground` con `carmain.sqlite` y `WAL`.
- `connection_web.dart`: usa `WasmDatabase.open(databaseName: 'carmain_db', sqlite3Uri: Uri.parse('sqlite3.wasm'), driftWorkerUri: Uri.parse('drift_worker.js'))`.
- Añadir `sqlite3.wasm` y `drift_worker.js` en `app/web/` (versión exacta compatible con `drift` y `sqlite3` de `pubspec.lock`).

### 3.2. Fotos de vehículo y evidencias sin `dart:io`
Crear un helper pequeño de almacenamiento multimedia (`lib/utils/media_storage*.dart` con conditional import o rama `kIsWeb`):
- **Nativo**: mantiene guardado de archivo en `getApplicationDocumentsDirectory()` + ruta en `fotoPath` / `evidencia`.
- **Web**: lee `Uint8List` desde `XFile.readAsBytes()` y guarda un Data URI compacto (`data:image/jpeg;base64,...`) con compresión moderada (p. ej. `maxWidth: 960`, `imageQuality: 78` en Web para no inflar IndexedDB).
- **Renderizado** en [vehiculo_avatar.dart](app/lib/widgets/vehiculo_avatar.dart) y [registrar_mantenimiento_screen.dart](app/lib/screens/registrar_mantenimiento/registrar_mantenimiento_screen.dart):
  - Helper compartido `imagenLocalODataUri(String ruta)` (reemplaza `Image.file(File(...))`): si empieza por `data:image/`, decodifica los bytes con `UriData` y usa `Image.memory`; en nativo usa `Image.file` (solo en el archivo `*_native.dart`).

### 3.3. Exportación e importación sin `File` temporal
- **[backup_service.dart](app/lib/services/backup_service.dart)**:
  - Agregar `importarJsonString(String raw)` (reutilizable por archivo nativo y por bytes en Web).
  - En `exportarVehiculo` y `exportarTodo`: en Web (`kIsWeb`), usar `XFile.fromData(utf8.encode(jsonPretty), mimeType: 'application/json', name: nombre)` con `Share.shareXFiles` o descarga directa vía `<a download>` (fallback confiable en iOS Safari, donde `navigator.share` con archivos a veces falla).
  - En el selector de importación (`file_picker`): usar `withData: kIsWeb` para leer `result.files.single.bytes` en Web en lugar de `path`.
- **[pasaporte_pdf_service.dart](app/lib/services/pasaporte_pdf_service.dart)**:
  - En Web, entregar los `bytes` del PDF directamente con descarga del navegador (`Blob` + nueva pestaña / descarga, que en iOS Safari abre el visor nativo con botón "Compartir / Guardar en Archivos") en vez de escribir a `getTemporaryDirectory()`.

### 3.4. Plataformas, URL por defecto y limpieza de `relay_client.dart`
- **[planes_screen.dart](app/lib/screens/planes/planes_screen.dart#L163-L165)**:
  ```dart
  static bool get _esBuildDeTienda =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);
  ```
  Con esto, iOS Web usa automáticamente el flujo **Mercado Pago** ya implementado.
- **[notificaciones_service.dart](app/lib/services/notificaciones_service.dart)** y **[main.dart](app/lib/main.dart)**:
  - Retornar inmediatamente en `inicializar()` / `_arrancarNotificaciones()` si `kIsWeb` es `true`.
- **[providers.dart](app/lib/providers/providers.dart#L49-L55)**:
  - En `ServidorUrlNotifier.build()`, si `kIsWeb` y no hay override guardado, usar `normalizar(Uri.base.origin)` como URL por defecto (en lugar de hardcodear el dominio Tailscale), permitiendo servir la app desde cualquier dominio/puerto sin recompilar.
- **[relay_client.dart](app/lib/services/relay_client.dart)**:
  - Como no se usa en producción actualmente, migrarlo a un stub multiplataforma o eliminarlo/aislarlo tras conditional import para que no importe `dart:io` en compilación Web.

### 3.5. Soporte PWA para iPhone (`app/web/`)
Generar `app/web/` con `flutter create --platforms=web .` y ajustar:
- `web/index.html`:
  - `<meta name="apple-mobile-web-app-capable" content="yes">`
  - `<meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">`
  - `<meta name="apple-mobile-web-app-title" content="CarMain">`
  - `<meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no, viewport-fit=cover">`
  - `<link rel="apple-touch-icon" href="icons/Icon-192.png">`
- `web/manifest.json`: nombre `"CarMain"`, `display: "standalone"`, colores coherentes con `ios_theme.dart`, iconos a partir de `assets/images/logo_square.png`.
- **Google Fonts (`google_fonts`)**: empaquetar las fuentes usadas (`Outfit`, `Inter`) o permitir `https://fonts.gstatic.com` en la CSP; empaquetarlas en `assets/fonts/` es más rápido, funciona offline y mantiene la CSP cerrada a `'self'`.

---

## 4. Cambios en el backend (`servidor-go/`)

### 4.1. Servir la app Web estática (`servidor-go/webapp/` o similar)
Igual que [webmecanico/handler.go](servidor-go/webmecanico/handler.go):
- Embeber `dist/` compilado con `flutter build web --release --base-href /app/ --dart-define=API_KEY=...` (o bajo `/` si se reserva la raíz para la app del dueño y `/m` para el mecánico).
- **Reglas de caché**:
  - `index.html`, `flutter_service_worker.js`, `manifest.json`: `Cache-Control: no-cache, no-store, must-revalidate` para que actualizaciones se apliquen al recargar.
  - `assets/`, `canvaskit/`, `*.wasm`, `*.js` con hash: caché largo.
- **Content-Security-Policy (CSP)** adaptada a Flutter Web:
  - `default-src 'self'`
  - `script-src 'self' 'wasm-unsafe-eval'` (necesario para Skwasm/CanvasKit y `sqlite3.wasm`; sin `'unsafe-eval'` si el build lo permite, verificar en pruebas)
  - `style-src 'self' 'unsafe-inline'`
  - `img-src 'self' data: blob: https://raw.githubusercontent.com https://www.google.com` (logos de marcas externos; opcionalmente proxear o cachear logos en el servidor en el futuro para cerrar `img-src` a `'self' data: blob:`)
  - `connect-src 'self' https://raw.githubusercontent.com https://www.google.com` (o `'self'` si las fuentes/logos no usan fetch XHR)
  - `worker-src 'self' blob:` (necesario para `drift_worker.js` y service worker de Flutter)
  - `object-src 'none'; base-uri 'none'; frame-ancestors 'none'`

### 4.2. Retorno de pagos Mercado Pago en Web
Revisar `PaginaResultadoPago` (`/pagos/resultado` en [router.go](servidor-go/router.go#L117)): en iOS Web el checkout abre una pestaña/ventana con `url_launcher`. Verificar que tras pagar, el usuario pueda volver fácilmente a `/app/` y tocar "Ya pagué" (o recargar estado de suscripción al volver el foco a la pestaña con `AppLifecycleState.resumed`).

---

## 5. Continuidad de datos (Safari ITP y migración futura a iOS nativo)

Dado que Safari puede limpiar IndexedDB tras ~7 días sin uso si el usuario no instala la PWA en pantalla de inicio:

1. **Banner suave en Web**: al detectar `kIsWeb` en Safari móvil (fuera de modo standalone), sugerir *"Añade CarMain a tu pantalla de inicio para conservar tus datos y acceder como app"*.
2. **Auto-backup opcional / Backup en la nube**:
   - **Opción A (recomendada si se quiere resiliencia automática)**: agregar un servicio de auto-backup con *debounce* (p. ej. 8 segundos tras guardar cambios en vehículos/registros/planes) que suba el JSON (sin imágenes base64 pesadas para respetar el tope de 2 MB de `TamMaxBackupNube`) a `POST /api/cuenta/backup`, y al iniciar sesión en un navegador vacío ofrezca restaurar con 1 toque desde `GET /api/cuenta/backup`.
   - **Decisión de producto pendiente**: hoy `/api/cuenta/backup` exige entitlement Plus (`BACKUP_REQUIRES_PLUS` en [handler.go](servidor-go/cuentas/handler.go#L338-L344)). Decidir si para cuentas Gratis en Web se mantiene solo la recomendación de descargar backup `.json` manual o si se habilita respaldo básico en texto (sin fotos).

---

## 6. Endurecimiento de seguridad específico para Web

Tal como se analizó previamente:
1. **Asumir `API_KEY` pública en el bundle Web**: no depender de `X-Api-Key` como secreto en Web; toda operación sensible sigue protegida por Bearer token por cuenta (`MiddlewareRequerido`), validación de ownership y `rateLimiter`.
2. **Limpieza completa al cerrar sesión en Web**: al ejecutar logout o revocar sesiones en `kIsWeb`, además de limpiar `SecureStorageService`, vaciar las tablas locales de Drift (`AppDatabase`) para no dejar datos del garaje ni `SesionesMecanico.tokenLargo` en navegadores compartidos.
3. **Verificación de `Cache-Control: no-store` en `/api/*`**: ya implementado en [seguridad.go](servidor-go/seguridad/seguridad.go#L51-L53).
4. **Habilitación obligatoria de HTTPS**: sin HTTPS, iOS Safari deshabilita `WebCrypto` (`flutter_secure_storage`) y Service Workers.

---

## 7. Fases de ejecución sugeridas

| Fase | Alcance | Criterio de hecho |
|---|---|---|
| **1. Desacoplar `dart:io`** | `database` (`connection_*`), helper multimedia para fotos/evidencias, `backup_service` con bytes, `pasaporte_pdf_service` con bytes, `!kIsWeb` en `planes_screen` y `notificaciones_service`, `Uri.base.origin` en `providers`, limpiar `relay_client`. | `flutter test`, `flutter analyze` y `flutter build apk --release` siguen pasando sin regresiones en Android. |
| **2. Scaffolding Web + PWA** | `flutter create --platforms=web .`, `sqlite3.wasm` + `drift_worker.js`, `index.html` (meta tags iOS) + `manifest.json`, fuentes locales (opcional recomendado). | `flutter build web --release` compila limpio y arranca en Chrome local contra `servidor-go`. |
| **3. Hosting en `servidor-go`** | Handler estático embebido en `/app/` (o `/`), CSP ajustada a Flutter Wasm, script de deploy actualizado (`deploy.ps1` / Makefile). | `go test ./...` pasa; la app carga desde `https://<tailscale>` sin errores de CSP ni consola. |
| **4. Resiliencia iOS y pruebas reales** | Limpieza de DB en logout Web, banner "Agregar a pantalla de inicio" en iOS Safari, (opcional) auto-backup debounced, pruebas en iPhone real (crear vehículo, registrar mantenimiento con foto, exportar PDF/JSON, flujo Mercado Pago). | Flujo completo verificado en iPhone Safari + Android APK intacto. |

---

## 8. Plan de pruebas

- **Unitarias / Widget (`app/test/`)**:
  - `backup_service`: test de `importarJsonString` y generación de bytes sin tocar `dart:io`.
  - `planes_screen`: test verificando que con `kIsWeb` (o helper `esBuildDeTienda(isWeb: true, platform: TargetPlatform.iOS)`) se selecciona Mercado Pago y no IAP.
  - Ejecutar toda la suite existente (`flutter test`) y `flutter build apk --release` para confirmar cero regresiones en móvil.
- **Backend (`servidor-go/`)**:
  - Tests del nuevo handler estático (CSP presente, `no-cache` en `index.html`, caché largo en assets, rutas SPA devuelven `index.html`, `/api/*` y `/m/*` siguen funcionando).
- **Manual en iPhone real (Safari + PWA instalada)**:
  - Registro/login, creación de vehículo (IA + logo de marca), subida de foto/evidencia, registro de mantenimiento, generación de Pasaporte PDF, descarga/importación de backup JSON, compartir con mecánico (`/m`), logout y verificación de limpieza de IndexedDB.
