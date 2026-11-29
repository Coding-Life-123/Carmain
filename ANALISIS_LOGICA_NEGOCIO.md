# CarMain — Análisis de Lógica de Negocio y Mejoras Propuestas

> **Fecha:** 29 de noviembre de 2026 · **Implementación:** 29-11-2026
> **Alcance:** análisis funcional completo de la app (`app/`), web del mecánico (`web-mecanico/`) y backend (`servidor-go/`), enfocado en lógica de negocio, no en seguridad (ver [AUDITORIA_SEGURIDAD.md](AUDITORIA_SEGURIDAD.md)).
> **Método:** lectura del código real — motor de estados, analítica, flujos de planes/registros/propuestas, monetización. Cada afirmación cita archivo.

---

## 0. Estado de implementación (29-11-2026)

Primera tanda implementada con tests verdes (131/131 Flutter, `go build` OK):

| Mejora | Estado | Dónde |
|---|---|---|
| M-1 · Notificaciones | ✅ Implementada | `notificaciones_service.dart` + `notificaciones_providers.dart` + bootstrap en `main.dart` + manifest (permisos + receivers). Vencidos (canal crítico), urgentes, odómetro >45 días, próximo vencimiento programado por vehículo (dispara con app cerrada, re-programable) y obligaciones legales |
| M-2 · Export/Import (fase 1 local) | ✅ Implementada | `backup_service.dart` (JSON por vehículo o garaje completo, upsert en import) + UI: "Exportar backup" en el menú del vehículo, "Exportar/Importar" en el pie del garaje. **Pendiente fase nube (Plus)** |
| M-3 · Evidencia en registros | ✅ Implementada | Fotos de factura/orden en `registrar_mantenimiento_screen.dart` → Nivel 2 del Pasaporte alcanzable (el getter `nivelVerificacion` ya derivaba de `evidencia`) |
| M-4 · `requiereReview` visible | ✅ Implementada | Campo en `PlanMantenimiento` + parser + `api_client` + persistencia + banner rojo en `detalle_plan_tab` |
| M-5 · SOAT/RTM/Rodamiento | ✅ Implementada | Tabla `Obligaciones` (schema v7) + CRUD en repositorio + sección en Resumen con alta/edición/borrado + notificaciones a 30 días y al vencer |
| M-6 · Editar intervalos | ✅ Implementada | `FuentePlan.usuario` + diálogo por ítem en `detalle_plan_tab` (km/meses/severo con validación de rangos) |
| M-10 · Analítica Plus | ✅ Implementada | costo/km con span de odómetro (`lecturasProvider`) + comparación % vs segmento en Resumen (solo con datos reales) |
| M-13 · Archivar vehículo | ✅ Implementada | Columna `archivado` (schema v7) + menú Archivar/Desarchivar + badge en el garaje + ordenados al fondo. El historial se conserva |
| M-15 · Multi-moneda | ✅ Implementada | Solo registros COP suman a los totales analíticos |
| M-16 · Motor | ✅ Implementada | (a) umbral de tiempo proporcional 12% clamp 7–45 (app + web en paridad); (c) confirmación de odómetro si implica >800 km/día |
| M-7 · Uso severo por período | ✅ Implementada | Cambiar tipo de uso ya recalculaba sin regenerar; ahora además sugerencia proactiva en Resumen cuando el ritmo supera 60 km/día con uso normal |
| M-8 · Feedback al mecánico | ✅ Implementada | `POST /api/sesion/:codigo/respuesta` (ownership estricta) + `respuesta` en el snapshot público + banner en la web ("El dueño aceptó/rechazó tu propuesta") + envío best-effort al aceptar/rechazar en la app. Test Go de IDOR + lectura pública |
| M-9 · PDF Pasaporte | ✅ Implementada | `pasaporte_pdf_service.dart` (config + % verificado + resumen del plan + historial con niveles + QR a la ficha pública si hay sesión activa) + gate Plus con upsell a Planes. **Las dos promesas del pricing ya son reales** |
| M-2 fase nube | ✅ Implementada | `BackupStore` por cuenta en el servidor (archivo atómico 0600, tope 2 MB, `CARMAIN_BACKUP_DIR`) + `POST/GET/DELETE /api/cuenta/backup` con verificación de `BackupNube` (Gratis → 403 `BACKUP_REQUIRES_PLUS`) + botón "Nube" en el garaje (visible con el entitlement) + `restaurarDeNube` |
| M-11 · Taller Pro | ⏳ Decisión de producto | — |
| M-12 · Multi-dispositivo | ✅ Resuelta vía M-2 nube | La cuenta es dueña del backup: restaurar en un teléfono nuevo es la migración |
| M-14 · OCR facturas | ⏳ Pendiente | Requiere Gemini vision server-side |

**Notas de la implementación:** BD migrada a schema v7 (`archivado` + tabla `obligaciones`); `build_runner` regenerado (freezed/drift); la analítica consume un nuevo `lecturasProvider` (los tests que bombean `DetalleVehiculoScreen` lo sobrescriben, igual que `registrosProvider`); el estado vacío del garaje se hizo comprimible (el pie creció con los botones de backup).

---

## 1. Qué es la app hoy (inventario de lógica de negocio)

| Dominio | Qué hace | Dónde |
|---|---|---|
| **Garaje** | Multi-vehículo con config técnica completa (motor/caja con swaps, drivetrain, VIN/placa, tipo de uso, foto), ordenado por urgencia, vehículo activo persistido | `providers.dart` (`vehiculosGarajeProvider` ordena por `resumen.peor`) |
| **Plan de mantenimiento** | Generado por IA (Gemini + búsqueda web, cache por config en servidor), fallback local, regenerado SOLO al cambiar config técnica, con migración de progreso de ítems que no cambiaron | `providers.dart:510-658`, `vehiculo_repository.dart:migrarProgresoPlan` |
| **Motor de estados** | Worst-of(kilómetros, calendario, ritmo km/día): `vencido/próximo/ok/desconocido`. Umbrales relativos (12% del intervalo, 35 días). Urgente = ≤300 km o ≤15 días | `plan_mantenimiento.dart:202-259` |
| **Odómetro** | Actualización manual con anti-retroceso, historial de lecturas, proyección km/día con ventana de 90 días y tope de sanidad 800 km/día | `actualizar_km_dialog.dart`, `vehiculo_repository.dart:120-155` |
| **Registros** | Ítems realizados, costo, moneda, taller, notas, 3 niveles de verificación (declarado/con evidencia/sellado por taller), recálculo del plan derivando de todo el historial | `registrar_mantenimiento_screen.dart`, `vehiculo_repository.dart:recalcularProgresoPlan` |
| **Compartido con taller** | Sesiones 1h/24h/7d con toggles de privacidad (placa/VIN/notas/historial), QR + WhatsApp + link, web del mecánico solo-lectura que deposita propuestas en buzón store-and-forward | `compartir_vehiculo_sheet.dart`, `web-mecanico/` |
| **Propuestas** | Aceptación parcial (ítems seleccionados se incorporan al plan permanente con `fuente: taller`), el registro queda sellado por taller (Nivel 3) | `revisar_propuesta_screen.dart`, `vehiculo_repository.dart:aceptarPropuesta` |
| **Analítica financiera** | 6 segmentos de costo para Colombia (COP), costo/km, proyección anual por ritmo real, presupuesto del próximo servicio por promedios históricos por ítem/categoría, % de historial verificado ("Pasaporte Digital") | `analitica_vehiculo.dart` |
| **Monetización** | Gratis (1 vehículo, 1 sesión) · Plus $14.900/mes ó $119.000/año (ilimitado + backup nube + PDF) · Taller Pro $59.900/mes ó $549.000/año (sello taller). Sin pasarela de pago: lista de espera | `planes_screen.dart`, `plan_suscripcion.dart` |

**Veredicto general:** el motor central (estados + plan + analítica) está **por encima del estándar** de las apps de mantenimiento del mercado — el worst-of(km/calendario/ritmo), la escalada de uso severo por ítem, la migración de progreso entre planes y la escalera de verificación del historial son cosas que la competencia típica no tiene. Los gaps están en la **capa de engagement y monetización**, no en el núcleo.

---

## 2. Fortalezas a conservar (verificadas en código)

1. **El cálculo de "lo que ocurra primero"** (`diasRestantesEfectivos`) combina calendario y ritmo de conducción — predice vencimientos por tiempo *estimado*, no solo por fecha fija.
2. **`desconocido` como estado de primera clase** — no castiga al usuario nuevo con "todo vencido"; distingue "sin registro" de "vencido".
3. **Escalera de confianza del historial** (declarado → con evidencia → sellado por taller) — base perfecta para el "pasaporte digital" como argumento de venta de auto usado.
4. **Presupuesto del próximo servicio** por promedios históricos del ítem, con fallback a categoría — nadie en el mercado local hace esto.
5. **Incorporación de servicios del taller al plan permanente** (`fuente: taller`) — el plan aprende de la relación con el mecánico.
6. **Anti-retroceso de odómetro** y tope de sanidad de 800 km/día — datos limpios por diseño.

---

## 3. Mejoras propuestas — priorizadas

### P0 · Valor crítico faltante (la app no cumple su promesa central sin esto)

#### M-1 · Recordatorios y notificaciones — el gap más grande
**Hallazgo:** el enum `TipoRecordatorio` (`enums.dart:116-122`) define `proximoMantenimiento` y `actualizarKilometraje` — **no se usa en ninguna parte**. No hay `flutter_local_notifications` en pubspec. El motor ya calcula `esRecordatorioUrgente` (≤300 km o ≤15 días) y nadie lo consume fuera de la UI.
**Por qué importa:** una app de mantenimiento que no avisa es una lista que hay que recordar revisar. Es la razón #1 de desinstalación y el argumento #1 de retención.
**Cómo:**
- `flutter_local_notifications` + chequeo diario programado (workmanager o trigger on-app-open con debounce) que evalúe `esRecordatorioUrgente` por vehículo.
- Notificación de "actualiza tu kilometraje" cuando la última lectura tenga >N días (el enum ya anticipa el copy).
- Canal crítico para `vencido`, suave para `próximo`.
**Esfuerzo:** ~2-3 días. **Impacto en retención:** alto.

#### M-2 · Export/import de datos — hoy perder el teléfono = perder todo
**Hallazgo:** todo vive en SQLite local. No existe export, import, ni backup de ningún tipo (grep: cero resultados). El beneficio Plus "Backup y sincronización automática en la nube" (`planes_screen.dart:508`) **se promete y no existe**.
**Por qué importa:** riesgo real de pérdida de datos para el usuario + promesa comercial incumplida. Además, la cuenta en el servidor solo trackea cupos — al cambiar de teléfono el historial completo se pierde aunque pagues Plus.
**Cómo (por fases):**
1. Export JSON del vehículo completo (config + plan + registros + lecturas) a archivo compartible — gratis para todos, ~1 día.
2. Import desde ese JSON (migración de teléfono) — ~1 día.
3. Backup en el servidor (cifrado, endpoint `POST /api/cuenta/backup`) — es el beneficio Plus real que ya estás vendiendo.
**Esfuerzo:** 2 días (local) + 3-4 días (nube). **Prioridad comercial:** el backup nube es la diferencia Gratis↔Plus más defendible después de "vehículos ilimitados".

#### M-3 · Evidencia en registros (Nivel 2) — la escalera de confianza está coja
**Hallazgo:** `NivelVerificacionHistorial.conEvidencia` y el campo `evidencia` del registro existen (`tables.dart:65`) pero **no hay UI para adjuntar fotos** — el Nivel 2 es inalcanzable; solo se llega a él… nunca. El % verificado del pasaporte solo cuenta declarados (1) y sellados (3).
**Por qué importa:** el pasaporte digital es tu diferenciador; sin Nivel 2, el usuario sin taller de confianza no puede subir su % de verificación. `image_picker` ya es dependencia (se usa para la foto del vehículo).
**Cómo:** en `registrar_mantenimiento_screen.dart`, botón "adjuntar fotos de factura/orden" → guarda rutas locales → `nivelVerificacion = conEvidencia`. Compresión previa (la foto del vehículo ya lo hace).
**Esfuerzo:** ~1-2 días.

#### M-4 · `requiereReview` del servidor se descarta silenciosamente
**Hallazgo:** el backend marca planes de fallback con `requiereReview: true` (respuesta de `/api/plan`), pero `PlanMantenimiento` no tiene ese campo — `parsearPlanDelServidor` lo tira. El usuario con un plan genérico cree que es un plan investigado.
**Por qué importa:** transparencia de datos — un plan fallback tiene intervalos genéricos que pueden no aplicar al vehículo.
**Cómo:** propagar el flag al modelo + banner en `detalle_plan_tab` ("Plan base sin investigación IA — conéctate para mejorarlo"), ya existe el patrón visual de `confianza == baja` en `detalle_plan_tab.dart:84`.
**Esfuerzo:** ~3 horas.

### P1 · Diferenciadores de negocio (deciden la posición en el mercado)

#### M-5 · Obligaciones legales colombianas: SOAT, RTM, rodamiento
**Hallazgo:** nada de esto existe. La app ya es colombiana hasta el tuétano (segmentos COP, precios en COP, "concesionario").
**Por qué importa:** es el recordatorio con consecuencia legal y multa real — el hook de adquisición más fuerte del mercado local. Nadie lo hace bien. El motor ya maneja intervalos por calendario (`intervaloMeses`): una obligación es un ítem de plan con solo-fecha.
**Cómo:** tipo de ítem nuevo (`obligacion`) o tabla aparte con fecha de vencimiento + recordatorio a 30 días (se integra con M-1). Sin IA: fechas que ingresa el usuario.
**Esfuerzo:** ~3-4 días. **Impacto en adquisición:** alto.

#### M-6 · Edición de intervalos por el usuario
**Hallazgo:** los intervalos del plan no son editables — si el mecánico del usuario dice "cámbialo cada 8.000, no 10.000", no hay cómo.
**Por qué importa:** el plan IA es una hipótesis; el dueño y su mecánico tienen contexto local. Sin edición, el plan pierde confianza y la app se siente "sabia pero rígida".
**Cómo:** en `detalle_plan_tab`, editar `intervaloKm/intervaloMeses/intervaloSeveroKm` por ítem → `fuente` pasa a marcar override del usuario (agregar valor al enum `FuentePlan`), conservando el valor IA como referencia. El recálculo de progreso ya deriva de registros, no se rompe.
**Esfuerzo:** ~2 días.

#### M-7 · Uso severo por período, no vitalicio
**Halazgo:** `tipoUso` es binario y estático por vehículo (`enums.dart:66-72`).
**Por qué importa:** el uso cambia (remolque temporal, ciudad → carretera). Un año severo innecesario infla todos los intervalos.
**Cómo:** permitir cambiar tipo de uso (ya se puede al editar vehículo — verificar que no regenere el plan, hoy no lo hace porque no es cambio técnico ✓) + sugerencia proactiva: si el ritmo km/día supera X, preguntar "¿has estado en uso severo?".
**Esfuerzo:** ~1 día (el cambio de uso ya recalcula estados en vivo sin tocar el plan).

#### M-8 · Feedback al mecánico tras aceptar/rechazar propuesta
**Hallazgo:** el mecánico deposita la propuesta y **nunca se entera** de si fue aceptada. El relay/buzón es unidireccional.
**Por qué importa:** cierra el loop del taller — un mecánico que no recibe respuesta no vuelve a usar el canal. Es la retención del lado que genera las propuestas (tu red de talleres).
**Cómo:** el buzón ya soporta mensajes por sesión — agregar tipo `respuesta_propuesta` (aceptada/rechazada) que la web consulta al reabrir el link, o notificación vía relay cuando esté activo.
**Esfuerzo:** ~1-2 días.

#### M-9 · Pasaporte Digital PDF (el beneficio Plus ya vendido)
**Hallazgo:** `planes_screen.dart:510` lo promete; no hay generación de PDF en el código.
**Cómo:** paquete `pdf`/`printing` — una página con config, % verificado, historial con niveles, QR al snapshot público vigente (¡la infraestructura del QR ya existe!). Gate Plus vía `entitlements.reportePdf` — el flag ya viaja del servidor.
**Esfuerzo:** ~2-3 días.

#### M-10 · Analítica de costos: cerrar el ciclo
**Hallazgo:** `costoPorKm` usa el span min-max de los **registros** (`analitica_vehiculo.dart:417`) — con registros espaciados el delta chico sesga el $/km. No hay tendencia (¿cuánto subieron los servicios este año?), ni comparación contra el segmento, ni desglose por categoría en la UI.
**Cómo:**
1. Calcular el span km con las **lecturas de odómetro** (más densas y fieles), no con registros.
2. Serie temporal de costo promedio por categoría (inflación de talleres) — los datos ya están en `costosPorCategoria`.
3. "Gastas X% más/menos que el promedio de tu segmento" — `costoAnualBase` del segmento ya está calculado.
4. Proyección a 12 meses = suma de intervalos que vencerán × costo histórico por ítem (el presupuesto del próximo servicio ya lo hace por servicio; extenderlo a horizonte anual).
**Esfuerzo:** ~3 días. **Potencial:** esto ES el upsell de Plus (análisis avanzado), hoy es gratis y básico.

### P2 · Escala y madurez

#### M-11 · Taller Pro necesita producto detrás
**Hallazgo:** se cobra $59.900/mes por "Sello Taller" pero no existen cuentas de taller, ni perfil de taller, ni gestión multi-cliente (el plan web dice explícitamente no-objetivo v1: "un enlace = un vehículo"). El mecánico hoy no tiene identidad.
**Cómo (roadmap):** cuenta tipo taller → panel con sus sesiones/propuestas históricas → plantillas de propuestas → multi-vehículo por cliente. El `SelloTaller` entonces significa "taller verificado" en el pasaporte del dueño — recién ahí tiene valor observable.
**Decisión de negocio primero:** ¿Taller Pro es un B2B real o un placeholder de pricing? Hoy es lo segundo.

#### M-12 · Multi-dispositivo real
`propietarioId` está hardcodeado a `'local'` (`crear_vehiculo_screen.dart:484`). Con M-2 (backup nube) la cuenta pasa a ser dueña de los datos y el cambio de teléfono es indoloro. Sin eso, la cuenta solo trackea cupos.

#### M-13 · Ciclo de vida del vehículo: archivar / vender
**Hallazgo:** eliminar vehículo borra todo (`deleteVehiculo`). No hay "vendí el auto".
**Por qué importa:** el historial verificado es **valor de reventa** — el pasaporte le dice al comprador "este auto se mantuvo bien". Borrarlo destruye el activo más valioso que el usuario construyó con tu app.
**Cómo:** estado `archivado` (fuera del garaje activo, conservado en BD) + export del pasaporte del vehículo archivado (combina con M-9).

#### M-14 · OCR de facturas con IA (wow feature)
El stack ya tiene Gemini server-side. Foto de factura → JSON de registro pre-diligenciado (fecha, km si aparece, servicios, costo). Reduce la fricción #1 del local-first: cargar historial de un auto usado. Alineado con `image_picker` + M-3.

#### M-15 · Multi-moneda
`moneda` viaja por registro pero la analítica suma todo junto (`totalGasto += reg.costo!`). Un registro en USD contamina los totales COP. Normalizar a COP con tasa fija editable o restringir a COP por ahora (con advertencia si se ingresa otra).

#### M-16 · Detalles finos del motor
- **Umbral de tiempo proporcional:** `umbralProximoDias = 35` fijo — para un ítem de 6 meses, 35 días es 19% del intervalo; para uno de 24 meses, 4%. Igualar la lógica del umbral km (12% clamped) haría los estados más consistentes.
- **Primer servicio de auto 0 km:** los ítems arrancan `ultimaVezKm: 0` con fecha de hoy — correcto, pero un auto nuevo también tiene "primeros 1.000 km" (rodaje) que ningún plan genérico incluye; oportunidad de contenido.
- **Detección de typos en odómetro:** registro a 40.200 tras uno a 40.000 con intervalo de 10.000 → advertir "¿seguro?" antes de guardar.

---

## 4. Mapa de esfuerzo/impacto

```
Impacto alto  │ M-1 Recordatorios   M-2 Export/Backup   M-5 SOAT/RTM
              │ M-3 Evidencia UI    M-9 PDF Plus        M-13 Archivar/vender
              │
Impacto medio │ M-4 requiereReview  M-6 Editar intervalos  M-8 Feedback mecánico
              │ M-7 Uso por período M-10 Analítica Plus    M-14 OCR facturas
              │
Impacto bajo  │ M-11 Taller Pro (decisión)  M-12 Multi-dispositivo  M-15 Moneda
              │ M-16 Detalles del motor
              └────────────────────────────────────────────────────
               Bajo esfuerzo (horas-días)                    Alto esfuerzo (semanas)
```

**Secuencia sugerida (un trimestre):**
1. **Semanas 1-2:** M-4 (horas) + M-1 recordatorios + M-3 evidencia → la app "despierta" y el pasaporte sube de nivel.
2. **Semanas 3-4:** M-2 export/import local → seguridad de datos + base del backup nube.
3. **Semanas 5-6:** M-5 SOAT/RTM (integrado a notificaciones) → hook de adquisición.
4. **Semanas 7-8:** M-2-fase-nube (backup Plus) + M-9 PDF → las dos promesas del pricing se vuelven reales.
5. **Después:** M-6, M-7, M-8, M-10 → profundidad; M-11/M-13/M-14 → decisión de producto y wow.

---

## 5. Riesgos de lógica de negocio detectados

| Riesgo | Detalle | Mitigación |
|---|---|---|
| **Prometer lo que no existe** | Plus vende "backup nube" y "PDF" sin implementación (planes_screen.dart:508-510). Aún sin pasarela de pago, la lista de espera genera expectativa | Implementar M-2/M-9 antes de activar cobros, o ajustar el copy |
| **Datos rehenes del teléfono** | Sin export, el usuario que pierde el teléfono pierde años de historial — y la culpa será de la app | M-2 fase 1 es la inversión de confianza más barata del roadmap |
| **Taller Pro vacío** | $59.900/mes por un sello sin producto observable detrás | M-11: decidir si es B2B real o retirar del pricing hasta existir |
| **Plan IA sin transparencia total** | `requiereReview` descartado + `confianza` solo visible parcialmente | M-4 + mostrar confianza por ítem siempre, no solo en baja |
| **Propuestas sin cierre** | El mecánico no sabe si su propuesta fue aceptada → abandona el canal | M-8 |

---

## 6. Nota metodológica

Análisis 100% estático sobre el árbol actual (post-commits de UI + fixes de seguridad sin commitear aún). Los "hallazgos" citan archivo/línea verificados en esta pasada; no se ejecutó la app. Las estimaciones de esfuerzo asumen el contexto ya construido (ej.: M-9 asume que el QR del snapshot ya existe — cierto, `compartir_vehiculo_sheet.dart`).
