package biblioteca

import (
	"context"
	"encoding/json"
	"fmt"
	"log"
	"strings"
	"time"
	"unicode"

	"github.com/carmain/servidor-go/shared"
	"github.com/google/uuid"
)

// sanitizarCampoPrompt elimina saltos de línea, comillas y caracteres de control
// y trunca el texto para evitar prompt injection desde query params.
func sanitizarCampoPrompt(s string, maxLen int) string {
	var b strings.Builder
	for _, r := range strings.TrimSpace(s) {
		if r == '"' || r == '`' || r == '\r' || r == '\n' || r == '\t' || unicode.IsControl(r) {
			b.WriteByte(' ')
			continue
		}
		b.WriteRune(r)
	}
	limpio := strings.Join(strings.Fields(b.String()), " ")
	runes := []rune(limpio)
	if len(runes) > maxLen {
		return string(runes[:maxLen])
	}
	return limpio
}

var (
	categoriasPlanValidas = map[string]bool{
		"motor": true, "transmision": true, "frenos": true, "refrigeracion": true,
		"diferencial": true, "suspension": true, "neumaticos": true,
		"electrico": true, "escape": true, "inspeccion": true,
	}
	componentesPlanValidos = map[string]bool{
		"motor": true, "transmision": true, "diferencial": true,
		"transferCase": true, "frenos": true, "suspension": true, "otro": true,
	}
	confianzasPlanValidas = map[string]bool{"alta": true, "media": true, "baja": true}
	vectoresPlanValidos   = map[string]bool{
		"torqueDiferencial": true, "limiteTransmision": true, "disipacionTermica": true,
		"frenadoMasa": true, "alimentacionCombustible": true, "soportesNvh": true,
	}
	severidadesPlanValidas = map[string]bool{"alta": true, "media": true, "recomendacion": true}
)

func truncarStr(s string, maxLen int) string {
	s = strings.TrimSpace(s)
	runes := []rune(s)
	if len(runes) > maxLen {
		return string(runes[:maxLen])
	}
	return s
}

func sanearPlanResp(resp *planIAResponse) bool {
	return sanearPlanRespPara(resp, "automovil")
}

func sanearPlanRespPara(resp *planIAResponse, tipoVehiculo string) bool {
	minIntervaloKm := 1000
	if strings.EqualFold(tipoVehiculo, "motocicleta") {
		minIntervaloKm = 300
	}
	itemsOk := make([]shared.ItemMantenimiento, 0, len(resp.Items))
	for _, it := range resp.Items {
		if len(itemsOk) >= 50 {
			break
		}
		it.Descripcion = truncarStr(it.Descripcion, 240)
		// Descartar intervalos fuera del rango mecánico plausible (300/1.000 km .. 250.000 km) (S-33).
		if it.Descripcion == "" || it.IntervaloKm < minIntervaloKm || it.IntervaloKm > 250000 {
			continue
		}
		if it.ID == "" {
			it.ID = uuid.NewString()
		}
		if !categoriasPlanValidas[it.Categoria] {
			it.Categoria = "inspeccion"
		}
		if !componentesPlanValidos[it.ComponenteAplica] {
			it.ComponenteAplica = "otro"
		}
		it.Fuente = "ia"
		if !confianzasPlanValidas[it.Confianza] {
			it.Confianza = "media"
		}
		// Guardia física por categoría (S-33): evitar intervalos peligrosos (p.ej. aceite a 100k km).
		descLower := strings.ToLower(it.Descripcion)
		if it.Categoria == "motor" && strings.Contains(descLower, "aceite") && it.IntervaloKm > 30000 {
			it.IntervaloKm = 10000
			it.Confianza = "baja"
		} else if (it.Categoria == "frenos" || it.Categoria == "transmision" || it.Categoria == "diferencial") && it.IntervaloKm > 120000 {
			it.IntervaloKm = 60000
			it.Confianza = "baja"
		}
		if it.IntervaloMeses != nil && (*it.IntervaloMeses <= 0 || *it.IntervaloMeses > 240) {
			it.IntervaloMeses = nil
		}
		if it.IntervaloSeveroKm != nil && (*it.IntervaloSeveroKm <= 0 || *it.IntervaloSeveroKm > it.IntervaloKm) {
			it.IntervaloSeveroKm = nil
		}
		itemsOk = append(itemsOk, it)
	}
	if len(itemsOk) == 0 {
		return false
	}

	alertasOk := make([]shared.AlertaIngenieria, 0, len(resp.AlertasIngenieria))
	for _, al := range resp.AlertasIngenieria {
		if len(alertasOk) >= 20 {
			break
		}
		al.Titulo = truncarStr(al.Titulo, 160)
		al.Diagnostico = truncarStr(al.Diagnostico, 800)
		if al.Titulo == "" || al.Diagnostico == "" {
			continue
		}
		if al.ID == "" {
			al.ID = uuid.NewString()
		}
		if !vectoresPlanValidos[al.Vector] {
			al.Vector = "soportesNvh"
		}
		if !severidadesPlanValidas[al.Severidad] {
			al.Severidad = "media"
		}
		al.ComponenteAfectado = truncarStr(al.ComponenteAfectado, 120)
		if al.ComponenteAfectado == "" {
			al.ComponenteAfectado = "Tren motriz"
		}
		al.RecomendacionUpgrade = truncarStr(al.RecomendacionUpgrade, 400)
		alertasOk = append(alertasOk, al)
	}

	resp.Items = itemsOk
	resp.AlertasIngenieria = alertasOk
	return true
}

// planIAResponse es la estructura JSON que se le pide a Gemini que devuelva.
type planIAResponse struct {
	Items             []shared.ItemMantenimiento `json:"items"`
	AlertasIngenieria []shared.AlertaIngenieria  `json:"alertasIngenieria,omitempty"`
}

func InvestigarPlan(config shared.ConfigVehiculo) (*shared.PlanMantenimiento, bool, error) {
	return InvestigarPlanCtx(context.Background(), config)
}

func InvestigarPlanCtx(ctx context.Context, config shared.ConfigVehiculo) (*shared.PlanMantenimiento, bool, error) {
	if geminiApiKey() == "" {
		log.Println("[investigador] GEMINI_API_KEY no configurada, usando plan de fallback")
		return planFallback(config), true, nil
	}

	plan, err := investigarConGeminiCtx(ctx, config)
	if err != nil {
		log.Printf("[investigador] error llamando a Gemini: %v — usando fallback", err)
		return planFallback(config), true, nil
	}

	return plan, false, nil
}

func investigarConGeminiCtx(ctx context.Context, config shared.ConfigVehiculo) (*shared.PlanMantenimiento, error) {
	texto, err := llamarGeminiCtx(ctx, construirPrompt(config))
	if err != nil {
		return nil, err
	}

	var planResp planIAResponse
	if err := json.Unmarshal([]byte(extraerJSON(texto)), &planResp); err != nil {
		return nil, fmt.Errorf("error parseando JSON del plan: %w", err)
	}
	if !sanearPlanRespPara(&planResp, config.TipoVehiculo) {
		return nil, fmt.Errorf("respuesta de Gemini sin ítems válidos tras validación")
	}

	plan := &shared.PlanMantenimiento{
		ID:                uuid.NewString(),
		Config:            config,
		Version:           1,
		FechaGeneracion:   time.Now(),
		Items:             planResp.Items,
		AlertasIngenieria: planResp.AlertasIngenieria,
	}

	return plan, nil
}

func valorIntStr(p *int) string {
	if p == nil {
		return "N/D"
	}
	return fmt.Sprintf("%d", *p)
}

func valorFloatStr(p *float64) string {
	if p == nil {
		return "N/D"
	}
	return fmt.Sprintf("%.1f", *p)
}

// construirPrompt genera el prompt para Gemini pidiendo un plan de mantenimiento
// estructurado en JSON, adaptado al drivetrain del vehículo y a la detección de swaps.
//
// IMPORTANTE: los valores de "categoria", "componenteAplica", "fuente" y
// "confianza" son un contrato con la app móvil (enums en app/lib/models/enums.dart).
// El consumidor valida contra enums estrictos — un valor fuera de estos
// conjuntos hace que la app descarte o degrade el ítem.
func construirPrompt(config shared.ConfigVehiculo) string {
	if strings.EqualFold(config.TipoVehiculo, "motocicleta") {
		return construirPromptMoto(config)
	}
	extraSwap := ""
	if config.MotorEsSwap || config.TransEsSwap {
		extraSwap = fmt.Sprintf(`
VEHÍCULO MODIFICADO CON SWAP:
- Motor Swap: %t (Código actual: %s, Código OEM original: %s)
- Transmisión Swap: %t (Código actual: %s, Código OEM original: %s)
- Combustible: %s, Cilindrada: %s L, Cilindros: %s, Aspiración: %s
- Potencia estimada: %s HP, Torque estimado: %s Nm

INSTRUCCIÓN ESPECIAL DE INGENIERÍA PARA SWAPS:
Este vehículo tiene un tren motriz modificado. Evalúa la asimetría mecánica y cuellos de botella según estos 6 vectores:
1. "torqueDiferencial": Esfuerzo de par sobre corona/piñón y semiejes del chasis.
2. "limiteTransmision": Límite de torque de la caja y fatiga del embrague.
3. "disipacionTermica": Carga térmica para el radiador OEM (especialmente si es turbo o mayor cilindrada).
4. "frenadoMasa": Fatiga de frenos OEM y bujes de tren delantero ante mayor velocidad/masa.
5. "alimentacionCombustible": Caudal de bomba de combustible para evitar mezclas pobres (lean-out).
6. "soportesNvh": Torsión sobre patas de motor adaptadas, cardán y subchasis.

En el JSON debes:
1. Acortar el intervalo de fluido de transmisión y diferencial a 20.000 - 30.000 km (especificando fluido sintético de extrema presión).
2. Incluir ítems preventivos de vigilancia ("esVigilanciaSwap": true):
   - Inspección de tapón magnético en caja y diferencial para detectar viruta/limalla.
   - Re-torqueo de soportes de motor/caja, cardán y subchasis (cada 10.000 km o 6 meses).
   - Inspección de homocinéticas, crucetas y bujes de tren trasero.
   - Si es turbo/sobrealimentado: inspección de mangueras de intercooler, abrazaderas y líneas de combustible.
3. Generar el arreglo "alertasIngenieria" con los cuellos de botella detectados para esta combinación chasis-motor-caja.
`,
			config.MotorEsSwap, sanitizarCampoPrompt(config.MotorCodigo, 64), sanitizarCampoPrompt(config.MotorOriginal, 64),
			config.TransEsSwap, sanitizarCampoPrompt(config.TransCodigo, 64), sanitizarCampoPrompt(config.TransOriginal, 64),
			sanitizarCampoPrompt(config.Combustible, 24), valorFloatStr(config.Cilindrada), valorIntStr(config.Cilindros), sanitizarCampoPrompt(config.Aspiracion, 24),
			valorIntStr(config.PotenciaHP), valorIntStr(config.TorqueNm),
		)
	}

	return fmt.Sprintf(`Eres un experto en mantenimiento e ingeniería automotriz. Genera un plan de mantenimiento preventivo para el siguiente vehículo:

- Marca: %s
- Modelo: %s
- Año: %d
- Trim: %s
- Drivetrain: %s
- Código de motor: %s
- Código de transmisión: %s
%s
Devuelve EXCLUSIVAMENTE un JSON válido (sin markdown, sin texto adicional) con esta estructura:

{
  "items": [
    {
      "id": "identificador-unico",
      "categoria": "motor | transmision | frenos | refrigeracion | diferencial | suspension | neumaticos | electrico | escape | inspeccion",
      "descripcion": "descripción clara del ítem",
      "componenteAplica": "motor | transmision | diferencial | transferCase | frenos | suspension | otro",
      "intervaloKm": 10000,
      "intervaloMeses": 12,
      "intervaloSeveroKm": 5000,
      "fuente": "ia",
      "confianza": "alta | media | baja",
      "esVigilanciaSwap": false
    }
  ],
  "alertasIngenieria": [
    {
      "id": "alerta-1",
      "vector": "torqueDiferencial | limiteTransmision | disipacionTermica | frenadoMasa | alimentacionCombustible | soportesNvh",
      "severidad": "alta | media | recomendacion",
      "componenteAfectado": "nombre del componente",
      "titulo": "título corto de la alerta",
      "diagnostico": "explicación técnica del cuello de botella",
      "recomendacionUpgrade": "recomendación de pieza reforzada o procedimiento"
    }
  ]
}

"categoria" y "componenteAplica" DEBEN ser exactamente uno de los valores listados (sin traducir, sin variantes). Guía de clasificación:
- Aceite de motor, filtros del motor (aire/aceite/combustible), bujías → categoria "motor", componenteAplica "motor"
- Líquido, pastillas y discos de freno → categoria "frenos", componenteAplica "frenos"
- Refrigerante → categoria "refrigeracion", componenteAplica "motor"
- Fluido de transmisión → categoria "transmision", componenteAplica "transmision"
- Fluido de diferencial → categoria "diferencial", componenteAplica "diferencial"
- Transfer case → categoria "diferencial", componenteAplica "transferCase"
- Rotación y reemplazo de neumáticos → categoria "neumaticos", componenteAplica "otro"
- Batería y sistema eléctrico → categoria "electrico", componenteAplica "otro"
- Filtro de cabina y chequeos generales → categoria "inspeccion", componenteAplica "otro"

Consideraciones:
- "intervaloKm" es obligatorio y numérico en todos los ítems.
- Adapta los intervalos al drivetrain (%s): AWD/4WD requieren servicio de diferencial y transfer case.
- Incluye los ítems esenciales: aceite de motor, filtros (aire, aceite, combustible, cabina), frenos, líquido de frenos, refrigerante, bujías, transmisión, batería, neumáticos.
- Para servicio severo (intervaloSeveroKm), considera condiciones de mucho polvo, remolque, tráfico pesado.
- Los intervalos deben ser realistas y basados en buenas prácticas de la industria.
- Asigna "confianza": "alta" para ítems estándar, "media" para ítems que dependen del uso, "baja" si hay incertidumbre.
- Usa "fuente": "ia" para todos los ítems.`,
		sanitizarCampoPrompt(config.Marca, 64), sanitizarCampoPrompt(config.Modelo, 64), config.Anio, sanitizarCampoPrompt(config.Trim, 64), sanitizarCampoPrompt(config.Drivetrain, 16),
		sanitizarCampoPrompt(config.MotorCodigo, 64), sanitizarCampoPrompt(config.TransCodigo, 64), extraSwap, sanitizarCampoPrompt(config.Drivetrain, 16),
	)
}

func construirPromptMoto(config shared.ConfigVehiculo) string {
	extraSwap := ""
	if config.MotorEsSwap || config.TransEsSwap {
		extraSwap = fmt.Sprintf(`
MOTOCICLETA MODIFICADA CON SWAP:
- Motor Swap: %t (Código actual: %s, Código OEM original: %s)
- Transmisión Swap: %t (Código actual: %s, Código OEM original: %s)
- Combustible: %s, Cilindrada: %s L, Cilindros: %s, Aspiración: %s
- Potencia estimada: %s HP, Torque estimado: %s Nm

INSTRUCCIÓN ESPECIAL DE INGENIERÍA PARA SWAPS EN MOTOCICLETA:
Evalúa la asimetría mecánica y cuellos de botella de este chasis frente al nuevo tren motriz según estos vectores:
1. "torqueDiferencial": Esfuerzo de par sobre kit de arrastre (cadena, piñón, corona) o transmisión final (correa/cardán).
2. "limiteTransmision": Fatiga de embrague y relación de caja frente al torque real.
3. "disipacionTermica": Capacidad del radiador / enfriamiento por aire-aceite ante mayor potencia.
4. "frenadoMasa": Capacidad de discos, pinzas y horquilla delantera OEM ante mayor velocidad/masa.
5. "alimentacionCombustible": Caudal de bomba o calibración de inyección/carburación para evitar mezcla pobre.
6. "soportesNvh": Torsión sobre anclajes adaptados del motor al chasis, basculante y alineación trasera.

En el JSON incluye ítems preventivos de vigilancia ("esVigilanciaSwap": true) como re-torqueo de anclajes de motor y basculante, inspección de desgaste de arrastre/transmisión final y temperatura de operación, además de "alertasIngenieria".
`,
			config.MotorEsSwap, sanitizarCampoPrompt(config.MotorCodigo, 64), sanitizarCampoPrompt(config.MotorOriginal, 64),
			config.TransEsSwap, sanitizarCampoPrompt(config.TransCodigo, 64), sanitizarCampoPrompt(config.TransOriginal, 64),
			sanitizarCampoPrompt(config.Combustible, 24), valorFloatStr(config.Cilindrada), valorIntStr(config.Cilindros), sanitizarCampoPrompt(config.Aspiracion, 24),
			valorIntStr(config.PotenciaHP), valorIntStr(config.TorqueNm),
		)
	}

	transSecundaria := sanitizarCampoPrompt(config.Drivetrain, 16)
	return fmt.Sprintf(`Eres un experto en mecánica e ingeniería de motocicletas. Genera un plan de mantenimiento preventivo realista para la siguiente motocicleta:

- Tipo de vehículo: Motocicleta
- Marca: %s
- Modelo: %s
- Año: %d
- Trim / Versión: %s
- Transmisión secundaria: %s
- Código de motor: %s
- Código de transmisión: %s
%s
Devuelve EXCLUSIVAMENTE un JSON válido (sin markdown, sin texto adicional) con esta estructura:

{
  "items": [
    {
      "id": "identificador-unico",
      "categoria": "motor | transmision | frenos | refrigeracion | diferencial | suspension | neumaticos | electrico | escape | inspeccion",
      "descripcion": "descripción clara del ítem",
      "componenteAplica": "motor | transmision | diferencial | transferCase | frenos | suspension | otro",
      "intervaloKm": 5000,
      "intervaloMeses": 6,
      "intervaloSeveroKm": 3000,
      "fuente": "ia",
      "confianza": "alta | media | baja",
      "esVigilanciaSwap": false
    }
  ],
  "alertasIngenieria": [
    {
      "id": "alerta-1",
      "vector": "torqueDiferencial | limiteTransmision | disipacionTermica | frenadoMasa | alimentacionCombustible | soportesNvh",
      "severidad": "alta | media | recomendacion",
      "componenteAfectado": "nombre del componente",
      "titulo": "título corto de la alerta",
      "diagnostico": "explicación técnica del cuello de botella",
      "recomendacionUpgrade": "recomendación de pieza reforzada o procedimiento"
    }
  ]
}

"categoria" y "componenteAplica" DEBEN ser exactamente uno de los valores listados (sin traducir, sin variantes). Guía de clasificación para motocicletas:
- Aceite de motor, filtro de aceite, filtro de aire, bujías, holgura/calibración de válvulas → categoria "motor", componenteAplica "motor"
- Limpieza/tensión/lubricación de cadena y kit de arrastre (piñón, corona, cadena) o inspección/cambio de correa o fluido de caja/embrague → categoria "transmision", componenteAplica "transmision"
- Cambio de aceite de grupo final si usa CARDAN → categoria "diferencial", componenteAplica "diferencial"
- Cambio de aceite de barras/horquillas y revisión de suspensión trasera → categoria "suspension", componenteAplica "suspension"
- Pastillas, discos y líquido de frenos → categoria "frenos", componenteAplica "frenos"
- Refrigerante (si aplica a este modelo) → categoria "refrigeracion", componenteAplica "motor"
- Neumáticos (presión, desgaste y reemplazo) → categoria "neumaticos", componenteAplica "otro"
- Batería, estator/regulador y luces → categoria "electrico", componenteAplica "otro"
- Inspección general de cableado/guayas, tornillería y rodamientos de dirección → categoria "inspeccion", componenteAplica "otro"

Consideraciones clave:
- NO incluyas ítems exclusivos de automóvil (climatización de habitáculo ni rotación entre cuatro ruedas).
- Adapta el servicio de transmisión secundaria a %s: CADENA requiere lubricación/tensión frecuente (p.ej. 500 km) y cambio de kit de arrastre; CORREA requiere inspección periódica; CARDAN requiere cambio de aceite de grupo final.
- Si es una motocicleta refrigerada por aire/aceite o eléctrica, adapta los ítems (omite refrigerante o aceite de motor si es 100%% eléctrica).
- "intervaloKm" es obligatorio (>= 300) y numérico en todos los ítems.
- Asigna "confianza": "alta" | "media" | "baja" y "fuente": "ia" en todos los ítems.`,
		sanitizarCampoPrompt(config.Marca, 64), sanitizarCampoPrompt(config.Modelo, 64), config.Anio, sanitizarCampoPrompt(config.Trim, 64),
		transSecundaria, sanitizarCampoPrompt(config.MotorCodigo, 64), sanitizarCampoPrompt(config.TransCodigo, 64), extraSwap, transSecundaria,
	)
}

// planFallback genera un plan de mantenimiento genérico cuando no hay API key
// o la llamada a Gemini falla. Incluye los ítems más comunes con intervalos estándar
// e ítems de vigilancia y alertas de ingeniería si el vehículo tiene swaps.
func planFallback(config shared.ConfigVehiculo) *shared.PlanMantenimiento {
	if strings.EqualFold(config.TipoVehiculo, "motocicleta") {
		return planFallbackMoto(config)
	}
	meses12 := 12
	meses24 := 24
	meses6 := 6
	kmSevero5k := 5000
	kmSevero10k := 10000
	kmSevero15k := 15000

	kmTransmision := 60000
	mesesTransmision := meses24
	if config.MotorEsSwap || config.TransEsSwap {
		kmTransmision = 25000
		mesesTransmision = meses12
	}

	items := []shared.ItemMantenimiento{
		{
			ID:                "aceite-motor",
			Categoria:         "motor",
			Descripcion:       "Cambio de aceite de motor y filtro",
			ComponenteAplica:  "motor",
			IntervaloKm:       10000,
			IntervaloMeses:    &meses12,
			IntervaloSeveroKm: &kmSevero5k,
			Fuente:            "ia",
			Confianza:         "alta",
		},
		{
			ID:                "filtro-aire",
			Categoria:         "motor",
			Descripcion:       "Reemplazo de filtro de aire del motor",
			ComponenteAplica:  "motor",
			IntervaloKm:       20000,
			IntervaloMeses:    &meses24,
			IntervaloSeveroKm: &kmSevero10k,
			Fuente:            "ia",
			Confianza:         "alta",
		},
		{
			ID:               "filtro-cabina",
			Categoria:        "inspeccion",
			Descripcion:      "Reemplazo de filtro de cabina (aire acondicionado)",
			ComponenteAplica: "otro",
			IntervaloKm:      20000,
			IntervaloMeses:   &meses12,
			Fuente:           "ia",
			Confianza:        "media",
		},
		{
			ID:                "frenos-pastillas",
			Categoria:         "frenos",
			Descripcion:       "Inspección y posible reemplazo de pastillas de freno",
			ComponenteAplica:  "frenos",
			IntervaloKm:       30000,
			IntervaloMeses:    &meses24,
			IntervaloSeveroKm: &kmSevero15k,
			Fuente:            "ia",
			Confianza:         "media",
		},
		{
			ID:               "frenos-fluido",
			Categoria:        "frenos",
			Descripcion:      "Cambio de líquido de frenos",
			ComponenteAplica: "frenos",
			IntervaloKm:      40000,
			IntervaloMeses:   &meses24,
			Fuente:           "ia",
			Confianza:        "alta",
		},
		{
			ID:               "refrigerante",
			Categoria:        "refrigeracion",
			Descripcion:      "Inspección y cambio de refrigerante",
			ComponenteAplica: "motor",
			IntervaloKm:      40000,
			IntervaloMeses:   &meses24,
			Fuente:           "ia",
			Confianza:        "alta",
		},
		{
			ID:               "bujias",
			Categoria:        "motor",
			Descripcion:      "Reemplazo de bujías de encendido",
			ComponenteAplica: "motor",
			IntervaloKm:      60000,
			IntervaloMeses:   &meses24,
			Fuente:           "ia",
			Confianza:        "media",
		},
		{
			ID:               "transmision-fluido",
			Categoria:        "transmision",
			Descripcion:      "Cambio de fluido de transmisión (sintético)",
			ComponenteAplica: "transmision",
			IntervaloKm:      kmTransmision,
			IntervaloMeses:   &mesesTransmision,
			Fuente:           "ia",
			Confianza:        "media",
		},
		{
			ID:               "neumaticos-rotacion",
			Categoria:        "neumaticos",
			Descripcion:      "Rotación de neumáticos",
			ComponenteAplica: "otro",
			IntervaloKm:      10000,
			IntervaloMeses:   &meses6,
			Fuente:           "ia",
			Confianza:        "alta",
		},
		{
			ID:               "bateria",
			Categoria:        "electrico",
			Descripcion:      "Inspección de batería y terminales",
			ComponenteAplica: "otro",
			IntervaloKm:      20000,
			IntervaloMeses:   &meses12,
			Fuente:           "ia",
			Confianza:        "media",
		},
	}

	// Si es AWD o 4WD o RWD con swap, agregar servicio de diferencial
	kmDiferencial := 60000
	mesesDiferencial := meses24
	if config.MotorEsSwap || config.TransEsSwap {
		kmDiferencial = 25000
		mesesDiferencial = meses12
	}

	if config.Drivetrain == "AWD" || config.Drivetrain == "4WD" || (config.Drivetrain == "RWD" && (config.MotorEsSwap || config.TransEsSwap)) {
		items = append(items, shared.ItemMantenimiento{
			ID:               "diferencial-fluido",
			Categoria:        "diferencial",
			Descripcion:      "Cambio de fluido de diferencial (extrema presión / LSD)",
			ComponenteAplica: "diferencial",
			IntervaloKm:      kmDiferencial,
			IntervaloMeses:   &mesesDiferencial,
			Fuente:           "ia",
			Confianza:        "media",
		})
	}
	if config.Drivetrain == "AWD" || config.Drivetrain == "4WD" {
		items = append(items, shared.ItemMantenimiento{
			ID:               "transfer-case",
			Categoria:        "diferencial",
			Descripcion:      "Cambio de fluido de transfer case",
			ComponenteAplica: "transferCase",
			IntervaloKm:      kmDiferencial,
			IntervaloMeses:   &mesesDiferencial,
			Fuente:           "ia",
			Confianza:        "media",
		})
	}

	var alertas []shared.AlertaIngenieria
	if config.MotorEsSwap || config.TransEsSwap {
		// Ítems de vigilancia swap
		items = append(items, shared.ItemMantenimiento{
			ID:               "swap-tapon-magnetico",
			Categoria:        "transmision",
			Descripcion:      "Inspección de tapón magnético en transmisión y diferencial (búsqueda de virutas)",
			ComponenteAplica: "transmision",
			IntervaloKm:      15000,
			IntervaloMeses:   &meses12,
			EsVigilanciaSwap: true,
			Fuente:           "ia",
			Confianza:        "alta",
		})
		items = append(items, shared.ItemMantenimiento{
			ID:               "swap-retorqueo-soportes",
			Categoria:        "inspeccion",
			Descripcion:      "Re-torqueo de soportes de motor, transmisión, cardán y subchasis",
			ComponenteAplica: "otro",
			IntervaloKm:      10000,
			IntervaloMeses:   &meses6,
			EsVigilanciaSwap: true,
			Fuente:           "ia",
			Confianza:        "alta",
		})
		items = append(items, shared.ItemMantenimiento{
			ID:               "swap-inspeccion-semiejes",
			Categoria:        "suspension",
			Descripcion:      "Inspección de juntas homocinéticas, crucetas y bujes de tren trasero",
			ComponenteAplica: "diferencial",
			IntervaloKm:      15000,
			IntervaloMeses:   &meses12,
			EsVigilanciaSwap: true,
			Fuente:           "ia",
			Confianza:        "alta",
		})

		if strings.Contains(strings.ToLower(config.Aspiracion), "turbo") || strings.Contains(strings.ToLower(config.Aspiracion), "supercharger") {
			items = append(items, shared.ItemMantenimiento{
				ID:               "swap-lineas-presion",
				Categoria:        "inspeccion",
				Descripcion:      "Inspección de mangueras de intercooler, abrazaderas y líneas de combustible",
				ComponenteAplica: "motor",
				IntervaloKm:      10000,
				IntervaloMeses:   &meses6,
				EsVigilanciaSwap: true,
				Fuente:           "ia",
				Confianza:        "alta",
			})
		}

		// Alertas de ingeniería para el swap
		alertas = append(alertas, shared.AlertaIngenieria{
			ID:                   "alerta-diff",
			Vector:               "torqueDiferencial",
			Severidad:            "alta",
			ComponenteAfectado:   "Diferencial y Semiejes",
			Titulo:               "Sobrecarga de par torsional sobre diferencial original",
			Diagnostico:          "El incremento de torque del motor actual somete a esfuerzo severo los semiejes y la relación piñón-corona diseñados para el motor OEM.",
			RecomendacionUpgrade: "Inspeccionar limalla en tapón magnético y evaluar upgrade a diferencial LSD reforzado.",
		})
		alertas = append(alertas, shared.AlertaIngenieria{
			ID:                   "alerta-soportes",
			Vector:               "soportesNvh",
			Severidad:            "media",
			ComponenteAfectado:   "Soportes de motor y subchasis",
			Titulo:               "Fatiga en soportes adaptadores y bujes",
			Diagnostico:          "Las patas de motor adaptadas transmiten mayor vibración y torsión al subchasis delantero.",
			RecomendacionUpgrade: "Re-torqueo periódico y uso de bujes de poliuretano de dureza intermedia.",
		})
		alertas = append(alertas, shared.AlertaIngenieria{
			ID:                   "alerta-termica",
			Vector:               "disipacionTermica",
			Severidad:            "media",
			ComponenteAfectado:   "Sistema de Refrigeración",
			Titulo:               "Disipación térmica en vano motor",
			Diagnostico:          "Mayor densidad de potencia requiere controlar picos de temperatura en aceite y refrigerante.",
			RecomendacionUpgrade: "Radiador de aluminio de mayor capacidad y líquido refrigerante de alto rendimiento.",
		})
	}

	return &shared.PlanMantenimiento{
		ID:                uuid.NewString(),
		Config:            config,
		Version:           1,
		FechaGeneracion:   time.Now(),
		Items:             items,
		AlertasIngenieria: alertas,
	}
}

func planFallbackMoto(config shared.ConfigVehiculo) *shared.PlanMantenimiento {
	mes1 := 1
	meses6 := 6
	meses12 := 12
	meses24 := 24
	meses48 := 48
	kmSevero300 := 300
	kmSevero3k := 3000
	kmSevero6k := 6000
	kmSevero10k := 10000
	kmSevero15k := 15000

	items := []shared.ItemMantenimiento{
		{
			ID:                "aceite-motor",
			Categoria:         "motor",
			Descripcion:       "Cambio de aceite de motor y filtro",
			ComponenteAplica:  "motor",
			IntervaloKm:       5000,
			IntervaloMeses:    &meses6,
			IntervaloSeveroKm: &kmSevero3k,
			Fuente:            "ia",
			Confianza:         "alta",
		},
		{
			ID:                "filtro-aire",
			Categoria:         "motor",
			Descripcion:       "Limpieza o reemplazo de filtro de aire",
			ComponenteAplica:  "motor",
			IntervaloKm:       12000,
			IntervaloMeses:    &meses12,
			IntervaloSeveroKm: &kmSevero6k,
			Fuente:            "ia",
			Confianza:         "alta",
		},
		{
			ID:               "bujias",
			Categoria:        "motor",
			Descripcion:      "Inspección y reemplazo de bujías",
			ComponenteAplica: "motor",
			IntervaloKm:      15000,
			IntervaloMeses:   &meses24,
			Fuente:           "ia",
			Confianza:        "media",
		},
		{
			ID:               "calibracion-valvulas",
			Categoria:        "motor",
			Descripcion:      "Inspección y ajuste de holgura de válvulas",
			ComponenteAplica: "motor",
			IntervaloKm:      24000,
			IntervaloMeses:   &meses24,
			Fuente:           "ia",
			Confianza:        "media",
		},
		{
			ID:                "frenos-pastillas",
			Categoria:         "frenos",
			Descripcion:       "Inspección y reemplazo de pastillas y discos de freno",
			ComponenteAplica:  "frenos",
			IntervaloKm:       15000,
			IntervaloMeses:    &meses12,
			IntervaloSeveroKm: &kmSevero10k,
			Fuente:            "ia",
			Confianza:         "media",
		},
		{
			ID:               "frenos-fluido",
			Categoria:        "frenos",
			Descripcion:      "Cambio de líquido de frenos",
			ComponenteAplica: "frenos",
			IntervaloKm:      24000,
			IntervaloMeses:   &meses24,
			Fuente:           "ia",
			Confianza:        "alta",
		},
		{
			ID:               "horquillas-suspension",
			Categoria:        "suspension",
			Descripcion:      "Cambio de aceite de horquillas y revisión de retenes",
			ComponenteAplica: "suspension",
			IntervaloKm:      20000,
			IntervaloMeses:   &meses24,
			Fuente:           "ia",
			Confianza:        "media",
		},
		{
			ID:               "refrigerante",
			Categoria:        "refrigeracion",
			Descripcion:      "Inspección y cambio de refrigerante (si aplica)",
			ComponenteAplica: "motor",
			IntervaloKm:      24000,
			IntervaloMeses:   &meses24,
			Fuente:           "ia",
			Confianza:        "media",
		},
		{
			ID:               "bateria",
			Categoria:        "electrico",
			Descripcion:      "Revisión de batería y sistema de carga",
			ComponenteAplica: "otro",
			IntervaloKm:      15000,
			IntervaloMeses:   &meses12,
			Fuente:           "ia",
			Confianza:        "media",
		},
	}

	switch strings.ToUpper(strings.TrimSpace(config.Drivetrain)) {
	case "CORREA":
		items = append(items,
			shared.ItemMantenimiento{
				ID:               "correa-inspeccion",
				Categoria:        "transmision",
				Descripcion:      "Inspección de tensión y desgaste de correa de transmisión",
				ComponenteAplica: "transmision",
				IntervaloKm:      10000,
				IntervaloMeses:   &meses12,
				Fuente:           "ia",
				Confianza:        "alta",
			},
			shared.ItemMantenimiento{
				ID:               "correa-reemplazo",
				Categoria:        "transmision",
				Descripcion:      "Reemplazo de correa de transmisión secundaria",
				ComponenteAplica: "transmision",
				IntervaloKm:      40000,
				IntervaloMeses:   &meses48,
				Fuente:           "ia",
				Confianza:        "media",
			},
		)
	case "CARDAN":
		items = append(items, shared.ItemMantenimiento{
			ID:               "cardan-fluido",
			Categoria:        "diferencial",
			Descripcion:      "Cambio de aceite de transmisión final (cardán)",
			ComponenteAplica: "diferencial",
			IntervaloKm:      20000,
			IntervaloMeses:   &meses24,
			Fuente:           "ia",
			Confianza:        "alta",
		})
	default:
		items = append(items,
			shared.ItemMantenimiento{
				ID:                "cadena-lubricacion",
				Categoria:         "transmision",
				Descripcion:       "Limpieza, tensión y lubricación de cadena de transmisión",
				ComponenteAplica:  "transmision",
				IntervaloKm:       500,
				IntervaloMeses:    &mes1,
				IntervaloSeveroKm: &kmSevero300,
				Fuente:            "ia",
				Confianza:         "alta",
			},
			shared.ItemMantenimiento{
				ID:                "kit-arrastre",
				Categoria:         "transmision",
				Descripcion:       "Inspección y reemplazo de kit de arrastre (piñón, corona y cadena)",
				ComponenteAplica:  "transmision",
				IntervaloKm:       20000,
				IntervaloMeses:    &meses24,
				IntervaloSeveroKm: &kmSevero15k,
				Fuente:            "ia",
				Confianza:         "media",
			},
		)
	}

	var alertas []shared.AlertaIngenieria
	if config.MotorEsSwap || config.TransEsSwap {
		items = append(items,
			shared.ItemMantenimiento{
				ID:               "swap-retorqueo-moto",
				Categoria:        "inspeccion",
				Descripcion:      "Re-torqueo de anclajes de motor, basculante y alineación de eje trasero",
				ComponenteAplica: "otro",
				IntervaloKm:      5000,
				IntervaloMeses:   &meses6,
				EsVigilanciaSwap: true,
				Fuente:           "ia",
				Confianza:        "alta",
			},
		)
		alertas = append(alertas, shared.AlertaIngenieria{
			ID:                   "alerta-arrastre-moto",
			Vector:               "torqueDiferencial",
			Severidad:            "alta",
			ComponenteAfectado:   "Transmisión secundaria / Arrastre",
			Titulo:               "Mayor exigencia torsional sobre kit de arrastre",
			Diagnostico:          "El incremento de potencia y torque acelera el estiramiento de la cadena y el desgaste de piñón/corona.",
			RecomendacionUpgrade: "Usar cadena sellada reforzada (O-Ring / X-Ring paso adecuado) y verificar tensión periódicamente.",
		})
	}

	return &shared.PlanMantenimiento{
		ID:                uuid.NewString(),
		Config:            config,
		Version:           1,
		FechaGeneracion:   time.Now(),
		Items:             items,
		AlertasIngenieria: alertas,
	}
}
