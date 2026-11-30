package biblioteca

import (
	"crypto/sha256"
	"fmt"
	"sync"
	"time"

	"github.com/carmain/servidor-go/shared"
)

const maxCacheEntries = 500

type entryPlan struct {
	plan       *shared.PlanMantenimiento
	ultimoUso  time.Time
}

// Cache almacena planes de mantenimiento en memoria con cota máxima (LRU).
type Cache struct {
	planes map[string]*entryPlan
	mu     sync.RWMutex
}

var cacheGlobal = &Cache{
	planes: make(map[string]*entryPlan),
}

// Coalescer agrupa peticiones concurrentes para la misma clave (singleflight sin deps).
type Coalescer[T any] struct {
	mu    sync.Mutex
	calls map[string]*coalesceCall[T]
}

type coalesceCall[T any] struct {
	wg  sync.WaitGroup
	val T
	err error
}

func NewCoalescer[T any]() *Coalescer[T] {
	return &Coalescer[T]{calls: make(map[string]*coalesceCall[T])}
}

func (g *Coalescer[T]) Do(key string, fn func() (T, error)) (T, error) {
	g.mu.Lock()
	if c, ok := g.calls[key]; ok {
		g.mu.Unlock()
		c.wg.Wait()
		return c.val, c.err
	}
	c := &coalesceCall[T]{}
	c.wg.Add(1)
	g.calls[key] = c
	g.mu.Unlock()

	c.val, c.err = fn()
	c.wg.Done()

	g.mu.Lock()
	delete(g.calls, key)
	g.mu.Unlock()

	return c.val, c.err
}

// generarClave produce una clave hash determinista para una configuración completa de vehículo.
func generarClave(c shared.ConfigVehiculo) string {
	tipo := normalizarTipoVehiculo(c.TipoVehiculo)
	if tipo == "" {
		tipo = "automovil"
	}
	raw := fmt.Sprintf("%s|%s|%s|%d|%s|%s|%s|%s|%t|%s|%t|%s|%s|%.2f|%d|%s|%d|%d|%s|%d",
		tipo, c.Marca, c.Modelo, c.Anio, c.Trim, c.Drivetrain, c.MotorCodigo, c.TransCodigo,
		c.MotorEsSwap, c.MotorOriginal, c.TransEsSwap, c.TransOriginal,
		c.Combustible, valorFloat(c.Cilindrada), valorInt(c.Cilindros), c.Aspiracion,
		valorInt(c.PotenciaHP), valorInt(c.TorqueNm), c.TransTipo, valorInt(c.TransMarchas))
	h := sha256.Sum256([]byte(raw))
	return fmt.Sprintf("%x", h)
}

func valorInt(p *int) int {
	if p == nil {
		return 0
	}
	return *p
}

func valorFloat(p *float64) float64 {
	if p == nil {
		return 0
	}
	return *p
}

// Get busca un plan en cache por configuración de vehículo.
func (c *Cache) Get(config shared.ConfigVehiculo) *shared.PlanMantenimiento {
	clave := generarClave(config)

	c.mu.Lock()
	defer c.mu.Unlock()
	ent, ok := c.planes[clave]
	if !ok {
		return nil
	}
	ent.ultimoUso = time.Now()
	return ent.plan
}

// Set guarda un plan en cache indexado por la configuración, aplicando tope LRU.
func (c *Cache) Set(config shared.ConfigVehiculo, plan *shared.PlanMantenimiento) {
	clave := generarClave(config)

	c.mu.Lock()
	defer c.mu.Unlock()
	c.planes[clave] = &entryPlan{plan: plan, ultimoUso: time.Now()}
	if len(c.planes) > maxCacheEntries {
		var oldestKey string
		var oldestTime time.Time
		first := true
		for k, v := range c.planes {
			if first || v.ultimoUso.Before(oldestTime) {
				oldestKey = k
				oldestTime = v.ultimoUso
				first = false
			}
		}
		if oldestKey != "" {
			delete(c.planes, oldestKey)
		}
	}
}

// Eliminar remueve un plan del cache por su configuración.
func (c *Cache) Eliminar(config shared.ConfigVehiculo) {
	clave := generarClave(config)

	c.mu.Lock()
	defer c.mu.Unlock()
	delete(c.planes, clave)
}

// GetCache devuelve la instancia global de cache.
func GetCache() *Cache {
	return cacheGlobal
}
