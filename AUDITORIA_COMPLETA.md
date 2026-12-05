# Auditoría Completa de Ingeniería, Seguridad y Producto — CarMain

> **Fecha:** 4 de diciembre de 2026  
> **Alcance:** App Flutter Android/iOS/Web (`app/`), Backend Go (`servidor-go/`), Web del Mecánico (`web-mecanico/`), scripts/servicios de despliegue (`carmain.service`, `deploy.ps1`, `.env.example`) e higiene del repositorio.  
> **Método:** Análisis estático completo de código fuente, verificación de configuraciones de build/release, ejecución real de suites de pruebas, compilación de artefactos y detector de condiciones de carrera (`-race`).

---

## 1. Matriz de verificación ejecutada en esta auditoría

| Componente / Chequeo | Comando ejecutado | Resultado | Nota clave |
| --- | --- | --- | --- |
| **Backend Go (unit + HTTP)** | `go test -count=1 ./...` | ✅ **Pasa** (8 paquetes) | Incluye Resend/OTP, admin, pagos, webapp, webmecanico |
| **Backend Go (detector de carreras)** | `go test -race -count=1 ./...` | ✅ **Pasa** (0 races) | Verificados `servidor-go`, `cuentas`, `biblioteca`, `shared`, `seguridad`, `pagos`, `webapp`, `webmecanico` |
| **Backend Go (análisis estático)** | `go vet ./...` | ✅ **Pasa** | Sin advertencias ni errores |
| **App Flutter (unit + widget)** | `flutter test` | ✅ **155/155 pasan** | Incluye `AuthGate`, migración local, OTP, planes remotos |
| **App Flutter (análisis estático)** | `flutter analyze` | 🟡 **0 errores / 73 infos** | 72 `info` de deprecación Flutter 3.47+ (`material.dart`/`cupertino.dart`) + 1 `use_null_aware_elements` (`ios_components.dart:86`) |
| **Web del Mecánico (contrato TS)** | `npm test` (`test_vectores.ts`) | ❌ **5 pasan / 1 falla** | Vector 3 (*Servicio recién realizado*) falla por bomba de tiempo sin `ahora` fijo |
| **Builds Release y Despliegue** | `flutter build web` + `apk` + `carmain-server` | ✅ **Compilan y corren** | Web PWA (`HTTP 200` en `/app/`), APK `81.0 MB` instalado y activo en `skdey9pvemmf9xdi` |

---

## 2. Hallazgos Críticos / Bloqueantes para Producción y Tiendas (P0)

### P0-1 · Firma `ES256` de Apple incompatible con StoreKit 2 / App Store V2 reales
- **Archivo:** [servidor-go/pagos/appstore.go](servidor-go/pagos/appstore.go#L148-L151)
- **Detalle:** `ValidarJWSApple` verifica la firma con `ecdsa.VerifyASN1(clave, sum[:], firma)`. Según RFC 7515/7518, el algoritmo `ES256` de JWS usa formato raw `R || S` (64 bytes big-endian concatenados), **no** ASN.1 DER (`appstore_test.go:142` solo pasa porque el test firma con `ecdsa.SignASN1`).
- **Impacto:** En producción contra Apple real, el **100%** de las verificaciones iOS y webhooks de App Store fallarán.

### P0-2 · Verificación de firma y ciclo de vida en Mercado Pago
- **Archivos:** [servidor-go/pagos/mercadopago.go](servidor-go/pagos/mercadopago.go#L155-L180), [servidor-go/cuentas/handler.go](servidor-go/cuentas/handler.go#L984), [servidor-go/cuentas/store.go](servidor-go/cuentas/store.go#L1123), [servidor-go/main.go](servidor-go/main.go#L98-L107)
- **Detalles verificados:**
  1. `ValidarFirmaWebhook` (`mercadopago.go:175`) concatena el `body` crudo al manifiesto (`"id:" + dataID + ";request-id:" + xRequestID + ";ts:" + ts + ";" + string(body)`), mientras el manifiesto estándar v1 de Mercado Pago no incluye el body y toma `data.id` también de query params. Además no valida antigüedad de `ts` (replay window).
  2. `procesarEventoPagoAutorizado` (`handler.go:984`) invoca `ActivarSuscripcion(cuentaID, pagoID, time.Time{})`, lo que pisa `c.Suscripcion.FechaFin = time.Time{}` (año 0001). Como `SuscripcionesParaReconciliar` (`store.go:1251`) revisa `ahora.After(sus.FechaFin)`, esas cuentas quedan marcadas para reconciliación perpetua.
  3. `PreapprovalDeCuenta` (`store.go:1260-1268`) y el ticker diario en `main.go` no filtran por `Proveedor == ProveedorMercadoPago`, enviando tokens/IDs de **Google Play** y **Apple** a la API de Mercado Pago.
  4. Si `PUBLIC_BASE_URL` está vacío en `.env`, `handler.go:782-795` envía `back_url` relativa (`/pagos/resultado`).

### P0-3 · Path injection y bypass de pertenencia en compras de tienda (Google Play / Apple)
- **Archivos:** [servidor-go/pagos/googleplay.go](servidor-go/pagos/googleplay.go#L111-L112), [servidor-go/cuentas/handler.go](servidor-go/cuentas/handler.go#L1104-L1120)
- **Detalles verificados:**
  1. `VerificarSuscripcion` interpola `purchaseToken` directo con `fmt.Sprintf` sin `url.PathEscape()`.
  2. `VerificarSuscripcionGoogleHandler` (`handler.go:1104-1111`) y `VerificarSuscripcionAppleHandler` (`handler.go:1243-1250`) solo comparan `CuentaID` / `AppAccountToken` cuando `!= ""`. Si el token llega sin identificador de cuenta vinculado, cualquier cuenta autenticada podría reclamarlo; tampoco validan unicidad (`BuscarPorPreapproval`) para evitar reuso multi-cuenta del mismo recibo.
  3. `if !h.Store.SuscripcionActiva(cuenta.ID)` (`handler.go:1119, 1261`) omite `VincularSuscripcion` cuando ya hay una suscripción activa, bloqueando actualizaciones de plan/ciclo (upgrades).

### P0-4 · Configuración Android Release aún con clave `debug` y sin R8
- **Archivo:** [app/android/app/build.gradle.kts](app/android/app/build.gradle.kts#L33-L41)
- **Detalle:** `release` usa `signingConfig = signingConfigs.getByName("debug")`, `isMinifyEnabled = false` y `isShrinkResources = false` (desactivados por conflicto previo con `shared_preferences_android`).
- **Impacto:** No es publicable en Google Play Store y el código Kotlin/Java queda sin ofuscación ni reducción de tamaño (`81.0 MB` APK).

### P0-5 · Credenciales operativas y hosting de producción pendientes
- **Detalle:** En `servidor-go/.env` faltan configurar `RESEND_API_KEY` (recuperación/verificación real de correos), credenciales de `MP_*` y `GOOGLEPLAY_*`. Además `urlPorDefecto` (`app/lib/providers/providers.dart:49`) apunta aún al PC vía Tailscale Funnel en lugar de un VPS estable con dominio propio (ver S-01).

---

## 3. Hallazgos Altos · Bugs Funcionales, Concurrencia y UX (P1)

### P1-1 · Condiciones en endpoints de IA (`Coalescer`, caché y cuota)
- **Archivos:** [servidor-go/biblioteca/handler.go](servidor-go/biblioteca/handler.go#L253-L287), [servidor-go/biblioteca/motorizacion.go](servidor-go/biblioteca/motorizacion.go#L36-L106), [servidor-go/biblioteca/componente.go](servidor-go/biblioteca/componente.go#L71-L97)
- **Detalles:**
  1. **`esFallback` desincronizado en peticiones concurrentes:** En `PlanHandler`, la bandera `esFallback` solo se asigna dentro del closure de `planCoalescer.Do`. Si un segundo request espera en el `Coalescer`, recibe el plan fallback pero con `RequiereReview: false`.
  2. **Cancelación cruzada:** Se pasa `c.Request.Context()` del primer cliente al `Coalescer`; si ese cliente aborta, cancela Gemini para todos los solicitantes agrupados.
  3. **Descuento de cuota en error/fallback:** `registrarUsoIAMiss(cuentaID)` se ejecuta aunque el backend haya devuelto un plan genérico fallback o listas vacías por fallo de Gemini.
  4. **Caché sin normalización:** `MotorizacionHandler` y `cache.go` no normalizan `ToLower`/`TrimSpace` al generar claves, fragmentando la caché de Gemini.

### P1-2 · Regresión de test y manejo de errores en `web-mecanico/`
- **Archivos:** [web-mecanico/test_vectores.ts](web-mecanico/test_vectores.ts#L33), [web-mecanico/src/main.ts](web-mecanico/src/main.ts#L317-L319), [servidor-go/biblioteca/handler.go](servidor-go/biblioteca/handler.go#L641-L645)
- **Detalles:**
  1. `test_vectores.ts` falla hoy en **Vector 3** (*Servicio recién realizado*: esperaba `ok`, obtiene `proximo`) porque evalúa fechas de 2026-01 contra la fecha actual del sistema sin fijar `ahora` (regresión S-38 aún viva en TS).
  2. En `web-mecanico/src/main.ts:691-700`, ítems vencidos únicamente por fecha (con `kmRestantes >= 0`) muestran detalle vacío (`""`).
  3. Cuando el buzón de la sesión alcanza el máximo de 20 propuestas (`shared/session.go:479-481`), `EnviarPropuestaMecanicoHandler` retorna `404` igual que una sesión revocada, provocando que la web del mecánico cierre la ficha diciendo que el dueño revocó el acceso.

### P1-3 · Webhooks de pagos silencian fallos transitorios y falta de validación Apple Sandbox/Prod
- **Archivos:** [servidor-go/cuentas/handler.go](servidor-go/cuentas/handler.go#L889-L996), [servidor-go/pagos/appstore.go](servidor-go/pagos/appstore.go#L191-L197)
- **Detalles:**
  - Ante errores 5xx/red consultando Mercado Pago o Google Play, los webhooks responden `200 OK`, impidiendo reintentos automáticos del proveedor.
  - `WebhookMercadoPagoHandler` responde `200` por JSON inválido **antes** de verificar `ValidarFirmaWebhook`.
  - `procesarEventoPagoAutorizado` ejecuta `MarcarPagoProcesado` aunque `ActivarSuscripcion` devuelva error; `MarcarPastDue` no verifica idempotencia por `UltimoPagoID`; `WebhookGooglePlayHandler` no valida `notif.PackageName`.
  - `TransaccionApple` no verifica `bundleId` ni `environment` (`Sandbox` vs `Production`), ni aplica fallback a `BuscarPorPreapproval(tx.OriginalTransactionID)` en webhooks cuando `AppAccountToken` viene vacío.

### P1-4 · `google_fonts` en Flutter Web bajo CSP `'self'`
- **Archivos:** [servidor-go/webapp/handler.go](servidor-go/webapp/handler.go#L20-L29), [app/pubspec.yaml](app/pubspec.yaml#L43)
- **Detalle:** `app` usa `google_fonts: ^6.2.1` sin fuentes locales `.ttf`/`.otf` en `assets/`, mientras la CSP de `/app/` restringe `font-src 'self' data:` y `connect-src 'self' https://raw.githubusercontent.com https://www.google.com`, bloqueando la descarga dinámica de tipografías en Web (el navegador cae a fuentes del sistema).

### P1-5 · Validación incompleta de sesiones de taller y adjuntos
- **Archivo:** [servidor-go/biblioteca/handler.go](servidor-go/biblioteca/handler.go#L321-L393)
- **Detalle:** `CrearSesionHandler` no valida que `req.VehiculoID` pertenezca a `cuentaAuth.VehiculoIDs`, y `validarPropuestaV1` (`handler.go:697-699`) no valida tamaño/MIME/campo individual dentro de cada `PropuestaAdjunto` (hasta 10 por propuesta) ni formato estricto de `Fecha` / `Moneda`.

---

## 4. Hallazgos Medios · Seguridad, Operación y Deuda Técnica (P2)

### P2-1 · Hardening de middlewares y logging en `servidor-go`
- [servidor-go/router.go](servidor-go/router.go#L159-L160): `CapsMiddleware` solo acota 8 query params (deja sin tope `tipoVehiculo`, `drivetrain`, `combustible`, `transTipo`, `aspiracion`).
- [servidor-go/router.go](servidor-go/router.go#L192-L196): `POST /api/auth/verificacion/confirmar` carece de rate limiter dedicado (`rlRecuperacion`), dependiendo solo de `rlGlobal` (aunque el OTP caduca a 5 fallos). `GET /relay` (si `ENABLE_RELAY=true`) tampoco pasa por `rlSesion`/`rlGlobal`.
- [servidor-go/seguridad/seguridad.go](servidor-go/seguridad/seguridad.go#L132-L158): evicción LRU `O(N)` bajo `rl.mu.Lock()` al superar 4096 cubetas en la misma ventana; `SanitizeLog` (`seguridad.go:69-80`) no filtra `0x7f` (DEL).
- [servidor-go/cuentas/handler.go](servidor-go/cuentas/handler.go#L1169-L1170): `WebhookGooglePlayHandler` imprime el `purchaseToken` completo en logs cuando no encuentra cuenta.
- Falta cabecera `Strict-Transport-Security` (depende del proxy externo) y política CORS explícita si algún día se separa el dominio del frontend.

### P2-2 · Performance y resiliencia del servidor Go
- [servidor-go/biblioteca/gemini.go](servidor-go/biblioteca/gemini.go#L68-L165): crea un `http.Client` nuevo en cada petición, re-lee variables de entorno cada vez y su rotación secuencial de 4 claves con `Timeout: 60s` puede superar el `WriteTimeout: 90s` del servidor HTTP (`main.go:67`).
- [servidor-go/cuentas/store.go](servidor-go/cuentas/store.go#L280): persistencia en archivo único `cuentas.json` (lock global y reescritura completa del JSON en cada operación); `pagosProcesados` tiene poda de 90 días solo cuando corre `guardarLocked` o el limpiador, pero si crece el número de cuentas convendrá migrar a PostgreSQL/SQLite.
- [servidor-go/shared/session.go](servidor-go/shared/session.go#L384-L398): `LimpiarExpiradas` cuenta doble cada sesión expirada (por `codigo` y `tokenLargo`) y el mapa en memoria no tiene tope máximo global bajo `MemoryMax=512M`.

### P2-3 · Scripts de despliegue, Web del Mecánico y dependencias móviles
- [servidor-go/deploy.ps1](servidor-go/deploy.ps1#L24-L37): solo compila `web-mecanico`, **no** recompila `webapp/dist` (Flutter Web); conserva `VpsHost` de ejemplo `"CAMBIA-ME.duckdns.org"` y acoplamiento a `linux/arm64`.
- [servidor-go/carmain.service](servidor-go/carmain.service): excelente aislamiento (`ProtectSystem=strict`, `ProtectHome=yes`, `MemoryMax=512M`), pero exige estrictamente que `CUENTAS_DB_PATH` y `CARMAIN_BACKUP_DIR` vivan dentro de `/opt/carmain/data` (si se usa la ruta de `.env.example`, fallará al escribir).
- [servidor-go/webmecanico/handler.go](servidor-go/webmecanico/handler.go#L50-L54): sirve `index.html` (`200`) también para assets inexistentes con extensión (`.js`, `.css`).
- [app/pubspec.yaml](app/pubspec.yaml#L38-L83): `sqlite3_flutter_libs: ^0.6.0+eol` marcada EOL y `freezed: ^4.0.0-dev.3` pre-release; [app/android/app/src/main/res/xml/network_security_config.xml](app/android/app/src/main/res/xml/network_security_config.xml) permite cleartext local en `src/main` (conviene moverlo a `src/debug`).
- [app/web/index.html](app/web/index.html#L22): `user-scalable=no` bloquea el zoom de accesibilidad; [app/ios/Runner/Info.plist](app/ios/Runner/Info.plist#L10) muestra `"Car Main"` (con espacio) en iOS vs `"CarMain"` en Android/Web.

---

## 5. Evaluación específica: XSS, MITM, Cobros/Mensualidad y Tope de Vehículos

### 5.1. XSS y saneamiento de salida
- **Web del Mecánico (`web-mecanico/src/main.ts`):** aunque renderiza mediante `appEl.innerHTML` (`main.ts:980-996`), todas las interpolaciones de campos del vehículo, alertas, historial e inputs pasan por `esc()` (`main.ts:205-212`, escape completo de `& < > " '`) y las clases CSS dinámicas pasan por `safeClass()` con whitelist (`main.ts:214-217`). Además `webmecanico/handler.go:17-25` impone CSP `script-src 'self'; object-src 'none'; base-uri 'none'; frame-ancestors 'none'`. Única relajación: `style-src 'self' 'unsafe-inline'`.
- **Página de retorno de pagos (`cuentas/handler.go:1026-1045`):** `PaginaResultadoPago` responde HTML estático sin parámetros dinámicos ni scripts (cero XSS reflejado), protegido además por `X-Frame-Options: DENY` global de `SecurityHeadersMiddleware`.
- **Correos Resend (`cuentas/mailer.go:195-204`):** `htmlEscapeBasico` escapa saludo/nombre/OTP antes de insertarlos en el HTML del correo.
- **Flutter Web PWA (`media_storage_web.dart` / `descarga_archivo_web.dart` / `pasaporte_pdf_service.dart`):**
  - Las imágenes en Web solo emiten Data URIs `image/png`, `image/webp` o `image/jpeg` (`media_storage_web.dart:15-20`), nunca `image/svg+xml` (evita SVG con `<script>`).
  - Las descargas `.json`/`.pdf` usan `URL.createObjectURL(Blob)` con revocación diferida a 10 s sin inyección HTML.
  - Los PDF se construyen con widgets nativos `pw.Text` sin pasar por HTML.

### 5.2. MITM, transporte y exposición de secretos
- **TLS por defecto:** `AndroidManifest.xml` fija `android:usesCleartextTraffic="false"` y iOS `Info.plist` mantiene ATS estricto sin excepciones.
- **Brecha P2 en Android (`network_security_config.xml`):** al estar en `src/main/res/xml/`, habilita tráfico HTTP en texto claro hacia `127.0.0.1`, `10.0.2.2` y `localhost` también en compilaciones `release`. Debe moverse a `src/debug/`.
- **Sin Certificate Pinning (`S-19`):** `ApiClient` y el navegador confían en las CAs del sistema/navegador (Tailscale Funnel con Let's Encrypt). Un atacante con CA raíz instalada en el dispositivo (proxy corporativo o dispositivo comprometido) podría interceptar tráfico.
- **Override de URL (`dashboard_screen.dart:25-150`):** `EditarServidorDialog` está marcado `@visibleForTesting` (no expuesto al usuario) y limpia `authToken` y `cuentaActual` si cambia la URL, pero `_validarUrl` aún acepta esquema `http://` sin restringirlo a loopback en release.
- **`X-Api-Key` en Web PWA:** al compilarse en el cliente con `--dart-define=API_KEY=...`, es visible en `main.dart.js` para cualquier visitante de `/app/` (propio de toda SPA pública). Solo mitiga tráfico casual; la autorización real debe recaer siempre en `Authorization: Bearer` y TLS HTTPS.

### 5.3. Cobros, suscripciones y mensualidad (hallazgos adicionales críticos)
1. **Bug de negocio en cancelación (`cuentas/store.go:165-173` vs `1153-1169`):**
   - `CancelarSuscripcion` documenta que al cancelar *"los entitlements corren hasta el período ya pagado (`FechaFin`)"*, pero `planEfectivo()` (`store.go:165-173`) **solo** acepta `EstadoSuscripcionActiva` y `EstadoSuscripcionPastDue`, omitiendo `EstadoSuscripcionCancelada`.
   - **Impacto real:** al cancelar, el usuario pierde **inmediatamente** su plan Plus/Taller Pro aunque le resten 29 días o varios meses ya pagados de su ciclo mensual/anual.
   - Adicionalmente, `planEfectivo()` nunca comprueba `FechaFin` si `Estado == activa` y el servidor estuvo apagado al vencer el período.
2. **Bloqueo de upgrades de plan:**
   - En Mercado Pago, `IniciarSuscripcionHandler` (`handler.go:774`) responde `409 SUSCRIPCION_YA_ACTIVA`, impidiendo subir de `Básico` a `Plus` sin cancelar antes.
   - En Google Play / App Store (`handler.go:1119, 1261`), `if !h.Store.SuscripcionActiva(cuenta.ID)` omite `VincularSuscripcion` si ya existe una suscripción activa, impidiendo actualizar `Plan` y `Ciclo` tras un upgrade en tienda.
3. **Baja de cuenta antes de cancelar MP (`cuentas/handler.go:493-516`):**
   - `EliminarCuentaHandler` borra primero la cuenta en `Store` y luego intenta cancelar el preapproval en Mercado Pago. Si MP falla por error temporal de red, el usuario pierde su cuenta pero el cobro mensual automático continúa activo en Mercado Pago. Debe cancelarse en MP **antes** de borrar en `Store`.
4. **Spinner colgado y requisito iOS omitido en `PlanesScreen`:**
   - [compras_tienda_service.dart](app/lib/services/compras_tienda_service.dart#L81-L82): `PurchaseStatus.canceled` no emite nada a `_resultados`, dejando `_procesandoPago = true` bloqueado en `PlanesScreen` si el usuario cancela el pago nativo.
   - [planes_screen.dart](app/lib/screens/planes/planes_screen.dart): aunque `ComprasTiendaService.restaurar()` (`compras_tienda_service.dart:59`) existe, no hay botón `"Restaurar compras"` visible en la UI (obligatorio en revisión de App Store).
   - Un usuario `esAdmin` ve los botones de pago activos sin indicarle que ya tiene permisos ilimitados.
   - *(Sumado a los P0 de sección 2: firma ES256 ASN.1 vs R||S en Apple, manifiesto con body y `FechaFin` cero en Mercado Pago, `PreapprovalDeCuenta` sin filtro de proveedor, y path injection/validación vacía en Google Play).*

### 5.4. Tope de vehículos (bypass y consistencia cliente ↔ servidor)
1. **Bypass directo por `"Importar"` JSON (`garaje_sidebar.dart:66-100`, `backup_service.dart:160-226`):**
   - `BackupService.importarJson` inserta todos los vehículos del `.json` en Drift **sin** consultar `entitlementsActualesProvider.maxVehiculos` ni invocar `api.registrarVehiculoEnCuenta(v.id)`. Un usuario en **Gratis** (tope 1) o **Plus** (tope 10) puede importar un archivo con 20 vehículos y operar con todos localmente.
2. **Desincronización offline persistente (`providers.dart:648-663`, `crear_vehiculo_screen.dart:504`):**
   - `crear_vehiculo_screen.dart:504` siempre crea vehículos nuevos con `propietarioId: 'local'` cuando `existente == null`.
   - En `crearVehiculoProvider` (`providers.dart:650-663`), si no hay red o falla la llamada al servidor (excepto `QuotaExceededException`), captura el error y guarda el vehículo en BD local, pero **no existe una cola de reconciliación al recuperar conexión** (solo se intenta al hacer login en `_prepararCambioDeCuenta`). Un usuario con 2 dispositivos (Android offline + Web online) puede superar su cupo de servidor indefinidamente.
3. **Degradación de plan sin política en vehículos excedentes:**
   - Al bajar de Plus (ej. 8 vehículos) a Gratis (tope 1), los 8 permanecen activos y utilizables para nuevas sesiones de taller; solo se bloquea agregar el 9.º.
4. **Concurrencia server-side correcta:** en el backend, `Store.RegistrarVehiculo` (`store.go:941-977`) verifica e inserta bajo `s.mu.Lock()`, evitando condiciones de carrera TOCTOU en peticiones paralelas autenticadas, y `LiberarVehiculoHandler` (`handler.go:290`) revoca sesiones de taller asociadas para evitar rotación fraudulenta de cupo.

---

## 6. Controles sólidos ya implementados (verificados)

- **Autenticación y gestión de cuentas:** `APIKeyMiddleware` con hash SHA-256 + `ConstantTimeCompare`, tokens Bearer guardados como hash SHA-256, `bcrypt` cost 12, lockout exponencial por cuenta (`store.go`), `AuthGate` obligatorio desde la raíz (`main.dart`), recuperación por OTP de 6 dígitos (TTL 15 min, cooldown 60 s, máx 5 intentos, anti-enumeración) con Resend, verificación de email, cambio de contraseña con revocación de otras sesiones, eliminación de cuenta y limpieza de IndexedDB al salir en Web.
- **Almacenamiento cliente:** `flutter_secure_storage` (Keystore/Keychain) para token/cuenta, `android:allowBackup="false"`, `usesCleartextTraffic="false"` y ATS iOS estricto sin excepciones.
- **Seguridad API / IA / Mecánico:** `DisallowUnknownFields` en propuestas, sanitización de prompts e ítems devueltos por IA (`investigador.go`), ownership estricto por `CuentaID` (sin IDOR en sesiones ni backups), `esc()` + CSP estricta en `/m/` y `/app/`, y limpieza de query tokens `?s=`/`?c=` en `web-mecanico`.
- **Precios y topes dinámicos:** fuente única de verdad server-side (`GET /api/planes` + `CatalogoPublicoPlanes()`), Plus ajustado a 10 vehículos/sesiones y cuenta `admin@carmain.app` con permisos ilimitados en backend.

---

## 7. Plan de remediación recomendado

1. **Antes de habilitar cobros reales o publicar en tiendas (P0):**
   - Corregir `planEfectivo()` para conservar entitlements hasta `FechaFin` también cuando `Estado == cancelada` (y degradar si `activa` ya superó `FechaFin`).
   - En `EliminarCuentaHandler`, cancelar primero la suscripción en Mercado Pago antes de borrar la cuenta en `Store`.
   - Corregir `ValidarJWSApple` para decodificar firma `ES256` raw `R || S` (64 bytes) y validar `bundleId`/`environment`.
   - Corregir `ValidarFirmaWebhook` de Mercado Pago (sin body, soportando `data.id` por query/numérico + ventana `ts`), corregir `FechaFin` en cobros recurrentes y filtrar `PreapprovalDeCuenta` solo a `ProveedorMercadoPago`.
   - Escapar `purchaseToken` con `url.PathEscape`, exigir `CuentaID`/`AppAccountToken` obligatorio (o resolver por `BuscarPorPreapproval` rechazando colisiones), permitir `VincularSuscripcion` en upgrades, añadir botón `"Restaurar compras"` en iOS y desbloquear `_procesandoPago` ante `PurchaseStatus.canceled`.
   - Configurar keystore de firma `release` para Android y habilitar R8/ProGuard con reglas para `shared_preferences`.
2. **Estabilización inmediata (P1):**
   - Validar el tope `maxVehiculos` y registrar en `/api/cuenta/vehiculos` también al importar `.json` (`BackupService.importarJson`), y añadir cola/reconciliación de vehículos creados offline al recuperar conexión.
   - Corregir `esFallback`, contexto independiente y no descontar cuota IA cuando Gemini falle o devuelva fallback en `biblioteca/`.
   - Fijar fecha de referencia `ahora` en `web-mecanico/test_vectores.ts`, devolver `429/409` distinto de `404` cuando el buzón alcance 20 propuestas y corregir detalle visual de ítems vencidos solo por fecha.
   - Retornar `502/503` en webhooks si falla la consulta upstream para permitir reintentos, y empaquetar las fuentes usadas por `google_fonts` en `app/assets/fonts/` para Web.
3. **Mantenimiento y despliegue VPS (P2):**
   - Mover `network_security_config.xml` a `src/debug/`, actualizar `deploy.ps1` para compilar también `webapp/dist`, migrar `urlPorDefecto` al dominio VPS definitivo y respaldar periódicamente `cuentas.json`.
