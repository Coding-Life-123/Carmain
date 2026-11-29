# Auditoría de Seguridad — CarMain

> **Fecha:** 29 de noviembre de 2026 · **Re-auditoría 1:** 29-11-2026 · **Re-auditoría 2:** 29-11-2026
> **Alcance:** app Flutter (`app/`), backend Go (`servidor-go/`), web del mecánico (`web-mecanico/`), configuración de despliegue (PC vía Tailscale Funnel + plan VPS Oracle) e higiene del repo.
> **Tipo:** auditoría defensiva de código propio (static code review). No incluye pentesting dinámico ni revisión del binario compilado.

---

## 0. Re-auditoría — Estado de los hallazgos

Segunda pasada verificando cada hallazgo contra el código actual; tercera pasada buscando fallos nuevos en rutas de datos no confiables (parsers de propuestas/planes IA, repositorio/BD local, gemini/cache, iOS ATS, pantallas nuevas). Estado por hallazgo:

| ID | Hallazgo | Estado | Nota |
|----|----------|--------|------|
| S-01 | Servidor en el PC personal expuesto | 🟡 Parcial | Bind a `127.0.0.1` + API_KEY obligatoria. **Pendiente ops:** migrar al VPS y actualizar `urlPorDefecto` (sigue apuntando al Funnel del PC) |
| S-02 | Sin aislamiento de recursos en el PC | 🟡 Parcial | `MemoryMax`/hardening listos en `carmain.service` para el VPS; en el PC queda mitigado por el bind local |
| S-03 | Sin monitoreo | ✅ Resuelto | Telemetría periódica en el log (`sesiones_taller_activas`, `cuentas`) |
| S-04 | Tokens en access logs | ✅ Resuelto | `gin.New()` + logger sanitizado; rutas no registradas enmascaradas con `EnmascararRutaSensible` |
| S-05 | Tokens activos en disco en claro | ✅ Resuelto | Tokens persistidos como hash SHA-256 con migración de legado |
| S-06 | Bypass de cupo sin cuenta | ✅ Resuelto | `POST /api/sesion` exige cuenta; cuota atómica (TOCTOU cerrado) |
| S-07 | Entitlements client-side | 🟡 Aceptado | Riesgo de negocio documentado (local-first); todo valor real sigue server-side |
| S-08 | Cuentas de prueba con planes pagos | ✅ Resuelto | Seed con guard `-confirmar`; credenciales escritas con permisos 0600 |
| S-09 | Sin flujo de pago | ⚪ Informativo | El plan sigue siendo solo server-side |
| S-10 | Placa siempre en el snapshot | ✅ Resuelto | `incluirPlaca` opt-in con toggle en la UI |
| S-11 | Snapshot en claro en el servidor | 🟡 Aceptado | Trust model documentado (TLS-only, sin E2EE) |
| S-12 | `allowBackup` activo | ✅ Resuelto | `android:allowBackup="false"` |
| S-13 | Token en SharedPreferences | ✅ Resuelto | `flutter_secure_storage` + migración + limpieza de prefs legacy + limpieza en 401 |
| S-14 | LogInterceptor en debug | ✅ Resuelto | Interceptor sin headers ni bodies |
| S-15 | Tokens en URLs/historial | ✅ Resuelto | Web limpia `?s=`/`?c=` con `history.replaceState`; logs enmascarados |
| S-16 | Nombres de usuario en el repo | ✅ Resuelto | `inst_user_settings.tmp` untracked + gitignored |
| S-17 | Cleartext en release | ✅ Resuelto | `usesCleartextTraffic="false"` + `network_security_config` (cleartext solo loopback/10.0.2.2) |
| S-18 | Override de URL sin advertencia | ✅ Resuelto | Confirmación + invalidación de token al cambiar servidor + indicador "no oficial" en vivo |
| S-19 | Sin certificate pinning | 🔵 Pendiente (P2) | Decisión documentada pendiente |
| S-20 | Transporte por defecto correcto | ⚪ Informativo | Sin cambios; iOS ATS sin excepciones (verificado) |
| S-21 | Código corto abre snapshot + regala token | ✅ Resuelto | `tokenLargo` fuera de la respuesta pública; `FailureBlocker` cableado (10 fallos/IP → 15 min, con test de regresión). Código corto sigue válido para GET por decisión de producto (entrada manual del mecánico) |
| S-22 | XSS almacenado web mecánico | ✅ Resuelto | `esc()` verificado en TODOS los campos del snapshot (marca, modelo, placa, VIN, notas…) + CSP estricta |
| S-23 | Token en WhatsApp | ⚪ By design | Plazos cortos por defecto (24 h) |
| S-24 | Relay suplantable | ✅ Resuelto | Ownership de cuenta, deviceID autorizado, sin pisa de conexiones, identidad impuesta por servidor, límites WS, validación de Origin. Nota de diseño: el mecánico no tiene cuenta — cuando el relay se active, ese lado necesitará un rol propio |
| S-25 | Documentación E2EE falsa | ✅ Resuelto | Comentarios corregidos con el trust model real |
| S-26 | `POST /api/sesion` sin límites | ✅ Resuelto | Body 256 KB, duración 60 s–7 días, rate limit, cuenta requerida |
| S-27 | API key extraíble + sin scoping | ✅ Resuelto | Operaciones de sesión scoped a la cuenta dueña; endpoints IA exigen cuenta |
| S-28 | Interes sin auth | 🟡 Parcial | Rate limit + body cap + tope 5000; email anónimo aceptado |
| S-29 | Tokens de 90 días | ✅ Resuelto | 30 días + revocación global (tokens + sesiones taller + cierre de WS) |
| S-30 | Contraseña 6 / bcrypt 10 | ✅ Resuelto | Mínimo 8 + tope 72 bytes + bcrypt cost 12 |
| S-31 | Sin verificación de email | 🔵 Pendiente (P2) | — |
| S-32 | Login sin lockout por cuenta | ✅ Resuelto | 5 fallos → backoff progresivo 1–15 min (verificado en store.go) |
| S-33 | Prompt injection / cache poisoning | ✅ Resuelto | Sanitización de prompt + whitelists/rangos server-side (`sanearPlanResp`: km ≤ 1M, meses ≤ 240, severo ≤ normal, 50 ítems/20 alertas máx) + saneado client-side (`plan_parser`) + cache con clave SHA-256 y LRU 500 |
| S-34 | systemd sin hardening | ✅ Resuelto | ProtectSystem=strict, ProtectHome, PrivateDevices, MemoryMax=512M, ReadWritePaths=data |
| S-35 | Historial git limpio | ⚪ Informativo | Verificado de nuevo — limpio |
| S-36 | Sin CSP en la SPA | ✅ Resuelto | CSP completa + headers globales |
| **S-37** | **Sesiones legacy sin CuentaID operables por cualquier cuenta** (nuevo, 3ª pasada) | ✅ Resuelto | `RevocarPorCuenta`/`ObtenerPropuestasPorCuenta`/`ConfirmarPropuestasPorCuenta` ahora con ownership estricta (deny-by-default): una sesión sin CuentaID no puede ser revocada/leída/confirmada por ninguna cuenta. Test de regresión en `session_test.go`. El flujo público (mecánico) no se ve afectado |
| **S-38** | **Tests "bomba de tiempo"** (nuevo, 3ª pasada — calidad, no seguridad) | ✅ Resuelto | `contrato_vectores_test` y `estado_item_desconocido_test` usaban `ultimaVezFecha: 2026-01-01` con intervalos de 12 meses sin fijar `ahora` → empezaron a fallar al acercarse dic-2026. Fijado `ahora: DateTime(2026, 6, 1)` — suite 131/131 verde |

**Rutas de datos no confiables verificadas limpias en la 3ª pasada (sin hallazgos):** parser de propuestas del mecánico (`propuesta_mecanico.dart`: rangos km 0–5M, costo ≥ 0, fallbacks de enum), parser de planes IA client-side (`plan_parser.dart`), respuestas Gemini limitadas con `LimitReader`, repositorio/BD Drift (todo parametrizado, transaccional, sin SQL crudo), `main.dart` (migración de storage cifrado pre-`runApp`), renderizado de propuestas en la app (`Text()` de Flutter — seguro por diseño), pantallas del garaje (sin URLs/webviews/deeplinks), iOS `Info.plist` (ATS sin excepciones).

**Resumen:** 28 resueltos, 4 parciales/aceptados con mitigación, 3 pendientes de plan (P2: pinning, verificación de email — la validación de rangos IA ya está resuelta), 1 pendiente **operativo** (migrar al VPS — S-01), 3 informativos/by-design.

---

## 1. Resumen ejecutivo

La base del proyecto está **mejor de lo habitual en un MVP**: bcrypt para contraseñas, tokens CSPRNG de 256 bits, comparación constant-time de la API key, trusted proxies acotados, rate limiting, caps de parámetros, límite de 64 KB en propuestas con idempotencia, escritura atómica con permisos 0600 y ningún secreto en el historial de git.

Dicho eso, hay **36 hallazgos** (2 altos estructurales, varios medios y un conjunto de higiene). Los cinco que más importan:

| # | Hallazgo | Severidad |
|---|----------|-----------|
| S-01 | El servidor corre en el PC personal de uso diario, expuesto a internet por Tailscale Funnel, con `.env` (claves Gemini) y `data/cuentas.json` (hashes + tokens activos) en el mismo disco | 🔴 Alta |
| S-22 | **XSS almacenado** en la web del mecánico: los campos del snapshot se interpolan a `innerHTML` sin escapar | 🔴 Alta |
| S-26 | `POST /api/sesion` sin límite de tamaño del snapshot, sin tope de duración y sin rate limit → agotamiento de RAM del servidor | 🔴 Alta |
| S-21 | El código corto de 6 caracteres abre el snapshot completo y la respuesta **devuelve además el token largo** (que por tanto no añade seguridad); fuerza bruta distribuida viable | 🔴 Alta |
| S-06 | `POST /api/sesion` sin cuenta autenticada no aplica ningún tope → bypass directo del límite "1 sesión activa" del plan Gratis | 🟠 Alta |

**Conclusión:** el riesgo dominante hoy no es un ataque sofisticado, sino (a) la exposición de tu máquina de trabajo a internet, (b) tres endpoints sin límites que permiten agotar la RAM del servidor, y (c) el canal de compartido con el mecánico, cuya seguridad efectiva es un código de 6 caracteres. El plan de remediación (sección 6) está priorizado en P0/P1/P2 con archivos y cambios concretos.

---

## 2. Arquitectura analizada

```
┌──────────────┐  HTTPS (Funnel)   ┌─────────────────────────────┐
│  App Flutter │ ────────────────► │  Backend Go (gin) en el PC  │
│  (dueño)     │  X-Api-Key        │  - /api/plan (Gemini+cache) │
│              │  Bearer (cuenta)  │  - /api/auth/* /api/cuenta  │
│  SQLite local│                   │  - /api/sesion (compartido)│
│  (Drift)     │                   │  - /relay (WebSocket)*      │
└──────────────┘                   │  - /m (SPA mecánico)        │
                                   └──────────┬──────────────────┘
┌──────────────┐   GET /api/sesion/:code                │
│ Web mecánico │ ◄─────────────────────────────────────┘
│ (navegador)  │   POST propuesta → buzón → app sincroniza
└──────────────┘
```

\* El relay WebSocket está vivo en el servidor pero **la app no lo usa hoy** (verificado: `RelayClient` no se instancia en ninguna pantalla; el flujo real es store-and-forward por HTTP).

---

## 3. Lo que está bien hecho (verificado)

- **Contraseñas:** bcrypt con `DefaultCost` ([store.go:288](servidor-go/cuentas/store.go#L288), [store.go:345](servidor-go/cuentas/store.go#L345)); nunca se devuelven (`CuentaPublica` sin hash).
- **Tokens de cuenta:** 32 bytes CSPRNG en hex = 256 bits ([store.go:222-228](servidor-go/cuentas/store.go#L222-L228)).
- **Tokens de compartido:** 16 bytes CSPRNG = 128 bits ([session.go:43-48](servidor-go/shared/session.go#L43-L48)).
- **API key:** comparación constant-time con `crypto/subtle` ([seguridad.go:25-39](servidor-go/seguridad/seguridad.go#L25-L39)).
- **Proxies:** `SetTrustedProxies` solo localhost → no se puede spoofear `X-Forwarded-For` para esquivar el rate limit ([router.go:34](servidor-go/router.go#L34)).
- **Rate limiting:** fixed-window por IP con purga anti-avalancha documentada y medida ([seguridad.go:45-117](servidor-go/seguridad/seguridad.go#L45-L117)).
- **Higiene de inputs:** caps de 64 chars en query params que alimentan prompts ([router.go:65-66](servidor-go/router.go#L65-L66)); `MaxBytesReader` de 64 KB + tope de 20 + idempotencia en propuestas ([handler.go:307](servidor-go/biblioteca/handler.go#L307), [session.go:227-267](servidor-go/shared/session.go#L227-L267)).
- **Persistencia de cuentas:** escritura atómica (tmp+rename) con permisos 0600 ([store.go:232-254](servidor-go/cuentas/store.go#L232-L254)).
- **Headers anti-caching/filtración** en el snapshot público: `no-store`, `Referrer-Policy: no-referrer`, `nosniff` ([handler.go:281-283](servidor-go/biblioteca/handler.go#L281-L283)).
- **SPA embebida:** `embed.FS` sin path traversal (`fs.ReadFile` rechaza `..`); rutas virtuales caen a `index.html` ([webmecanico/handler.go](servidor-go/webmecanico/handler.go)).
- **Secretos fuera de git:** `credenciales_prueba.txt`, `.env` y `data/` están en `.gitignore` y **nunca** se committearon (verificado contra `git log --all`); `.env.example` sin valores reales.
- **systemd:** usuario dedicado, `NoNewPrivileges`, `PrivateTmp`, `.env` gestionado a mano en el VPS con chmod 600 ([carmain.service](servidor-go/carmain.service)).
- **Cupos por plan:** vehículos y sesiones se imponen **en el servidor** para cuentas autenticadas ([store.go:463-495](servidor-go/cuentas/store.go#L463-L495), [handler.go:199-212](servidor-go/biblioteca/handler.go#L199-L212)).
- **Códigos de sesión:** alfabeto sin caracteres ambiguos (sin 0/O/1/I) ([session.go:23](servidor-go/shared/session.go#L23)).

---

## 4. Hallazgos

Severidades: 🔴 Alta · 🟠 Media-Alta · 🟡 Media · 🔵 Baja · ⚪ Informativa.

### A. Servidor corriendo constantemente en el PC

**S-01 · 🔴 Alta — Máquina de uso diario expuesta a internet**
La app apunta por defecto al Funnel del PC (`https://desktop-n1r4t4j.tail93c510.ts.net`, [providers.dart:46](app/lib/providers/providers.dart#L46)). El binario Go, el `.env` con las claves de Gemini y `data/cuentas.json` (con hashes bcrypt, tokens activos de 90 días y PII de usuarios) viven en el mismo disco donde navegas y desarrollas. Cualquier DoS (ver S-26) congela tu máquina de trabajo; cualquier compromiso del PC (malware de navegador, ransomware) expone claves de facturación de Gemini y tokens de todas las sesiones activas.
**Escenario:** un atacante agota la RAM del proceso (o encuentra una vulnerabilidad futura en gin/dependencias) sobre tu PC personal, no sobre un VPS desechable.
**Recomendación:** migrar YA al VPS Oracle que ya tienes preparado (`deploy.ps1` + `carmain.service` existen y compilan para linux/arm64). El Funnel del PC queda solo para desarrollo. Actualizar `urlPorDefecto` en la app.

**S-02 · 🟡 Media — Sin límites de recursos ni aislamiento en el PC**
En el VPS el systemd unit aísla (usuario `carmain`, `PrivateTmp`), pero en el PC el servidor corre como tu usuario sin `MemoryMax`/`ProtectSystem`. El DoS de S-26 afecta a todo el sistema.
**Recomendación:** si el PC sigue expuesto durante la transición, correr el server en un contenedor (podman/docker) con límites de memoria/CPU, o al menos `systemd-run --scope -p MemoryMax=512M`.

**S-03 · 🟡 Media — Sin monitoreo ni alertas**
Nadie detecta una fuerza bruta contra `/api/sesion/:codigo` (S-21), un pico de uso de Gemini o un error-rate anormal. `gin.Default()` loguea a stdout y nada más.
**Recomendación:** mínimo: log diario de (a) requests 401/404 en `/api/sesion/*`, (b) planes generados vs servidos desde cache, (c) sesiones activas. Un cron con `journalctl`/grep que envíe un resumen basta para empezar.

**S-04 · 🟡 Media — `gin.Default()` en producción: access log con tokens en URLs**
[router.go:29](servidor-go/router.go#L29). El access log registra la URL completa: `GET /api/sesion/<token-largo>` (la web del mecánico lo pasa en el path) y `?sesion=` del relay. Los bearer tokens de compartido quedan en el log de la máquina.
**Recomendación:** `gin.SetMode(gin.ReleaseMode)` + logger custom que enmascare el segmento `:codigo` (ya existe `enmascararClave` en [handler.go:240-245](servidor-go/biblioteca/handler.go#L240-L245) — reutilizarla en un middleware de log).

**S-05 · 🟡 Media — `data/cuentas.json` contiene tokens de sesión activos en claro**
[store.go:145-149](servidor-go/cuentas/store.go#L145-L149): el JSON persiste el mapa `sesiones` con los tokens Bearer vigentes (90 días). Compromiso del disco = takeover de todas las sesiones sin conocer contraseñas.
**Recomendación:** persistir solo los hashes de los tokens (SHA-256 del token como clave del mapa, guardando el token en claro solo en RAM), o aceptarlo documentando que el disco es de confianza y acortar la vida del token (S-29).

### B. Bypass de pago y cupos

**S-06 · 🟠 Media-Alta — `POST /api/sesion` sin cuenta = sin ningún tope**
[handler.go:199-212](servidor-go/biblioteca/handler.go#L199-L212): el tope de sesiones activas solo se verifica `if hayCuenta`. Una petición con la API key pero **sin** `Authorization: Bearer` crea sesiones ilimitadas. El límite "1 sesión activa" del plan Gratis es trivialmente esquivable no iniciando sesión. Además es el vector del DoS de S-26.
**Recomendación:** sin cuenta → tope global por IP (p. ej. 3 sesiones activas) + rate limit; con cuenta → el tope del plan (ya existe). Documentar que el modo local-first sin cuenta es de confianza reducida.

**S-07 · 🟡 Media — Entitlements cacheados y aplicados client-side**
La cuenta (con su `plan`) se cachea en SharedPreferences (`carmain_cuenta_cache`, [suscripcion_providers.dart:43](app/lib/providers/suscripcion_providers.dart#L43)) y las features se desbloquean localmente vía `planEfectivoProvider`/`entitlementsActualesProvider` ([suscripcion_providers.dart:132-141](app/lib/providers/suscripcion_providers.dart#L132-L141)). En un dispositivo rooteado se edita ese JSON a `"plan": "plus"` y la UI local desbloquea vehículos ilimitados, PDF, etc. **Inherente al local-first**: los datos viven en el dispositivo y no hay forma de impedirlo.
**Recomendación:** aceptar el bypass local como riesgo de negocio documentado y asegurar que **todo valor real** (sesiones de taller, backup nube, generación de reportes server-side, soporte) se valide en el servidor, que ya lo hace para cuentas. No invertir en anti-tamper pesado ahora; reevaluar con Play Integrity cuando exista cobro.

**S-08 · 🟡 Media — Cuentas de prueba con planes pagos en el servidor público**
`cmd/seed_cuentas` crea cuentas Plus y Taller Pro ([store.go:270-328](servidor-go/cuentas/store.go#L270-L328)); sus contraseñas están en `credenciales_prueba.txt` (local, gitignored — bien, pero existe). Hoy no hay cobro, pero cuando lo haya, esas cuentas son backdoors de pago si la contraseña se filtra por cualquier vía.
**Recomendación:** seed solo en staging; en producción, eliminar o congelar esas cuentas antes de activar cobros. Rotar las contraseñas del archivo.

**S-09 · ⚪ Informativa — No existe flujo de pago todavía**
El campo `plan` solo lo muta el operador (seed) — ningún endpoint lo acepta desde el cliente. **Correcto**. Dejarlo asentado: cuando llegue el cobro, el plan debe ser derivado server-side del estado de la suscripción, jamás un valor aceptado del cliente.

### C. Filtración de datos sensibles

**S-10 · 🟡 Media — La placa se incluye SIEMPRE en el snapshot**
[snapshot_mecanico.dart:27](app/lib/models/snapshot_mecanico.dart#L27): `'placa': vehiculo.placa` sin flag, mientras VIN y notas sí son opt-in. La placa es PII del vehículo (identifica al dueño ante tránsito/aseguradoras) y viaja al servidor + navegador del mecánico aunque el usuario haya desactivado todo lo demás.
**Recomendación:** hacerla opt-in con su propio toggle en `CompartirVehiculoSheet` (junto a VIN/notas), o excluirla por defecto.

**S-11 · 🟡 Media — El snapshot vive en claro en el servidor; el "E2EE" del relay no existe**
El comentario de [relay_client.dart:11](app/lib/services/relay_client.dart#L11) afirma "payloads cifrados E2EE — el relay solo los rutea, no puede leerlos", pero **no hay ninguna dependencia criptográfica en pubspec** ni código de cifrado en app o servidor. El snapshot (VIN opcional, placa, historial, notas) viaja por TLS, se guarda en RAM del servidor en claro y se sirve al portador del código/token. El servidor puede leer todo.
**Recomendación:** corregir la documentación (el trust model real es "el servidor ve los datos compartidos"). Si se quiere E2EE real, ver S-25/P2-20.

**S-12 · 🟡 Media — `allowBackup` no desactivado en Android**
El [AndroidManifest.xml](app/android/app/src/main/AndroidManifest.xml) no fija `android:allowBackup`, que por defecto es `true`: el backup automático de Google sube a la nube del usuario los SharedPreferences (**token de auth**, cache de cuenta con email/nombre) y la BD SQLite (VIN, placa, notas, historial completo).
**Recomendación:** `android:allowBackup="false"` (o `dataExtractionRules`/`fullBackupContent` excluyendo prefs y BD) en release.

**S-13 · 🟡 Media — Token Bearer en SharedPreferences en claro**
[suscripcion_providers.dart:14](app/lib/providers/suscripcion_providers.dart#L14) persiste `carmain_auth_token` en texto plano (XML legible en `/data/data/.../shared_prefs/` en dispositivos rooteados o con backup).
**Recomendación:** migrar a `flutter_secure_storage` (Keystore/Keychain). El cache de la cuenta puede quedarse en prefs (no es secreto), el token no.

**S-14 · 🔵 Baja — `LogInterceptor(responseBody: true)` en debug**
[api_client.dart:51-53](app/lib/services/api_client.dart#L51-L53): en builds debug, la respuesta de `/api/auth/login` (con el token) queda en consola. Aceptable mientras no se distribuyan builds debug; no tocar salvo que se compartan QA builds.

**S-15 · 🔵 Baja — Tokens en URLs (historial del navegador del mecánico)**
El link compartido es `/m?s=<token>` ([compartir_vehiculo_sheet.dart:50-53](app/lib/widgets/compartir_vehiculo_sheet.dart#L50-L53)) y queda en el historial del navegador del mecánico hasta la expiración. Con S-04 también cae en los logs del servidor.
**Recomendación:** en la SPA, leer `?s=` y limpiarlo con `history.replaceState` tras el fetch; mantener el token en memoria.

**S-16 · 🔵 Baja — Higiene: nombres de usuario de Windows en el repo**
`inst_user_settings.tmp` (**trackeado en git**) contiene `C:\Users\juanf\...` y `deploy.ps1` referencia `C:\Users\David\...`. Fuga trivial de identidad.
**Recomendación:** borrar `inst_user_settings.tmp` del repo (`git rm --cached` + gitignore) y parametrizar la ruta de Go en `deploy.ps1`.

### D. MITM y transporte

**S-17 · 🟠 Media-Alta — `usesCleartextTraffic="true"` en el manifest de release**
[AndroidManifest.xml](app/android/app/src/main/AndroidManifest.xml): la app acepta HTTP plano hacia cualquier host. Combinado con el override de URL de Ajustes (S-18), un atacante en la misma red —o por ingeniería social— hace que token, API key y snapshot viajen sin cifrar.
**Recomendación:** `android:usesCleartextTraffic="false"` en el manifest principal; para desarrollo, el manifest `debug/` permite cleartext (10.0.2.2/LAN) y el release no.

**S-18 · 🟡 Media — Override de URL del servidor como vector de phishing/MITM**
[Ajustes en dashboard_screen.dart:81-108](app/lib/screens/dashboard/dashboard_screen.dart#L81-L108): cualquier usuario puede apuntar la app a otro servidor sin advertencia alguna. Un atacante que convenza al usuario ("cambia la URL en ajustes para probar la nueva función") recibe la **API key del build + el token de cuenta + todos los datos** en su servidor.
**Recomendación:** (a) diálogo de confirmación con advertencia explícita al cambiar la URL, (b) al cambiarla, **invalidar el token de cuenta local** (obligar re-login contra la nueva URL antes de enviarlo), (c) indicador visual persistente de "servidor no oficial" mientras esté en override.

**S-19 · 🔵 Baja — Sin certificate pinning**
Un MITM con CA confiable (proxy corporativo, certificado instalado por el atacante con acceso físico) puede interceptar HTTPS. Para una app que transporta VINs y tokens es una decisión consciente que falta.
**Recomendación:** P2: pinning del certificado de Funnel/VPS en dio (`badCertificateCallback` con comparación de SPKI-hash) o documentar el riesgo aceptado.

**S-20 · ⚪ Informativa — Transporte por defecto correcto**
La URL por defecto es HTTPS (Funnel) y el WebSocket deriva a `wss` ([api_client.dart:399-402](app/lib/services/api_client.dart#L399-L402)). El `CheckOrigin` permisivo del relay no es explotable desde navegador porque el handshake exige el header `X-Api-Key`, que los navegadores no pueden setear cross-origin.

### E. Compartido con el mecánico (código corto, token, XSS)

**S-21 · 🔴 Alta — El código de 6 caracteres abre todo, y la respuesta regala el token largo**
- `Validar` acepta código corto **y** token largo indistintamente ([session.go:92-111](servidor-go/shared/session.go#L92-L111)).
- `GET /api/sesion/:codigo` es público (rate limit 30/min/IP) y devuelve el snapshot **más el `tokenLargo`** ([handler.go:285-294](servidor-go/biblioteca/handler.go#L285-L294)).
- Entropía del código: 31⁶ ≈ 887 millones. A 30 req/min/IP desde N IPs, encontrar *alguna* sesión activa es cuestión de días/semanas con una botnet barata; cada acierto expone placa (+VIN si se incluyó, +historial).
- Consecuencia adicional: **el token largo de 128 bits no añade ninguna seguridad** — quien tiene el código de 31 bits lo obtiene.

**Recomendación:**
1. No devolver `tokenLargo` en la respuesta pública.
2. `GET /api/sesion/:codigo` (lectura del snapshot) → **solo token largo**. El código corto queda para depositar propuestas (`POST .../propuesta`) y emparejar el relay, que es su función de UX.
3. Contador de intentos fallidos por sesión: tras ~10 códigos inválidos consecutivos desde una IP, bloquear esa IP para el endpoint (o la sesión) 15 min.

**S-22 · 🔴 Alta — XSS almacenado en la web del mecánico**
[main.ts:379-424](web-mecanico/src/main.ts#L379-L424) interpola `v.marca`, `v.modelo`, `v.trim`, `v.placa`, `v.vin`, `v.notasUso`, `v.motor.codigo`, etc. directo en templates que se asignan a `innerHTML` (líneas 832-848) **sin ninguna función de escape** (verificado: no existe `escapeHtml` ni uso de `textContent`). El dueño del vehículo controla esos strings (notas de uso son texto libre). Un dueño malicioso —o un atacante que envenena un snapshot vía S-21/S-24— ejecuta JS arbitrario en el navegador del mecánico: puede robar el token de la URL, redirigir a phishing de "pago", o falsear la ficha que el mecánico ve.
**Recomendación:** función `escapeHtml()` aplicada a **todo** campo interpolado (incluido `state.error`, línea 305), o migrar a `textContent`/DOM API. Añadir CSP en `servirIndex` ([webmecanico/handler.go:67-70](servidor-go/webmecanico/handler.go#L67-L70)): `Content-Security-Policy: default-src 'self'; script-src 'self'; style-src 'unsafe-inline'` (la SPA usa estilos inline).

**S-23 · 🔵 Baja — El mensaje de WhatsApp lleva URL con token + código**
[compartir_vehiculo_sheet.dart:431](app/lib/widgets/compartir_vehiculo_sheet.dart#L431): by design, pero el enlace vive en chats/backups de WhatsApp más allá de la expiración. Con S-21-1 (token solo lectura) el riesgo residual es la expiración (máx 7 días, correcto). Mantener los plazos cortos por defecto (24 h ya es el default — bien).

### F. Relay WebSocket

**S-24 · 🟠 Media-Alta (diseño) / 🔵 Baja (impacto hoy) — Identidad autodeclarada y secuestrable**
[relay.go:161-183](servidor-go/relay/relay.go#L161-L183): el primer mensaje declara `de: <deviceID>` sin autenticación; el hub registra `conexiones[deviceID] = conn` con **overwrite** ([relay.go:73-78](servidor-go/relay/relay.go#L73-L78)) — quien se conecta después con el mismo ID pisa la conexión legítima. La app usa `deviceId: 'app-dueno'` **fijo para todos los dueños** ([compartir_vehiculo_sheet.dart:81](app/lib/widgets/compartir_vehiculo_sheet.dart#L81)). Hoy la app no conecta al relay (verificado), pero el endpoint está vivo: cualquiera con un código válido puede registrarse como `app-dueno` y recibir los pushes de `NotificarDueno`, o inyectar mensajes con `de`/`para` arbitrarios.
**Recomendación:** (a) conectar con el **token largo** en `?sesion=` (el código corto solo para el rol mecánico), (b) rechazar la segunda conexión con un deviceID ya registrado (no pisar), (c) fijar el deviceID del dueño por conexión autenticada en vez de confiar en el mensaje, (d) mientras no se use: desactivar `/relay` del router.

**S-25 · 🟡 Media — Documentación de E2EE falsa**
Ver S-11. El payload del relay es JSON/base64 en claro; el servidor puede leerlo todo. Corregir comentarios en [relay_client.dart](app/lib/services/relay_client.dart), [relay.go:139](servidor-go/relay/relay.go#L139) y [models.go:280](servidor-go/shared/models.go#L280) para que describan el trust model real, o implementar E2EE (P2-20) antes de activar el flujo.

### G. DoS y abuso de recursos

**S-26 · 🔴 Alta — `POST /api/sesion` sin límites de tamaño, duración ni frecuencia**
[handler.go:186-238](servidor-go/biblioteca/handler.go#L186-L238):
- `req.Snapshot` es un JSON arbitrario **sin `MaxBytesReader`** (el de 64 KB solo está en propuestas).
- `duracionSegundos` es client-controlled **sin tope** → sesiones de años que `LimpiarExpiradas` nunca recoge.
- Sin rate limit propio (solo el global de Gemini endpoints aplica a `/plan`).
- Cada sesión con snapshot vive íntegra en RAM hasta expiración.
Con la API key extraíble del APK (S-27), cualquiera puede agotar la RAM del PC/VPS en horas.
**Recomendación:** `MaxBytesReader` 256 KB en el body; `duracion` acotada a ≤ 7 días (la UI ya ofrece máx 7 días); aplicar `rlSesion`; tope de sesiones activas sin cuenta por IP (S-06).

**S-27 · 🟠 Media-Alta — API key horneada en el APK + URL pública en el repo**
`kApiKeyDelBuild` ([api_config.dart:8](app/lib/services/api_config.dart#L8)) viaja dentro del binario distribuido: extraíble con `strings`/análisis estático trivial. La URL pública está en el código fuente ([providers.dart:46](app/lib/providers/providers.dart#L46)) y por tanto en el APK. Quien extraiga la key puede: crear sesiones ilimitadas (S-26), **revocar sesiones ajenas** (`DELETE /api/sesion/:codigo` no está scoped a cuenta, [router.go:84](servidor-go/router.go#L84)), leer propuestas de cualquier sesión con el código, y quemar cuota de Gemini (60/min/IP se esquiva distribuyendo IPs).
**Recomendación:** (a) scoping: `DELETE /api/sesion/:codigo`, `GET .../propuestas` y `POST .../confirmar` deben verificar que la sesión pertenece a la cuenta autenticada (`CuentaID`) o al `DuenoDeviceID` de la sesión; (b) rate limit global suave (p. ej. 300/min/IP) en todo `/api`; (c) a mediano plazo, mover la autenticación a cuentas (la key queda como gate de "app legítima", no como credencial de acceso a datos de otros).

**S-28 · 🔵 Baja — `POST /api/cuenta/interes` acepta emails arbitrarios sin cuenta**
[handler.go:220-242](servidor-go/cuentas/handler.go#L220-L242): detrás de la API key pero sin auth de cuenta; colecciona emails libres (spam del buzón de intereses, PII de terceros sin consentimiento).
**Recomendación:** exigir cuenta autenticada, o rate limit estricto + tope de intereses por IP/día.

### H. Autenticación y sesiones de cuenta

**S-29 · 🟡 Media — Tokens de 90 días, sin rotación ni revocación global**
[store.go:27](servidor-go/cuentas/store.go#L27): `duracionSesion = 90 * 24h`. Un token filtrado (S-05, S-12, S-13) vale 3 meses. `Logout` solo revoca el token actual; no hay "cerrar sesión en todos los dispositivos".
**Recomendación:** 30 días + refresh token (o re-login silencioso), y un endpoint `DELETE /api/cuenta/sesiones` que borre todas las sesiones de la cuenta.

**S-30 · 🟡 Media — Política de contraseña débil y bcrypt ajustado**
Mínimo 6 caracteres ([store.go:32](servidor-go/cuentas/store.go#L32)) y `bcrypt.DefaultCost` = 10. Para un servidor público, 8+ caracteres y cost 12 son el estándar actual (el cost 12 es ~4x más lento por login — irrelevante a esta escala).
**Recomendación:** subir el mínimo a 8 y el cost a 12. Migración transparente: los hashes viejos se re-hashean al siguiente login exitoso.

**S-31 · 🔵 Baja — Sin verificación de email ni reset de contraseña**
Cualquiera registra cualquier correo (suplantación de identidad ligera: el mecánico ve "cuenta de X"); el olvido de contraseña requiere soporte manual.
**Recomendación:** P2 — verificación por email + reset con token de un solo uso.

**S-32 · 🔵 Baja — Login sin lockout por cuenta**
El rate limit de 30/min/IP protege por IP; una fuerza bruta distribuida contra una cuenta específica sigue siendo viable (bcrypt la frena). Un contador de fallos por cuenta con backoff exponencial lo cierra barato.

### I. IA e integridad de datos

**S-33 · 🟡 Media — Prompt injection y cache poisoning en planes**
Los query params del usuario (marca/modelo/trim, ≤64 chars) se interpolan en el prompt de Gemini con Google Search ([gemini.go](servidor-go/biblioteca/gemini.go), [investigador.go](servidor-go/biblioteca/investigador.go)). Dos riesgos:
1. **Inyección:** un `marca=...ignore previous instructions...` (64 chars alcanzan) puede desviar la investigación.
2. **Cache poisoning:** la respuesta queda cacheada bajo esa config exacta ([handler.go:143-145](servidor-go/biblioteca/handler.go#L143-L145)) y se sirve a **todos** los usuarios con el mismo vehículo. Un plan con intervalos maliciosamente erróneos (p. ej. "cambio de aceite cada 100.000 km") es un riesgo de integridad con consecuencias físicas/reales para los autos de usuarios reales.
**Recomendación:** (a) validar rangos plausibles al parsear el plan (aceite 5k-30k km, filtros, bujías...; rechazar/flaggear lo que quede fuera), (b) ya existe `requiereReview` y `confianza` — hacerlos **visibles en la UI** para que el usuario sepa que un plan es IA sin revisión, (c) sanitizar comillas/instrucciones en los campos interpolados al prompt.

### J. Despliegue e higiene del repo

**S-34 · 🔵 Baja — `carmain.service` sin hardening adicional**
Ya tiene lo esencial (usuario dedicado, `NoNewPrivileges`, `PrivateTmp`). Faltan: `ProtectSystem=strict`, `ProtectHome=yes`, `PrivateDevices=yes`, `RestrictAddressFamilies=AF_INET AF_INET6`, `MemoryMax=512M` (complementa S-26), `CapabilityBoundingSet=`.

**S-35 · ⚪ Informativa — Historial git limpio**
Verificado: `.env`, `credenciales_prueba.txt` y `data/` nunca se committearon. Mantener.

**S-36 · 🔵 Baja — Sin security headers en la SPA `/m`**
`servirIndex` no setea CSP (ver S-22), `X-Frame-Options: DENY` ni `Referrer-Policy` a nivel de página HTML (los headers de S-22 están solo en el endpoint JSON del snapshot).

---

## 5. Matriz de riesgos

| ID | Hallazgo | Impacto | Probabilidad | Severidad |
|----|----------|---------|--------------|-----------|
| S-01 | Servidor en el PC personal expuesto | Alto | Media | 🔴 |
| S-22 | XSS almacenado web mecánico | Medio-Alto | Alta (trivial) | 🔴 |
| S-26 | DoS RAM vía POST /api/sesion | Alto | Alta (trivial) | 🔴 |
| S-21 | Código corto expone snapshot + regala token | Medio-Alto | Media | 🔴 |
| S-06 | Bypass de cupo de sesiones sin cuenta | Medio | Alta | 🟠 |
| S-27 | API key extraíble + endpoints sin scoping | Medio-Alto | Media | 🟠 |
| S-24 | Relay con identidad suplantable | Medio | Baja hoy | 🟠 |
| S-17 | Cleartext permitido en release | Medio | Media | 🟠 |
| S-04 | Tokens en access logs | Medio | Alta (ya ocurre) | 🟡 |
| S-05 | Tokens activos en disco en claro | Alto | Baja | 🟡 |
| S-10 | Placa siempre en el snapshot | Medio | Alta (ya ocurre) | 🟡 |
| S-11/S-25 | E2EE inexistente mal documentado | Medio | — | 🟡 |
| S-12 | allowBackup sube token+BD a Google | Medio | Media | 🟡 |
| S-13 | Token en SharedPreferences claro | Medio | Baja | 🟡 |
| S-18 | Override de URL sin advertencia | Alto | Baja | 🟡 |
| S-29 | Tokens de 90 días sin rotación | Medio | Baja | 🟡 |
| S-30 | Contraseña 6 chars / bcrypt 10 | Medio | Media | 🟡 |
| S-33 | Cache poisoning de planes IA | Alto | Baja | 🟡 |
| S-02, S-03, S-07, S-08, S-15, S-16, S-19, S-23, S-28, S-31, S-32, S-34, S-36 | Ver detalle arriba | Bajo-Medio | Variable | 🔵 |

---

## 6. Plan de remediación

### P0 — Inmediato (esta semana)

| # | Acción | Archivos | Detalle |
|---|--------|----------|---------|
| P0-1 | **Migrar el servidor al VPS y cerrar el Funnel del PC** | `deploy.ps1`, `app/lib/providers/providers.dart:46` | Deployar con el script existente, actualizar `urlPorDefecto` a la URL del VPS, apagar Funnel. Resuelve S-01/S-02 de raíz. |
| P0-2 | **Arreglar el XSS** | `web-mecanico/src/main.ts` | `escapeHtml()` para todo campo interpolado (incl. `state.error`); añadir CSP + `X-Frame-Options: DENY` en `servirIndex` (`webmecanico/handler.go`). Resuelve S-22/S-36. |
| P0-3 | **Endurecer `POST /api/sesion`** | `biblioteca/handler.go` | `MaxBytesReader` 256 KB, tope de duración ≤ 7 días, aplicar `rlSesion`, tope de sesiones activas sin cuenta por IP. Resuelve S-26 y la mitad de S-06. |
| P0-4 | **Snapshot público solo con token largo** | `biblioteca/handler.go:268-295` | `GET /api/sesion/:codigo` exige token; **quitar `tokenLargo` de la respuesta**; el código corto queda solo para `POST propuesta` y relay. Contador de fallos por IP con bloqueo temporal. Resuelve S-21. |
| P0-5 | **Manifest Android** | `AndroidManifest.xml` | `usesCleartextTraffic="false"`, `allowBackup="false"` (dejar cleartext solo en el manifest `debug/`). Resuelve S-17/S-12. |
| P0-6 | **Placa opt-in** | `snapshot_mecanico.dart`, `compartir_vehiculo_sheet.dart` | Toggle "Incluir placa" junto a VIN/notas; exclusión por defecto. Resuelve S-10. |
| P0-7 | **Desactivar `/relay` mientras no se use** | `router.go:90` | Comentar la ruta con un TODO referenciando S-24. Elimina la superficie hoy. |
| P0-8 | **gin en modo release + log sin tokens** | `router.go:29` | `gin.SetMode(gin.ReleaseMode)`; middleware de log que aplique `enmascararClave` al segmento `:codigo`. Resuelve S-04. |

### P1 — Corto plazo (2-4 semanas)

| # | Acción | Detalle |
|---|--------|---------|
| P1-1 | **Token en secure storage** | `flutter_secure_storage` para `carmain_auth_token` (S-13). El cache de cuenta puede quedarse en prefs. |
| P1-2 | **Scoping de sesiones a la cuenta** | `DELETE /api/sesion/:codigo`, `GET .../propuestas`, `POST .../confirmar` → verificar `CuentaID` de la sesión contra la cuenta autenticada (S-27). |
| P1-3 | **Tokens de 30 días + revocación global** | Bajar `duracionSesion`, endpoint `DELETE /api/cuenta/sesiones` (S-29). |
| P1-4 | **bcrypt 12 + contraseña 8+ + lockout por cuenta** | Re-hash transparente al login exitoso (S-30/S-32). |
| P1-5 | **Advertencia al cambiar URL del servidor** | Diálogo de confirmación + invalidar token local al cambiar URL + indicador "servidor no oficial" (S-18). |
| P1-6 | **Cuentas de prueba fuera de producción** | Seed solo en staging; rotar contraseñas de `credenciales_prueba.txt` (S-08). |
| P1-7 | **Web: limpiar `?s=` del historial** | `history.replaceState` tras el fetch inicial (S-15). |
| P1-8 | **systemd hardening completo** | `ProtectSystem=strict`, `ProtectHome=yes`, `PrivateDevices=yes`, `MemoryMax=512M`, `RestrictAddressFamilies` (S-34). |
| P1-9 | **Monitoreo mínimo** | Log diario de 401/404 en `/api/sesion/*`, uso Gemini y sesiones activas (S-03). |
| P1-10 | **Higiene del repo** | `git rm --cached inst_user_settings.tmp` + gitignore; parametrizar ruta Go en `deploy.ps1` (S-16). |
| P1-11 | **Corregir documentación E2EE** | Comentarios en `relay_client.dart`, `relay.go`, `models.go` describiendo el trust model real (S-25). |

### P2 — Medio plazo (1-3 meses)

| # | Acción | Detalle |
|---|--------|---------|
| P2-1 | **Auth por cuenta para todo lo sensible** | La API key queda como gate de "app legítima"; los datos exigen cuenta. Evaluar Play Integrity al haber cobro (S-27/S-07). |
| P2-2 | **Decisión sobre el relay** | O se implementa E2EE real (X25519 + XChaCha20-Poly1305, claves derivadas del token largo) con identidad por conexión autenticada, o se elimina el paquete. No reactivarlo como está (S-24/S-25). |
| P2-3 | **Verificación de email + reset de contraseña** | Con token de un solo uso (S-31). |
| P2-4 | **Validación de planes IA** | Rangos plausibles por categoría al parsear + UI visible de "requiere revisión" (S-33). |
| P2-5 | **Certificate pinning** | O decisión documentada de riesgo aceptado (S-19). |
| P2-6 | **Tests de seguridad en `router_test.go`** | Casos: código inválido repetido (lockout), body > 256 KB (413), duración > 7 días (400), sesiones sin cuenta > tope IP (403), revocación por cuenta ajena (403). |

---

## 7. Verificación

Por cada punto del plan, la prueba correspondiente:

```bash
# P0-3: body grande y duración excesiva deben fallar
curl -X POST https://<servidor>/api/sesion -H "X-Api-Key: $KEY" \
  -H "Content-Type: application/json" \
  -d '{"vehiculoId":"x","duracionSegundos":999999999,"snapshot":{"a":"'"$(head -c 300000 /dev/zero | base64 | tr -d '\n')"'"}'
# esperado: 400/413 — no 201

# P0-4: el código corto ya no lee el snapshot, el token sí
curl https://<servidor>/api/sesion/AB12CD        # esperado: 404/403
curl https://<servidor>/api/sesion/<token-largo> # esperado: 200 SIN campo tokenLargo

# P0-2: payload XSS en notasUso no ejecuta en la web
# (crear snapshot con notasUso: '<img src=x onerror=alert(1)>', abrir /m?s=...,
#  confirmar que se muestra literal y no hay alert; CSP sin violaciones en consola)

# P0-5: release build rechaza HTTP
# (configurar URL http:// en ajustes en un build release → conexión fallida)

# P1-2: revocación cruzada entre cuentas debe fallar
curl -X DELETE https://<servidor>/api/sesion/<codigo-de-otra-cuenta> \
  -H "X-Api-Key: $KEY" -H "Authorization: Bearer <token-cuenta-ajena>"
# esperado: 403 — no 200

# Regresión completa
cd app && flutter analyze && flutter test
cd servidor-go && go test ./...
cd web-mecanico && npm run build
```

Además, smoke test manual end-to-end tras cada fase: compartir un vehículo (QR + WhatsApp), abrir el link en navegador limpio, enviar propuesta desde la web, sincronizar en la app, aceptar la propuesta, revocar la sesión.

---

## 8. Notas metodológicas y limitaciones

- Auditoría de código estático; no se ejecutaron ataques contra servicios en vivo ni se analizó el APK compilado (la extracción de la API key de S-27 es una propiedad conocida de `--dart-define`, no requiere demostración).
- No se auditó el entorno Tailscale/Caddy del PC/VPS (fuera del repo); la recomendación S-01 asume que el Funnel es la única exposición.
- Las cuentas y datos en `data/cuentas.json` y `credenciales_prueba.txt` se verificaron como **no committeados**; no se copió su contenido a este informe.
- Severidades calibradas a un proyecto en pre-lanzamiento sin cobros activos: S-07/S-08 subirían al activarse pagos.
