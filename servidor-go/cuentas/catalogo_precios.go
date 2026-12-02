package cuentas

// OfertaPlan es la configuración cobrable de un plan+ciclo.
type OfertaPlan struct {
	// Monto en COP en unidades mayores (Mercado Pago NO usa centavos:
	// 14900 = $14.900 COP).
	Monto float64
	// Frequency es la cantidad de meses entre cobros (auto_recurring
	// de Mercado Pago: frequency + frequency_type "months").
	Frequency int
}

// catalogo es la ÚNICA fuente de verdad de precios (server-side): el
// cliente jamás envía montos — solo plan+ciclo, y el servidor resuelve
// cuánto cobrar. Coincide con CatalogoPlanes de la app (display-only).
var catalogo = map[string]OfertaPlan{
	PlanPlus + "|" + CicloMensual:  {Monto: 14900, Frequency: 1},
	PlanPlus + "|" + CicloAnual:    {Monto: 119000, Frequency: 12},
	PlanTallerPro + "|" + CicloMensual: {Monto: 59900, Frequency: 1},
	PlanTallerPro + "|" + CicloAnual:   {Monto: 549000, Frequency: 12},
}

// CatalogoPlanes resuelve la oferta de un plan+ciclo (false si no existe).
func CatalogoPlanes(plan, ciclo string) (OfertaPlan, bool) {
	oferta, ok := catalogo[plan+"|"+ciclo]
	return oferta, ok
}

// productosTienda mapea los IDs de producto de Google Play / App Store
// (idénticos en ambas tiendas) a plan+ciclo. Configurados en Play Console
// y App Store Connect.
var productosTienda = map[string]string{
	"carmain.plus.mensual":   PlanPlus + "|" + CicloMensual,
	"carmain.plus.anual":     PlanPlus + "|" + CicloAnual,
	"carmain.taller.mensual": PlanTallerPro + "|" + CicloMensual,
	"carmain.taller.anual":   PlanTallerPro + "|" + CicloAnual,
}

// PlanPorProductoTienda resuelve plan+ciclo desde el producto comprado en
// tienda (false si el producto no es de CarMain).
func PlanPorProductoTienda(productoID string) (plan, ciclo string, ok bool) {
	combo, existe := productosTienda[productoID]
	if !existe {
		return "", "", false
	}
	for i := 0; i < len(combo); i++ {
		if combo[i] == '|' {
			return combo[:i], combo[i+1:], true
		}
	}
	return "", "", false
}
