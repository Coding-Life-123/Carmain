# Plan: Administración de Cuentas, Recuperación de Contraseña y Acceso Obligatorio con Cuenta

> **Fecha:** 4 de diciembre de 2026 · **Estado:** ✅ IMPLEMENTADO (Resend + OTP + AuthGate + Mi Cuenta + Admin sin límites)
> **Contexto:** Actualmente CarMain permite operar en `"Modo local (sin cuenta)"` al abrir la app y tampoco cuenta con flujo de recuperación de contraseña ni gestión de perfil/seguridad. Al habilitar la **interfaz Web PWA** ([PLAN_INTERFAZ_WEB.md](PLAN_INTERFAZ_WEB.md)), el uso sin cuenta se vuelve frágil (el navegador puede purgar IndexedDB, no hay identidad para backups/suscripciones y se complica el soporte multi-dispositivo). Además, un usuario que olvide su contraseña hoy no tiene forma de recuperar su cuenta.

---

## 1. Diagnóstico del estado actual

Tras revisar el código actual de `app/` y `servidor-go/`:

1. **Entrada sin cuenta habilitada por defecto:**
   - [main.dart](app/lib/main.dart#L210) renderiza `GarageShellScreen()` directamente sin comprobar si `cuentaActualProvider` y `authTokenProvider` tienen sesión.
   - [suscripcion_providers.dart](app/lib/providers/suscripcion_providers.dart#L71-L74) documenta y permite `cuenta == null` como modo local con tope Gratis.
   - [garaje_sidebar.dart](app/lib/screens/garage/garaje_sidebar.dart#L401) y [planes_screen.dart](app/lib/screens/planes/planes_screen.dart#L619) muestran estados de `"Sin cuenta"` / `"Modo local (sin cuenta)"`.
2. **Sin recuperación ni administración de contraseña:**
   - [cuentas/handler.go](servidor-go/cuentas/handler.go) y [router.go](servidor-go/router.go#L160-L185) solo exponen `POST /api/auth/registro`, `POST /api/auth/login`, `POST /api/auth/logout`, `GET /api/cuenta` y `DELETE /api/cuenta/sesiones`.
   - [cuenta_auth_sheet.dart](app/lib/screens/planes/cuenta_auth_sheet.dart) solo tiene pestañas de `Iniciar sesión` y `Crear cuenta`, sin `"¿Olvidaste tu contraseña?"`.
3. **Sin envío de correos configurado en el backend:**
   - [go.mod](servidor-go/go.mod) y [.env.example](servidor-go/.env.example) aún no incluyen configuración de correo saliente (SMTP o API HTTP transaccional).
4. **Sin gestión de perfil ni baja de cuenta:**
   - No existe pantalla `"Mi Cuenta"` para editar nombre, cambiar contraseña, verificar que el correo sea real ni eliminar cuenta (requisito obligatorio en Apple App Store 5.1.1(v) y Google Play cuando la app exige registro).

---

## 2. Objetivos del cambio

1. **Exigir cuenta autenticada desde el primer ingreso** (tanto en Web PWA como en Android/iOS nativo), eliminando el modo anónimo `"sin cuenta"`.
2. **Recuperación de contraseña segura** con código OTP de 6 dígitos por correo electrónico, protección contra enumeración de cuentas y revocación de sesiones previas al restablecer.
3. **Administración integral de cuenta ("Mi Cuenta"):** editar nombre, verificación de correo, cambio de contraseña autenticado, cierre de sesiones en todos los dispositivos y eliminación de cuenta.
4. **Higiene multi-cuenta y de sesión en Web/móvil:** evitar mezcla de vehículos locales entre cuentas distintas, manejar sesiones `401` expiradas y limpiar datos locales en navegador al cerrar sesión.

---

## 3. Bloqueo de uso sin cuenta (`AuthGate` y migración)

### 3.1. Gate de autenticación en [main.dart](app/lib/main.dart)
Reemplazar `home: const GarageShellScreen()` por un `AuthGate` (`ConsumerWidget`):
- Lee `cuentaActualProvider` y `authTokenProvider`.
- **Con sesión válida (`cuenta != null && token != null`):** muestra `GarageShellScreen()`.
- **Sin sesión (`cuenta == null || token == null`):** muestra una pantalla completa de bienvenida/acceso (`BienvenidaAuthScreen`), reutilizando la lógica de [cuenta_auth_sheet.dart](app/lib/screens/planes/cuenta_auth_sheet.dart) con acceso directo a:
  - **Iniciar sesión**
  - **Crear cuenta gratis**
  - **¿Olvidaste tu contraseña?**
  - **Ver planes y beneficios** (consume `GET /api/planes`, ya público bajo `X-Api-Key`).

### 3.2. Qué pasa al expirar o revocarse la sesión (`401 AUTH_REQUIRED`)
- Si al abrir la app `cuentaActualProvider.notifier.refrescar()` (o cualquier endpoint autenticado vía interceptor Dio en [api_client.dart](app/lib/services/api_client.dart)) responde `401`:
  - Limpiar `authTokenProvider` y `cuentaActualProvider`.
  - `AuthGate` redirige automáticamente a `BienvenidaAuthScreen` mostrando un aviso claro (`"Tu sesión expiró o fue cerrada. Inicia sesión nuevamente."`).

### 3.3. Migración segura para instalaciones Android ya existentes
Un usuario que ya tuviera vehículos guardados en su teléfono antes de esta actualización no debe perderlos al iniciar sesión:
1. Al completar login o registro por primera vez tras la actualización, verificar si hay vehículos en la DB local con `propietarioId == 'local'` (o de una instalación previa sin `ultimoCuentaId`):
   - **Si coinciden con la cuenta nueva o no había cuenta previa:** reclamar esos vehículos asignándoles `propietarioId = cuenta.id` y registrarlos en el servidor (`POST /api/cuenta/vehiculos`), respetando el tope del plan.
   - **Si entra una cuenta diferente a `ultimoCuentaId` guardada en el dispositivo:** limpiar el almacenamiento local antes de cargar la nueva cuenta (y si tiene `backupNube`, restaurar automáticamente desde `GET /api/cuenta/backup`).

### 3.4. Limpieza al cerrar sesión (crítico en Web)
- **En Web (`kIsWeb`):** antes de cerrar sesión manualmente, verificar si tiene cambios sin respaldo en nube (especialmente en `gratis`, que no tiene `backupNube`) y ofrecer exportar `.json`; al confirmar cierre de sesión, vaciar las tablas locales de Drift (`WasmDatabase`) y limpiar `ultimoCuentaId` para no exponer datos en navegadores compartidos.
- **Limpieza de UI/estado:** retirar textos y ramas de `"Modo local (sin cuenta)"` / `"Sin cuenta"` en [planes_screen.dart](app/lib/screens/planes/planes_screen.dart) y [garaje_sidebar.dart](app/lib/screens/garage/garaje_sidebar.dart).
- **Backend ([router.go](servidor-go/router.go)):** cambiar `POST /api/cuenta/interes` de `MiddlewareOpcional()` a `MiddlewareRequerido()` para que todo endpoint de usuario opere con cuenta autenticada.

---

## 4. Recuperación de contraseña (`"Olvidaste tu contraseña"`)

### 4.1. Por qué código OTP de 6 dígitos por correo
Un código numérico de 6 dígitos con vigencia de 15 minutos funciona idéntico en **Android**, **iOS** y **Web PWA** sin depender de configurar *Deep Links / Universal Links* por plataforma ni romper el estado del formulario al cambiar de aplicación para revisar el correo.

### 4.2. Modelo en [servidor-go/cuentas/store.go](servidor-go/cuentas/store.go)
Agregar al estado persistido (`archivoEstado` en `cuentas.json`):
```go
type TokenVerificacionEmail struct {
    CuentaID         string    `json:"cuentaId"`
    Email            string    `json:"email"`
    Proposito        string    `json:"proposito"` // "reset_password" | "verify_email"
    CodigoHash       string    `json:"codigoHash"` // SHA-256 del código (+ pepper opcional)
    ExpiraEn         time.Time `json:"expiraEn"`
    IntentosFallidos int       `json:"intentosFallidos"`
    CreadoEn         time.Time `json:"creadoEn"`
}
```
Reglas de seguridad en `Store`:
- Generación criptográfica con `crypto/rand` (`000000`–`999999` con zero-padding).
- Guardar únicamente el **hash SHA-256** (nunca el código en claro en disco ni en logs de producción).
- **Expiración:** 15 minutos.
- **Límite de intentos:** máximo **5 intentos fallidos** por código; al quinto fallo se invalida el token y debe solicitarse uno nuevo.
- **Cooldown de reenvío:** mínimo **60 segundos** entre emisiones para el mismo `(email, proposito)`.
- Limpieza automática en `purgarSesionesExpiradasLocked`.

### 4.3. Nuevos endpoints de recuperación ([router.go](servidor-go/router.go) + [cuentas/handler.go](servidor-go/cuentas/handler.go))
Protegidos por `APIKeyMiddleware` + un rate limiter estricto dedicado (`rlRecuperacion`: ej. 5 req / 15 min por IP):

1. **`POST /api/auth/recuperar/solicitar`**
   - Body: `{ "email": "usuario@ejemplo.com" }`
   - Respuesta **siempre** `200 OK`:
     `{ "ok": true, "mensaje": "Si el correo está registrado, enviaremos un código de recuperación." }`
     *(Anti-enumeración: no revela si el correo existe ni falla distinto si no está registrado).*
   - Si la cuenta existe y superó el cooldown de 60 s: genera código, lo persiste hasheado y dispara el envío de correo en goroutine con contexto acotado (10 s) y log de auditoría sin incluir el código ni el correo completo en claro si no hace falta.

2. **`POST /api/auth/recuperar/confirmar`**
   - Body: `{ "email": "...", "codigo": "123456", "nuevaPassword": "..." }`
   - Valida formato de email, código de 6 dígitos (`subtle.ConstantTimeCompare` sobre los hashes) y política de contraseña (`validarPassword`).
   - En éxito:
     - Actualiza `PasswordHash` con `bcrypt` (`bcryptCost`).
     - Limpia bloqueo temporal de login en memoria (`delete(s.fallosLogin, emailNorm)`).
     - Elimina el código OTP usado.
     - **Revoca todas las sesiones Bearer activas** de la cuenta (`RevocarTodasSesiones`) y cierra sesiones activas de taller si corresponde (`OnCerrarSesiones`), exigiendo volver a iniciar sesión con la contraseña nueva (o emitiendo un único token nuevo para la sesión actual tras revocar todas las anteriores).
   - En fallo: incrementa `IntentosFallidos` y devuelve `400/401` genérico (`"Código inválido o expirado"`).

### 4.4. Servicio de envío de correos (`servidor-go/cuentas/mailer.go`)
Definir una interfaz `Mailer` desacoplada para no atar `cuentas` a un proveedor único:
- **Proveedor HTTP (recomendado en producción): Resend (`RESEND_API_KEY`)**: funciona sobre HTTPS (puerto 443) sin bloqueos de puertos SMTP 25/587 y con alta entregabilidad.
- **Fallback SMTP (`SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`, `SMTP_PASS`, `SMTP_FROM`)**: para servidores propios o proveedores SMTP clásicos.
- **Modo desarrollo (`ALLOW_DEV_MAILER=true` o tests):** `DevMailer` imprime el código únicamente cuando `GIN_MODE != release` / dev explícito, o lo captura en memoria durante `go test`.
- Documentar las variables en [servidor-go/.env.example](servidor-go/.env.example).

### 4.5. Flujo UI en Flutter
En `BienvenidaAuthScreen` / [cuenta_auth_sheet.dart](app/lib/screens/planes/cuenta_auth_sheet.dart):
- En el modo **Iniciar sesión**, añadir enlace `"¿Olvidaste tu contraseña?"`.
- Paso 1 (`RecuperarPasswordSheet`): ingresar correo → llamar `POST /api/auth/recuperar/solicitar`.
- Paso 2 (misma hoja, sin perder estado): ingresar código de 6 dígitos (con botón de reenvío habilitado tras 60 s) + nueva contraseña + confirmación → llamar `POST /api/auth/recuperar/confirmar` y regresar al login con el correo prellenado (o sesión iniciada).

---

## 5. Administración de cuenta (`CuentaScreen` — "Mi Cuenta")

Crear una pantalla dedicada [cuenta_screen.dart](app/lib/screens/cuenta/cuenta_screen.dart) accesible desde el footer de [garaje_sidebar.dart](app/lib/screens/garage/garaje_sidebar.dart) y desde la tarjeta superior de [planes_screen.dart](app/lib/screens/planes/planes_screen.dart):

### 5.1. Secciones de "Mi Cuenta"
1. **Perfil y verificación de correo:**
   - Mostrar avatar/iniciales, correo y estado de verificación (`Verificado` / `Pendiente de verificar`).
   - Editar **nombre** (`PATCH /api/cuenta` con `{ "nombre": "..." }`).
   - Botón `"Verificar correo"` si `emailVerificado == false`:
     - `POST /api/auth/verificacion/enviar` (autenticado) → envía OTP de 6 dígitos al correo de la cuenta.
     - `POST /api/auth/verificacion/confirmar` (`{ "codigo": "..." }`) → marca `emailVerificado = true`.
     - *(Esto evita que alguien cree su cuenta con un correo mal escrito y luego descubra que no puede recuperar su contraseña).*
2. **Seguridad y sesiones:**
   - **Cambiar contraseña** (`POST /api/cuenta/password`): pide contraseña actual + nueva contraseña + confirmación; valida bcrypt de la actual, actualiza hash, revoca otros tokens Bearer dejando activa solo la sesión actual (o generando token nuevo).
   - **Cerrar sesión en otros dispositivos:** invoca `DELETE /api/cuenta/sesiones` (ya implementado en backend y `ApiClient`), muestra cuántos tokens y sesiones de taller se revocaron y desloguea el dispositivo actual (o conserva solo el actual si se agrega un flag).
   - **Cerrar sesión en este dispositivo:** llama `POST /api/auth/logout`, limpia tokens y maneja la limpieza local en Web.
3. **Plan y respaldos:**
   - Resumen del plan actual, cupo de vehículos (`usados / máximo`) y consultas IA del mes (`consultasIaMes / tope`), con enlace a [PlanesScreen](app/lib/screens/planes/planes_screen.dart).
   - Acceso rápido a **Respaldar en nube** (si `backupNube`) o **Exportar JSON local**.
4. **Zona de peligro — Eliminar cuenta (`DELETE /api/cuenta`):**
   - Exige confirmar contraseña actual (`{ "password": "..." }`) y doble confirmación modal.
   - Si tiene una suscripción activa en Google Play / App Store, advierte explícitamente que debe cancelarla en su tienda para evitar cobros futuros de la tienda; si es Mercado Pago, intenta cancelar o exige cancelarla antes.
   - En backend: borra backup en la nube (`BackupStore`), revoca sesiones de taller y tokens Bearer, elimina cuenta del índice `porEmail` y `cuentas`, y persiste atómicamente.
   - En frontend: limpia DB local, token seguro y caché, regresando a `BienvenidaAuthScreen`.

---

## 6. Resumen de archivos a crear / modificar

| Área | Archivo | Cambio |
| --- | --- | --- |
| **Backend Cuentas** | [servidor-go/cuentas/store.go](servidor-go/cuentas/store.go) | `EmailVerificado`, `TokensVerificacion` (OTP hasheado, TTL 15 min, máx 5 intentos, cooldown 60 s), `CambiarPassword`, `SolicitarResetPassword`, `ConfirmarResetPassword`, `ActualizarNombre`, `EliminarCuenta`. |
| **Backend Mailer** | `servidor-go/cuentas/mailer.go` (nuevo) | Interfaz `Mailer` + driver Resend HTTP, SMTP y `DevMailer` para desarrollo/tests. |
| **Backend HTTP** | [servidor-go/cuentas/handler.go](servidor-go/cuentas/handler.go) & [router.go](servidor-go/router.go) | Endpoints `/api/auth/recuperar/*`, `/api/auth/verificacion/*`, `PATCH /api/cuenta`, `POST /api/cuenta/password`, `DELETE /api/cuenta`; `rlRecuperacion`; `MiddlewareRequerido()` en `/api/cuenta/interes`. |
| **Backend Config** | [servidor-go/.env.example](servidor-go/.env.example) | Variables `RESEND_API_KEY` / `SMTP_*` / `MAIL_FROM`. |
| **App Auth Gate** | [app/lib/main.dart](app/lib/main.dart) & `app/lib/screens/cuenta/bienvenida_auth_screen.dart` (nuevo) | Bloquear uso sin cuenta; pantalla inicial de login/registro + migración única de vehículos locales previos + manejo global de `401`. |
| **App Recuperación** | [app/lib/screens/planes/cuenta_auth_sheet.dart](app/lib/screens/planes/cuenta_auth_sheet.dart) & `recuperar_password_sheet.dart` (nuevo) | Flujo `"¿Olvidaste tu contraseña?"` en 2 pasos (solicitar correo → código 6 dígitos + nueva contraseña). |
| **App Mi Cuenta** | `app/lib/screens/cuenta/cuenta_screen.dart` (nuevo) & [garaje_sidebar.dart](app/lib/screens/garage/garaje_sidebar.dart) | Pantalla de administración (nombre, verificación de email, cambiar contraseña, sesiones, cerrar sesión, eliminar cuenta). |
| **App Cliente/Estado** | [app/lib/services/api_client.dart](app/lib/services/api_client.dart), [plan_suscripcion.dart](app/lib/models/plan_suscripcion.dart) & [suscripcion_providers.dart](app/lib/providers/suscripcion_providers.dart) | Métodos para recuperar/cambiar clave, perfil, verificación y baja; `ultimoCuentaId` y limpieza multi-cuenta / cierre en Web. |
| **Tests** | `servidor-go/cuentas/store_test.go`, `router_test.go`, `app/test/widget_test.dart`, `app/test/planes_suscripcion_test.dart` | Pruebas de OTP (expiración, 5 intentos, cooldown, anti-enumeración, revocación de tokens), `AuthGate` y migración local. |

---

## 7. Orden de implementación recomendado

1. **Fase 1 — Mailer + Recuperación de contraseña (`servidor-go`):** implementar `Mailer`, OTP en `Store`, endpoints `/api/auth/recuperar/*` y sus pruebas en Go.
2. **Fase 2 — Gestión de cuenta en backend (`servidor-go`):** `EmailVerificado`, `PATCH /api/cuenta`, `POST /api/cuenta/password`, `/api/auth/verificacion/*` y `DELETE /api/cuenta`.
3. **Fase 3 — Acceso obligatorio con cuenta (`app/`):** `AuthGate`, `BienvenidaAuthScreen`, flujo `"¿Olvidaste tu contraseña?"`, migración de vehículos `'local'` y limpieza al expirar sesión (`401`) o cerrar sesión en Web.
4. **Fase 4 — Pantalla `"Mi Cuenta"` y verificación integral:** integrar `CuentaScreen` en sidebar/planes, actualizar tests (`widget_test.dart`), recompilar Web + APK y validar en navegador y teléfono.
