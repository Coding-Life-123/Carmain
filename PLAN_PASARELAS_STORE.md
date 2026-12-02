# Plan: Pasarelas de pago para Google Play y App Store

> **Fecha:** 1 de diciembre de 2026 · **Estado:** ✅ IMPLEMENTADO (ver §11)
> **Contexto:** CarMain se publicará en Google Play y App Store. Hoy la app cobra suscripciones con Mercado Pago desde dentro de la app (flujo implementado en `planes_screen.dart` + `servidor-go/pagos/`). Este plan explica por qué eso **no es admisible** en las tiendas para compras in-app, y cómo integrar las pasarelas oficiales.

---

## 1. ¿Es necesario usar sus pasarelas? — Sí, para compras dentro de la app

**Google Play** ([política de pagos](https://support.google.com/googleplay/android-developer/answer/11284482)): toda app que venda productos digitales consumidos dentro de la app — las suscripciones CarMain Plus/Taller Pro lo son — **debe usar Google Play Billing**. La facturación alternativa ("user choice billing") existe solo en EEA, Australia, Brasil, Indonesia, Japón, Sudáfrica, Reino Unido y EE. UU. ([países del piloto](https://support.google.com/googleplay/android-developer/answer/12570971)) — **Colombia no está**.

**Apple App Store** ([guideline 3.1.1](https://developer.apple.com/app-store/review/guidelines/#3.1.1)): igual — contenido digital consumido en la app → **In-App Purchase obligatorio**. Los "external purchase link entitlements" existen solo para EE. UU. (tras Epic v. Apple), UE, Japón, Brasil, Corea — **Colombia no está**. Además, en mercados sin entitlement la app **ni siquiera puede enlazar o dirigir** a la compra externa: ni botones, ni "compra en nuestro sitio", ni CTAs en los metadatos.

**Consecuencia inmediata:** el botón "Suscribirme con Mercado Pago" que abre el navegador **haría que ambas tiendas rechacen la app**. El flujo MP debe salir de los builds de tienda (queda como canal web — ver §3).

**Lo que las tiendas sí dan a cambio:** recaudan y retienen impuestos por ti (simplifica DIAN para compras in-app), manejan reintentos de cobro, métodos de pago locales (PSE/Nequi/tarjetas vía la cuenta de Google/Apple), y el 15% de comisión con los programas de pequeño desarrollador (Google: <US$1M/año; Apple: Small Business Program <US$1M/año).

---

## 2. Estrategia recomendada: suscripción multi-proveedor

El servidor ya tiene la base perfecta de la fase Mercado Pago: `Suscripcion` en la cuenta, `planEfectivo()` derivado, guard de idempotencia, reconciliación diaria y webhooks firmados. La extensión es natural:

```
                    ┌─────────────────────────────────────────┐
  App Android ──────► Google Play Billing ──► RTDN (Pub/Sub) │
  App iOS ───────────► Apple IAP (StoreKit 2) ─► ASSN V2      │ ─► Suscripcion{Proveedor} ─► planEfectivo()
  Web (futuro) ──────► Mercado Pago (ya hecho) ─► webhook MP  │        (mismo modelo, sin cambios)
                    └─────────────────────────────────────────┘
```

**Regla de oro:** el estado de la suscripción en el servidor es la única verdad; cada pasarela solo produce eventos que lo actualizan. Tres adaptadores, un solo modelo de entitlements.

**Decisión de producto recomendada:** tienda nativa dentro de la app (Play Billing en Android, IAP en iOS) + Mercado Pago como canal web. Alternativa extrema (modelo Netflix: cero compra in-app, solo "iniciar sesión" y venta exclusivamente web) evita el 15% pero mata la conversión in-app y exige retirar TODO CTA de compra de la app — no recomendada para una app cuyo canal principal es la tienda.

---

## 3. Fase 0 · Hacer la app admisible (antes de tocar tiendas)

- `planes_screen.dart`: detectar plataforma (`Platform.isAndroid/isIOS`) → en móvil, **ocultar el flujo Mercado Pago** (botón, tarjeta de estado MP y cualquier mención a pago externo). El flujo MP queda para web/otros canales.
- Los precios pueden mostrarse (no es steering); lo prohibido es el enlace/CTA a pago externo.
- El endpoint MP del servidor se queda — no molesta a las tiendas (ellas no auditan tu backend) y sirve al canal web.

## 4. Fase 1 · Google Play Billing

### 4.1 Configuración (Play Console, manual)
1. Cuenta de desarrollador Google Play (US$25 única vez) + **perfil de pagos** (verificación de identidad/domicilio bancario en Colombia).
2. Crear **suscripciones** con los 4 productos (IDs idénticos a los de App Store para simplificar):
   - `carmain.plus.mensual` ($14.900 COP/mes), `carmain.plus.anual` ($119.000/año)
   - `carmain.taller.mensual` ($59.900/mes), `carmain.taller.anual` ($549.000/año)
   - En Play: cada suscripción tiene **base plans** (mensual/anual) + *offers* opcionales.
3. **RTDN**: crear tema Pub/Sub + suscripción push → Cloud Function que reenvía a `https://<servidor>/api/webhooks/googleplay` (bridge; el VPS no consume Pub/Sub directamente). Probar con el botón "enviar mensaje de prueba" de Play Console.

### 4.2 App (Flutter)
- Dependencia: [`in_app_purchase`](https://pub.dev/packages/in_app_purchase) (oficial, v3.3.1; Play Billing en Android, StoreKit 2 en iOS).
- Flujo en `planes_screen.dart` (rama Android):
  1. `InAppPurchase.instance.queryProductDetails({ids})` → mostrar precio **localizado por la tienda** (no hardcodear COP: la tienda muestra la moneda del usuario).
  2. Al comprar: `buyNonConsumable(purchaseParam)` con `applicationUserName: <cuentaID>` — llega al servidor como `obfuscatedExternalAccountId` (el RTDN no trae usuario, este es el enlace).
  3. Escuchar `purchaseStream`: en estado `purchased` → **enviar `serverVerificationData` (purchaseToken) al servidor** → el servidor verifica con la Play Developer API → solo entonces `completePurchase()` (3 días de plazo). **Nunca conceder el plan por lo que dice el cliente.**
  4. `restorePurchases()` (obligatorio en iOS; en Android silencioso).
- Manejar `pendingPurchase` (efecty/PSE pueden tardar) → "pago en proceso".

### 4.3 Servidor (Go)
- `pagos/googleplay.go` (nuevo): cliente de la [Play Developer API](https://developers.google.com/android-publisher/api-ref/rest/v1/purchases.subscriptionsv2/get) — `purchases.subscriptionsv2.get(packageName, token)` con cuenta de servicio (JSON de credenciales en `.env`, scope androidpublisher). Retorna estado, expiryTime, obfuscatedExternalAccountId, linkedPurchaseToken.
- `POST /api/cuenta/suscripcion/google/verificar` (auth cuenta): body `{purchaseToken, productoId}` → verificar contra la API → `ActivarSuscripcion(cuentaID, tokenID, expiryTime)` con `Proveedor: "google_play"`. Si `obfuscatedExternalAccountId` ≠ cuentaID → 403 (compra de otra cuenta).
- `POST /api/webhooks/googleplay` (público, desde la Cloud Function con token compartido): decodifica el RTDN → **"el RTDN es pista, la API es verdad"**: re-verificar con `subscriptionsv2.get` → aplicar estado:
  - `PURCHASED`/`RENEWED`/`RECOVERED`/`RESTARTED` → activa (extiende FechaFin al expiryTime real)
  - `IN_GRACE_PERIOD`/`ON_HOLD` → `past_due` (ya existe el estado y la gracia)
  - `CANCELED`/`EXPIRED`/`REVOKED` → cancelada/expirada
- Mapeo de producto → plan: tabla server-side `{productoId → plan+ciclo}` junto a `catalogo_precios.go`.

## 5. Fase 2 · Apple In-App Purchase

### 5.1 Configuración (App Store Connect, manual)
1. Cuenta Apple Developer (US$99/año) + acuerdos fiscales/bancarios Colombia.
2. Crear **Subscription Group** "CarMain" con 4 suscripciones auto-renovables (mismos IDs que Play). Duraciones 1 mes / 1 año.
3. Configurar **App Store Server Notifications V2**: URL `https://<servidor>/api/webhooks/appstore` + generar la **clave In-App Purchase** (.p8) para el App Store Server API.
4. Activar el **grace period** y **billing retry** en ASC (paralelo exacto de nuestro `past_due`).

### 5.2 App (Flutter)
- Mismo plugin `in_app_purchase`, rama iOS: `buyNonConsumable` → StoreKit 2 asigna `appAccountToken` (UUID) — **usar el cuentaID como appAccountToken** para enlazar la compra con la cuenta.
- En `purchaseStream` con estado purchased → enviar el **JWS firmado** (`serverVerificationData` en StoreKit 2) al servidor → `completePurchase`.
- **`restorePurchases()` obligatorio y visible** — Apple rechaza apps sin él.

### 5.3 Servidor (Go)
- `pagos/appstore.go` (nuevo): validar el **JWS** del StoreKit 2 (firma ES256, cadena x5c contra el Apple Root CA — no usar el endpoint legacy de receipts) y/o consultar el [App Store Server API](https://developer.apple.com/documentation/appstoreserverapi) por `originalTransactionId` (dedupe/anti-replay por `originalTransactionId`).
- `POST /api/cuenta/suscripcion/apple/verificar` (auth cuenta): body `{jws, productoId}` → validar firma → extraer `appAccountToken` (= cuentaID) → activar `Proveedor: "app_store"`.
- `POST /api/webhooks/appstore` (público): `signedPayload` JWS → validar cadena → procesar `notificationType`:
  - `SUBSCRIBED`/`DID_RENEW`/`GRACE_PERIOD` → activa / past_due
  - `DID_FAIL_TO_RENEW` → `past_due` (Apple reintenta sola)
  - `EXPIRED` → expirada · `REFUND`/`REVOKE` → cancelada (reembolso detectado)

## 6. Fase 3 · Unificación y UX

- `Suscripcion` gana `Proveedor string` ("mercadopago" | "google_play" | "app_store"); `planEfectivo()` **sin cambios** — ya es agnóstico del origen.
- `planes_screen.dart`: selector de flujo por plataforma; en tienda, el precio viene de `queryProductDetails` (localizado); "Restaurar compras" visible en iOS; la tarjeta de estado muestra el proveedor.
- **Cancelación**: las suscripciones de tienda **no se pueden cancelar programáticamente** desde el servidor (solo MP puede) — el botón "Cancelar" en tienda abre la pantalla de suscripciones del sistema (deep link: Play Store subscriptions / `showManageSubscriptions` en iOS) con instrucción. El webhook `CANCELED`/`EXPIRED` hace el resto.
- Renovación manual: no aplica en tienda (renovación automática nativa) — el botón "Ya pagué" solo existe en el flujo MP/web.
- Reconciliación diaria existente: extender para re-verificar suscripciones de tienda vencidas contra su API respectiva.

## 7. Comisiones e impuestos (resumen)

| Canal | Comisión | Impuestos |
|---|---|---|
| Google Play (<US$1M/año) | 15% | Google recauda/retiene por país |
| App Store (Small Business) | 15% | Apple recauda/retiene por país |
| Mercado Pago (web) | ~3-4% + IVA | Los facturamos nosotros (DIAN) |

## 8. Alternativa a evaluar: RevenueCat

[RevenueCat](https://www.revenuecat.com/) unifica Play Billing + IAP (+ web) tras un SDK y dashboard: webhooks a nuestro servidor, restore, experimentos de precios. **Pros:** elimina ~70% del trabajo de Fases 1-2 y el mantenimiento de los dos stacks de verificación. **Contras:** dependencia de terceros para el estado de pago, otra comisión sobre ingresos, y los datos de tus clientes pasan por su nube. Recomendación: para un solo desarrollador, evaluar seriamente; si se prefiere control total y cero dependencias, el plan anterior es viable y auto-contenido.

## 9. Testing

- **Play**: internal testing track + *license testers* (renovaciones aceleradas: mensual renueva en 5 min); probar renovación, cancelación, grace period y reembolso.
- **Apple**: entorno **sandbox** de ASC (tester@sandbox.com), renovaciones aceleradas (mensual = 5 min, 6 veces); luego TestFlight. Probar `DID_FAIL_TO_RENEW` con tarjeta de prueba rechazada.
- **Servidor**: tests Go con JWS/tokens falsos (patrón del servidor MP falso de `router_test.go`): verificación con cuentaID incorrecto → 403; RTDN/ASSN repetidos → sin doble activación (idempotencia ya existente); mapeo de todos los estados de tienda.

## 10. Orden y esfuerzo estimado

| Fase | Contenido | Esfuerzo |
|---|---|---|
| 0 | Gatear MP fuera de builds de tienda (admisibilidad) | ~2 h |
| 1 | Google Play Billing completo (app + verificación + RTDN) | 3-5 días |
| 2 | Apple IAP completo (app + JWS + ASSN V2) | 3-5 días |
| 3 | Unificación UX + reconciliación multi-proveedor | 1-2 días |
| — | Configuración de consolas (productos, bancos, acuerdos, testers) | 1-2 días de trámites (plazos de aprobación aparte) |

**Nota:** el trabajo de Mercado Pago ya hecho no se pierde — el modelo de suscripción del servidor (`Suscripcion`, `planEfectivo`, idempotencia, reconciliación, patrón de webhook firmado) es exactamente la base que reutilizan las dos tiendas; MP queda como canal web.

---

## Fuentes

- [Google Play — pagos y facturación alternativa (países del piloto)](https://support.google.com/googleplay/android-developer/answer/12570971)
- [Google Play — understanding user choice billing](https://support.google.com/googleplay/android-developer/answer/13821247?hl=en)
- [Apple — App Review Guidelines 3.1.1](https://developer.apple.com/app-store/review/guidelines/#3.1.1)
- [in_app_purchase (pub.dev)](https://pub.dev/packages/in_app_purchase)
- [Google — RTDN reference](https://developer.android.com/google/play/billing/rtdn-reference)
- [Apple — App Store Server API](https://developer.apple.com/documentation/appstoreserverapi)
- [Google Codelabs — Flutter IAP con verificación server-side](https://codelabs.developers.google.com/codelabs/flutter-in-app-purchases)

---

## 11. Estado de implementación (1-dic-2026)

Implementado con tests verdes (Go 7/7 paquetes, Flutter 149/149):

| Fase | Estado | Detalle |
|---|---|---|
| 0 · Gatear MP fuera de tienda | ✅ | `planes_screen.dart` detecta plataforma (`defaultTargetPlatform`): en Android/iOS el botón usa el flujo de tienda ("Suscribirme"); MP queda para canales fuera de tienda |
| 1 · Google Play Billing | ✅ | `pagos/googleplay.go`: OAuth2 con cuenta de servicio (JWT RS256, stdlib) + `purchases.subscriptionsv2.get` + RTDN. Endpoint `POST /api/cuenta/suscripcion/google/verificar` (valida `obfuscatedExternalAccountId` = cuentaID) + webhook `POST /api/webhooks/googleplay` (token de puente + "RTDN es pista, la API es verdad"). Estados: ACTIVE/CANCELED→activa, IN_GRACE_PERIOD/ON_HOLD→past_due, EXPIRED→expirada. Test: flujo completo contra API falsa (OAuth incluido) |
| 2 · Apple IAP | ✅ | `pagos/appstore.go`: validación JWS ES256 con cadena x5c contra **Apple Root CA G3 embebida** + OID de IAP en la hoja (sin endpoints legacy). Endpoint `POST /api/cuenta/suscripcion/apple/verificar` (valida `appAccountToken` = cuentaID) + webhook `POST /api/webhooks/appstore` (ASSN V2: SUBSCRIBED/DID_RENEW→activa, GRACE_PERIOD→past_due, EXPIRED→expirada, REFUND/REVOKE→cancelada). Tests con cadena de certificados generada por el test (la raíz real no se puede falsificar — ese es el punto) |
| 3 · Unificación | ✅ | `Suscripcion.Proveedor` (mercadopago/google_play/app_store) en servidor y app; `planEfectivo()` agnóstico del origen. Cancelación bifurcada: tienda → ajustes de la tienda (deep link), MP → endpoint. `in_app_purchase` en la app con `applicationUserName` = cuentaID (→ obfuscatedExternalAccountId / appAccountToken), precio localizado por la tienda, restore, pending (PSE/efecty) |
| — | Pendiente (manual) | Configurar productos en Play Console + ASC (IDs `carmain.{plus,taller}.{mensual,anual}`), cuenta de servicio, Pub/Sub + Cloud Function del RTDN, webhook ASSN V2, license testers / sandbox |

**Nota:** el flujo Mercado Pago queda operativo para el canal web (el servidor no distingue) — en builds de tienda la app simplemente no lo ofrece.
