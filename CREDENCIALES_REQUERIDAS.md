# Mini-Informe: Cuentas y Credenciales Necesarias para CarMain (Producción Completa)

> **Estado actual en `servidor-go/.env`:** Ya tienes configuradas `API_KEY`, `API_KEY1..API_KEY4` / `GEMINI_API_KEY`, `GEMINI_MODEL`, `PORT`, `BIND_ADDR`, `CUENTAS_DB_PATH` y `DATABASE_URL`.  
> Este documento enumera todas las cuentas externas, claves y variables faltantes para activar **100%** de las funciones de la app (correos, cobros Web, Google Play, Apple App Store, VPS y administración).

---

## 1. Envío de correos (Resend) — Recuperación de contraseña y verificación
*Indispensable para que funcionen `"¿Olvidaste tu contraseña?"` y la verificación de correo en `"Mi Cuenta"`.*

- **Dónde crearla:** [resend.com](https://resend.com) → **API Keys** + **Domains** (agregar registros DNS SPF/DKIM de tu dominio).
- **Variables en `servidor-go/.env`:**
  ```env
  RESEND_API_KEY=re_xxxxxxxxxxxxxxxxxxxxxxxxx
  MAIL_FROM=CarMain <no-reply@tudominio.com>
  ALLOW_DEV_MAILER=false
  ```
- **Nota para pruebas rápidas sin dominio:** puedes dejar `MAIL_FROM=CarMain <onboarding@resend.dev>`, pero Resend restringe el envío gratuito únicamente al mismo correo dueño de tu cuenta en Resend.

---

## 2. Mercado Pago Suscripciones — Cobros en la app Web (PWA)
*Usado por `PlanesScreen` cuando la app corre en navegador (incluyendo Safari en iPhone).*

- **Dónde crearla:** [mercadopago.com.co/developers/panel/app](https://www.mercadopago.com.co/developers/panel/app) → Crear aplicación → Configurar Webhook (`Tus integraciones > Webhooks`) apuntando a:
  `https://<tu-dominio>/api/webhooks/mercadopago`
  (tópicos: `subscription_preapproval` y `subscription_authorized_payment`).
- **Variables en `servidor-go/.env`:**
  ```env
  MP_ACCESS_TOKEN=APP_USR-xxxxxxxx...   # En pruebas sandbox empieza por TEST-
  MP_WEBHOOK_SECRET=xxxxxxxxxxxxxxxx    # Clave secreta de Webhooks (distinta al Access Token)
  PUBLIC_BASE_URL=https://api.tudominio.com
  ```

---

## 3. Google Play Billing + Firma Android Release
*Obligatorio por políticas de Google para vender suscripciones dentro de la app Android publicada en Play Store.*

- **Cuenta requerida:** **Google Play Console** (pago único de \$25 USD).
- **Productos a crear en Play Console (Suscripciones):**
  - `carmain.basico.mensual` / `carmain.basico.anual`
  - `carmain.plus.mensual` / `carmain.plus.anual`
  - `carmain.taller.mensual` / `carmain.taller.anual`
- **Credenciales y puente RTDN:**
  1. Cuenta de servicio en Google Cloud con permiso en **Google Play Android Developer API** (invitada en Play Console → *Usuarios y permisos*).
  2. Tema **Cloud Pub/Sub** para RTDN + **Cloud Function** puente que reenvíe las notificaciones por HTTPS a `https://<tu-dominio>/api/webhooks/googleplay` con el header `X-Bridge-Token`.
- **Variables en `servidor-go/.env`:**
  ```env
  GOOGLEPLAY_SERVICE_ACCOUNT={"type":"service_account",...}
  GOOGLEPLAY_PACKAGE_NAME=com.carmain.car_main
  GOOGLEPLAY_BRIDGE_TOKEN=<secreto-aleatorio-openssl-rand-hex-32>
  ```
- **Firma de publicación Android (`app/android/`):**
  - Generar tu propio Keystore `.jks` (`keytool -genkey ...`) y configurar `key.properties` para reemplazar `signingConfigs.getByName("debug")` en [build.gradle.kts](app/android/app/build.gradle.kts#L33).

---

## 4. Apple App Store (In-App Purchase) — Solo al publicar app nativa iOS
*Para iOS nativo (la Web PWA en Safari iOS usa Mercado Pago y no requiere Apple).*

- **Cuenta requerida:** **Apple Developer Program** (\$99 USD/año) + equipo con macOS/Xcode para compilar y subir builds.
- **Configuración en App Store Connect:**
  - Crear los mismos 6 IDs de producto (`carmain.basico.*`, `carmain.plus.*`, `carmain.taller.*`).
  - Configurar **App Store Server Notifications V2** hacia:
    `https://<tu-dominio>/api/webhooks/appstore`
  - *(No requiere variables en `.env`: el servidor valida con la raíz Apple Root CA G3 embebida, previo fix P0 de firma `ES256` en [appstore.go](servidor-go/pagos/appstore.go#L148-L151)).*

---

## 5. Infraestructura de Producción, IA y Cuenta Admin

- **Hosting / VPS + Dominio HTTPS:**
  - Un VPS Linux (ej. Oracle Cloud Always Free, DigitalOcean, Hetzner, etc.) + dominio propio + reverse proxy con TLS (Caddy o Nginx) y [carmain.service](servidor-go/carmain.service).
  - Actualizar `urlPorDefecto` en [providers.dart](app/lib/providers/providers.dart#L49) con la URL definitiva del VPS y recompilar Web/APK.
- **Base de datos PostgreSQL + Backups:**
  - Instancia PostgreSQL real para `DATABASE_URL` (caché persistente de planes IA entre reinicios) y respaldo periódico de `CUENTAS_DB_PATH` + `CARMAIN_BACKUP_DIR`.
- **Google Gemini (IA):**
  - Ya tienes 4 claves cargadas (`API_KEY1..4`) + `GEMINI_API_KEY`; solo verifica en Google AI Studio / Google Cloud que tengan facturación/cuota suficiente para tráfico de producción.
- **Cuentas Admin sin límites:**
  - Puedes agregar correos separados por coma en `.env` (por ejemplo tu correo personal) para darles privilegios ilimitados de prueba sin tocar la BD:
    ```env
    ADMIN_EMAILS=admin@carmain.app,tu_correo@ejemplo.com
    ```
