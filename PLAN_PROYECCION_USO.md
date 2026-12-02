# Plan: Proyección de uso calibrada por cambios de aceite

> **Fecha:** 1 de diciembre de 2026 · **Estado:** plan (no ejecutado)
> **Contexto:** el motor de estados ya predice vencimientos con el ritmo de conducción (`diasEstimadosPorRitmo`), pero ese ritmo depende de que el usuario actualice el odómetro — y muchos no lo hacen. Este plan usa el **cambio de aceite** (el mantenimiento más frecuente y constantemente registrado) como señal de uso alternativa: entre dos cambios de aceite consecutivos hay un Δkm y un Δtiempo que calibran directamente el ritmo del vehículo.

---

## 1. La idea en una línea

Cada cambio de aceite registrado es una **lectura de odómetro implícita**: `(km del 2º aceite − km del 1º) / (días entre ambos) = ritmo real de uso`. Con ese ritmo, la proyección de *cuándo* toca el próximo servicio deja de depender de que el usuario recuerde actualizar el kilometraje.

## 2. Detección de los cambios de aceite

Heurística consistente con los patrones existentes del código (`recalcularProgresoPlan` en [vehiculo_repository.dart:289](app/lib/data/vehiculo_repository.dart#L289) ya empareja por descripción normalizada):

```dart
bool esItemAceite(ItemRealizado item) =>
    item.categoria == CategoriaMantenimiento.motor &&
    item.descripcion.trim().toLowerCase().contains('aceite');
```

- Funciona con y sin `itemId` (registros del taller incluidos — `aceptarPropuesta` copia `descripcion`).
- Robusta a regeneraciones del plan (los itemId cambian, la descripción no).
- El plan base local trae "Cambio de aceite de motor y filtro" y los planes IA incluyen ítems de aceite — la heurística cubre ambos orígenes.
- Un registro puede tener varios ítems de aceite (motor + transmisión): solo cuentan los de **motor** (la transmisión no calibra el uso del vehículo).

## 3. Cálculo del ritmo (`utils/proyeccion_uso.dart` nuevo)

```dart
class RitmoUso {
  final double kmPorDia;
  final String fuente;   // 'odometro' | 'aceite'
  final int segmentos;   // cuántos intervalos lo calcularon (para la UI)
}
```

`double? ritmoPorCambiosDeAceite(List<RegistroMantenimiento> registros, {DateTime? ahora})`:

1. Filtrar registros con ≥1 ítem de aceite → ordenar por fecha asc.
2. Construir **segmentos** entre consecutivos: `Δkm = km[i+1] − km[i]`, `Δdías = fecha[i+1] − fecha[i]`.
3. Descartar segmentos inválidos: `Δkm <= 0` (typo/regresión), `Δdías <= 0`, y `Δkm/Δdías > 800` (mismo tope de sanidad que `calcularKmPorDia`).
4. **Promedio ponderado por días**: `ΣΔkm / ΣΔdías` (no la media simple de tasas — un segmento de 3 días pesa menos que uno de 90).
5. Ventana: solo segmentos que terminen dentro de los últimos **365 días** (el uso cambia; el histórico viejo desinforma).
6. Mínimo **2 cambios de aceite válidos** (1 segmento); con menos → `null`.

## 4. Estrategia de fusión con el odómetro

`RitmoUso? mejorRitmo({double? ritmoOdometro, double? ritmoAceite})`:

| Situación | Fuente elegida |
|---|---|
| Odómetro con ≥2 lecturas en los últimos 90 días (el cálculo actual ya existe) | **odometro** — señal más densa y fresca |
| Odómetro estalé (>90 días sin lecturas) pero ≥2 cambios de aceite válidos | **aceite** — la nueva señal |
| Ambos disponibles | odometro (más fresco); el de aceite queda como cross-check |
| Ninguno | `null` — la app sigue funcionando con vencimientos solo por calendario/km |

## 5. Integración (los puntos de consumo ya existen)

Cambiar los consumidores de `kmPorDiaProvider` directo al nuevo `ritmoUsoProvider(vehiculoId)` (que devuelve `RitmoUso?`):

1. **`planEvaluadoProvider`** ([providers.dart](app/lib/providers/providers.dart)) — `diasRestantesEfectivos`, `esRecordatorioUrgente` y `textoDetalle` de cada ítem mejoran solos: es la misma entrada.
2. **`evaluacionNotificacionesProvider`** ([notificaciones_providers.dart](app/lib/providers/notificaciones_providers.dart)) — las notificaciones programadas del próximo vencimiento se calculan con el ritmo fusionado.
3. **`analiticaVehiculoProvider`** — la proyección de costo anual usa el mismo ritmo.
4. **`kmPorDiaProvider` queda intacto** (la base de odómetro no se toca) — `ritmoUsoProvider` lo consume y le añade la capa de aceite.

## 6. UI

**Tarjeta "Tu uso" en el Resumen** (después de Obligaciones, antes de Finanzas):

- Ritmo: "~42 km/día" + fuente explicada: "calculado con tus últimos 3 cambios de aceite" o "según tus lecturas de odómetro".
- **Proyección estrella (el aceite primero):** "Próximo cambio de aceite: ~[fecha] (en ~X días) o a [km] km — lo que ocurra primero" — usando `intervaloEfectivoKm` del ítem de aceite del plan (ya maneja uso severo).
- Proyección general: el ítem no-aceite con menor `diasRestantesEfectivos` → "Después: [descripcion] ~[fecha]".
- Si no hay ritmo: estado actual ("actualiza tu kilometraje o registra tus cambios de aceite para predecir fechas").

**Chip en la tarjeta del garaje** (`garaje_sidebar.dart`): junto al estado, "próx. servicio ~12 dic" cuando exista proyección — el dato que hace abrir la app.

## 7. Casos borde

- **Registros históricos backfill** (el usuario carga el pasado de golpe): los segmentos con Δkm ≤ 0 se descartan; el backfill no corrompe el ritmo.
- **Mismo día, dos servicios** (aceite + frenos en una visita): solo importa el registro de aceite; Δdías = 0 contra el siguiente se descarta.
- **Uso severo**: el ritmo no cambia los intervalos — `intervaloEfectivoKm` ya los acorta; el ritmo solo convierte km restantes en **días**.
- **Vehículo 0 km / nuevo**: sin segmentos → `null` → sin proyección (correcto).
- **Cambio de aceite registrado sin km** (km = 0 por error): el registro entra al historial pero los segmentos que lo tocan se descartan por Δkm inválido.

## 8. Tests

- `proyeccion_uso_test.dart`: segmentos válidos/inválidos (Δkm≤0, Δdías≤0, >800/día), ponderación por días (2 segmentos: 3 días @ 100 km/día + 90 días @ 20 km/día → ≈20, no 60), ventana de 365 días, mínimo 2 cambios, detección de aceite (con/sin itemId, aceite de transmisión excluido).
- Test de fusión: odómetro fresco gana; odómetro estalé + aceite → aceite; nada → null.
- Widget test de la tarjeta "Tu uso": con ritmo muestra fecha proyectada; sin ritmo muestra el estado guía.
- Los tests de notificaciones/estados existentes siguen pasando sin cambios (la interfaz `kmPorDia` numérica se mantiene).

## 9. Esfuerzo

| Pieza | Esfuerzo |
|---|---|
| `proyeccion_uso.dart` + tests unitarios | ~4 h |
| `ritmoUsoProvider` + cambio de los 3 consumidores | ~3 h |
| Tarjeta "Tu uso" + chip del garaje | ~4 h |
| Tests de widget + verificación completa | ~2 h |
| **Total** | **~1,5-2 días** |

**Nota de diseño:** este plan no toca el motor de estados (`plan_mantenimiento.dart`) — solo le alimenta un `kmPorDia` mejor. Todo el comportamiento existente (umbrales, urgencia, notificaciones) mejora sin reescribirse.
