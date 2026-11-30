import { fetchSesion, enviarPropuesta, ApiError } from './api';
import {
  SesionPublicaRespuesta,
  SnapshotItemPlan,
  EstadoItem,
  PropuestaItemRealizado,
  CategoriaMantenimiento,
  TipoComponente,
} from './types';
import {
  calcularEstadoItem,
  formatearKm,
  formatearCop,
  formatearNumero,
  intervaloEfectivoKm,
  intervaloEfectivoMeses,
} from './estado';

interface AppState {
  codigoOToken: string | null;
  cargando: boolean;
  error: string | null;
  sesion: SesionPublicaRespuesta | null;
  tab: 'plan' | 'historial' | 'alertas';
  filtroEstado: 'todos' | EstadoItem;
  busqueda: string;
  itemsSeleccionados: Map<string, PropuestaItemRealizado>;
  // Modal de propuesta
  modalAbierto: boolean;
  propuestaEnviando: boolean;
  propuestaExito: boolean;
  propuestaError: string | null;
  // Campos del formulario
  kmServicio: number | '';
  fechaServicio: string;
  taller: string;
  mecanico: string;
  costo: number | null;
  costoTexto: string;
  notas: string;
  // Formulario ítem extra
  mostrarFormExtra: boolean;
  extraCategoria: CategoriaMantenimiento;
  extraComponente: TipoComponente;
  extraDescripcion: string;
}

const state: AppState = {
  codigoOToken: null,
  cargando: false,
  error: null,
  sesion: null,
  tab: 'plan',
  filtroEstado: 'todos',
  busqueda: '',
  itemsSeleccionados: new Map(),
  modalAbierto: false,
  propuestaEnviando: false,
  propuestaExito: false,
  propuestaError: null,
  kmServicio: '',
  fechaServicio: new Date().toISOString().split('T')[0],
  taller: '',
  mecanico: '',
  costo: null,
  costoTexto: '',
  notas: '',
  mostrarFormExtra: false,
  extraCategoria: 'motor',
  extraComponente: 'motor',
  extraDescripcion: '',
};

const appEl = document.getElementById('app')!;

function inicializarDesdeUrl() {
  const params = new URLSearchParams(window.location.search);
  const token = params.get('s') || params.get('token');
  const codigo = params.get('c') || params.get('codigo');

  // S-15: el token/código es una credencial bearer — no debe quedar en el
  // historial del navegador ni ser visible en la barra de dirección.
  // Se conserva en memoria (state) y se limpia la URL inmediatamente.
  if (token || codigo) {
    window.history.replaceState({}, '', window.location.pathname);
  }

  if (token) {
    state.codigoOToken = token;
    cargarSesion(token);
  } else if (codigo) {
    state.codigoOToken = codigo;
    cargarSesion(codigo);
  } else {
    // Revisar pathname por si viene en formato /m/:codigo
    const pathParts = window.location.pathname.split('/').filter(Boolean);
    const mIdx = pathParts.indexOf('m');
    if (mIdx !== -1 && pathParts[mIdx + 1]) {
      const codeOrTok = pathParts[mIdx + 1];
      state.codigoOToken = codeOrTok;
      cargarSesion(codeOrTok);
    } else {
      render();
    }
  }
}

let eventosSource: EventSource | null = null;
let ultimaVerificacionMs = 0;
let verificandoEstado = false;

function detenerMonitorSesion() {
  if (eventosSource) {
    eventosSource.close();
    eventosSource = null;
  }
}

function revocarAccesoEnWeb(mensaje: string) {
  detenerMonitorSesion();
  if (!state.sesion && state.error === mensaje) return;
  state.sesion = null;
  state.modalAbierto = false;
  state.propuestaEnviando = false;
  state.propuestaExito = false;
  state.propuestaError = null;
  state.itemsSeleccionados.clear();
  state.error = mensaje;
  render();
}

async function verificarEstadoSesion() {
  if (!state.sesion || !state.codigoOToken || verificandoEstado) return;
  const ahora = Date.now();
  if (ahora - ultimaVerificacionMs < 2500) return;
  ultimaVerificacionMs = ahora;
  verificandoEstado = true;
  try {
    await fetchSesion(state.codigoOToken);
  } catch (err: any) {
    if (err instanceof ApiError && err.status === 404) {
      revocarAccesoEnWeb('El propietario revocó el acceso a esta ficha o la sesión expiró.');
    }
  } finally {
    verificandoEstado = false;
  }
}

function iniciarMonitorSesion(codigoOToken: string) {
  detenerMonitorSesion();
  if (typeof EventSource === 'undefined') return;

  const source = new EventSource(`/api/sesion/${encodeURIComponent(codigoOToken)}/eventos`);
  eventosSource = source;

  source.addEventListener('revocada', () => {
    revocarAccesoEnWeb('El propietario revocó el acceso a esta ficha.');
  });

  source.addEventListener('expirada', () => {
    revocarAccesoEnWeb('La sesión de acceso ha expirado.');
  });

  source.addEventListener('error', () => {
    verificarEstadoSesion();
  });
}

async function cargarSesion(codigoOToken: string) {
  detenerMonitorSesion();
  state.cargando = true;
  state.error = null;
  render();

  try {
    const sesion = await fetchSesion(codigoOToken);
    state.sesion = sesion;
    state.kmServicio = sesion.snapshot.vehiculo.kilometrajeActual;
    state.cargando = false;
    render();
    iniciarMonitorSesion(codigoOToken);
  } catch (err: any) {
    state.cargando = false;
    if (err instanceof ApiError) {
      state.error = err.message;
    } else {
      state.error = 'No se pudo conectar con el servidor. Verifica tu conexión.';
    }
    render();
  }
}

function formatearTiempoRestante(expiraIso: string): string {
  const expira = new Date(expiraIso);
  const diff = expira.getTime() - Date.now();
  if (diff <= 0) return 'Expirada';
  const mins = Math.floor(diff / 60000);
  if (mins < 60) return `Expira en ${mins}m`;
  const horas = Math.floor(mins / 60);
  if (horas < 24) return `Expira en ${horas}h ${mins % 60}m`;
  const dias = Math.floor(horas / 24);
  return `Expira en ${dias}d`;
}

function esc(val: unknown): string {
  return String(val ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

function safeClass(val: unknown, allowed: readonly string[], fallback: string): string {
  const s = String(val ?? '');
  return allowed.includes(s) ? s : fallback;
}

function generarUuidV4(): string {
  if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') {
    return crypto.randomUUID();
  }
  const bytes = new Uint8Array(16);
  if (typeof crypto !== 'undefined' && typeof crypto.getRandomValues === 'function') {
    crypto.getRandomValues(bytes);
  }
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  const hex = Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('');
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}

function toggleItemPlan(item: SnapshotItemPlan) {
  if (state.itemsSeleccionados.has(item.id)) {
    state.itemsSeleccionados.delete(item.id);
  } else {
    state.itemsSeleccionados.set(item.id, {
      itemId: item.id,
      categoria: item.categoria,
      componenteAplica: item.componenteAplica,
      descripcion: item.descripcion,
    });
  }
  render();
}

function eliminarItemSeleccionado(id: string) {
  state.itemsSeleccionados.delete(id);
  render();
}

function agregarItemExtra() {
  const desc = state.extraDescripcion.trim();
  if (!desc) return;
  const extraId = `extra-${Date.now()}`;
  state.itemsSeleccionados.set(extraId, {
    categoria: state.extraCategoria,
    componenteAplica: state.extraComponente,
    descripcion: desc,
  });
  state.extraDescripcion = '';
  state.mostrarFormExtra = false;
  render();
}

async function enviarReporteServicio() {
  if (!state.sesion || !state.codigoOToken) return;

  const km = typeof state.kmServicio === 'number' ? state.kmServicio : Number(state.kmServicio);
  if (isNaN(km) || km < 0) {
    state.propuestaError = 'Ingresa un kilometraje válido.';
    render();
    return;
  }

  const kmActualSnapshot = state.sesion.snapshot.vehiculo.kilometrajeActual;
  if (km < kmActualSnapshot) {
    state.propuestaError = `El kilometraje (${formatearKm(km)}) no puede ser menor al actual (${formatearKm(kmActualSnapshot)}).`;
    render();
    return;
  }

  if (state.itemsSeleccionados.size === 0) {
    state.propuestaError = 'Debes marcar o agregar al menos un trabajo realizado.';
    render();
    return;
  }

  state.propuestaEnviando = true;
  state.propuestaError = null;
  render();

  try {
    const itemsRealizados = Array.from(state.itemsSeleccionados.values());
    const payload = {
      schema: 1,
      id: generarUuidV4(),
      creadaEn: new Date().toISOString(),
      mecanico: {
        taller: state.taller.trim() || undefined,
        nombre: state.mecanico.trim() || undefined,
      },
      kilometraje: km,
      fecha: state.fechaServicio,
      costo: state.costo ?? undefined,
      moneda: 'COP',
      notas: state.notas.trim() || undefined,
      itemsRealizados,
    };

    await enviarPropuesta(state.codigoOToken, payload);
    state.propuestaEnviando = false;
    state.propuestaExito = true;
    render();
  } catch (err: any) {
    state.propuestaEnviando = false;
    if (err instanceof ApiError && err.status === 404) {
      revocarAccesoEnWeb('El propietario revocó el acceso a esta ficha o la sesión expiró.');
      return;
    }
    if (err instanceof ApiError) {
      state.propuestaError = err.message;
    } else {
      state.propuestaError = 'Error al enviar el reporte. Verifica tu conexión e inténtalo de nuevo.';
    }
    render();
  }
}

// ----------------------------------------------------
// Iconos SVG inline discretos (monocromos, trazo fino)
// ----------------------------------------------------

const svgIcon = {
  lock: `<svg width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="11" width="18" height="11" rx="2"/><path d="M7 11V7a5 5 0 0 1 10 0v4"/></svg>`,
  search: `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="11" cy="11" r="8"/><path d="m21 21-4.3-4.3"/></svg>`,
  check: `<svg width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"><path d="M20 6 9 17l-5-5"/></svg>`,
  checkLg: `<svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M20 6 9 17l-5-5"/></svg>`,
  close: `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M18 6 6 18"/><path d="m6 6 12 12"/></svg>`,
  alert: `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="10"/><line x1="12" y1="8" x2="12" y2="12"/><line x1="12" y1="16" x2="12.01" y2="16"/></svg>`,
  wrench: `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M14.7 6.3a1 1 0 0 0 0 1.4l1.6 1.6a1 1 0 0 0 1.4 0l3.77-3.77a6 6 0 0 1-7.94 7.94l-6.91 6.91a2.12 2.12 0 0 1-3-3l6.91-6.91a6 6 0 0 1 7.94-7.94l-3.76 3.76z"/></svg>`,
  plus: `<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 5v14"/><path d="M5 12h14"/></svg>`,
};

function renderTopBar(subtitulo: string, soloLectura = false): string {
  return `
    <header class="top-bar">
      <div class="top-bar-inner">
        <div class="brand">
          <div class="brand-mark">C</div>
          <div>
            <div class="brand-title">CarMain · Taller</div>
            <div class="brand-sub">${esc(subtitulo)}</div>
          </div>
        </div>
        ${soloLectura ? `<div class="badge-readonly">${svgIcon.lock}<span>Solo lectura</span></div>` : ''}
      </div>
    </header>
  `;
}

// ----------------------------------------------------
// Componentes de Renderizado HTML
// ----------------------------------------------------

function renderIngreso(): string {
  return `
    ${renderTopBar('Portal de taller')}
    <div class="container container-narrow">
      <div class="card ingreso-card">
        <h2 class="ingreso-title">Ficha del vehículo</h2>
        <p class="ingreso-desc">
          Ingresa el código de 6 caracteres compartido por el propietario.
        </p>

        <form id="form-ingreso">
          <input
            id="input-codigo"
            type="text"
            maxlength="6"
            placeholder="7X9K2A"
            class="codigo-input tabular"
            autocomplete="off"
            autocapitalize="characters"
            spellcheck="false"
            required
          />

          <button type="submit" class="btn btn-primary btn-block">
            Ver ficha técnica
          </button>
        </form>

        <p style="margin-top: 20px; font-size: 12.5px; color: var(--text-muted);">
          Pídeselo al dueño desde su app en "Compartir con taller".
        </p>
      </div>
    </div>
  `;
}

function renderCargando(): string {
  return `
    ${renderTopBar('Cargando ficha...')}
    <div class="container container-narrow" style="text-align: center; padding-top: 72px;">
      <div class="spinner"></div>
      <p style="color: var(--text-muted); font-size: 14px;">Cargando ficha del vehículo...</p>
    </div>
  `;
}

function renderError(): string {
  return `
    ${renderTopBar('Portal de taller')}
    <div class="container container-narrow">
      <div class="card ingreso-card">
        <div style="color: var(--warn); display: inline-flex; margin-bottom: 10px;">
          ${svgIcon.alert}
        </div>
        <h2 class="ingreso-title">No se pudo abrir la ficha</h2>
        <p class="ingreso-desc" style="margin-bottom: 22px;">
          ${esc(state.error || 'La sesión no existe o ha expirado.')}
        </p>

        <div style="display: flex; gap: 10px; justify-content: center;">
          <button id="btn-reintentar" class="btn btn-primary" style="flex: 1;">
            Reintentar
          </button>
          <button id="btn-otro-codigo" class="btn btn-secondary" style="flex: 1;">
            Otro código
          </button>
        </div>
      </div>
    </div>
  `;
}

function renderFicha(): string {
  const s = state.sesion!;
  const v = s.snapshot.vehiculo;
  const p = s.snapshot.plan;
  const h = s.snapshot.historial || [];

  const itemsConEstado = p.items.map((item) => ({
    item,
    estado: calcularEstadoItem(item, v.kilometrajeActual, v.tipoUso),
    intKm: intervaloEfectivoKm(item, v.tipoUso),
    intMeses: intervaloEfectivoMeses(item, v.tipoUso),
  }));

  const conteoVencidos = itemsConEstado.filter((x) => x.estado === 'vencido').length;
  const conteoProximos = itemsConEstado.filter((x) => x.estado === 'proximo').length;
  const conteoOk = itemsConEstado.filter((x) => x.estado === 'ok').length;
  const conteoDesconocidos = itemsConEstado.filter((x) => x.estado === 'desconocido').length;

  const alertas = p.alertasIngenieria || [];

  const q = state.busqueda.toLowerCase().trim();
  const itemsFiltrados = itemsConEstado
    .filter((x) => {
      if (state.filtroEstado !== 'todos' && x.estado !== state.filtroEstado) return false;
      if (q) {
        return (
          x.item.descripcion.toLowerCase().includes(q) ||
          x.item.categoria.toLowerCase().includes(q)
        );
      }
      return true;
    })
    .sort((a, b) => {
      const orden: Record<EstadoItem, number> = { vencido: 0, proximo: 1, desconocido: 2, ok: 3 };
      return orden[a.estado] - orden[b.estado];
    });

  const tiempoRestante = formatearTiempoRestante(s.expiraEn);

  // M-8: cierre del loop — el taller ve la decisión del dueño.
  const esAceptada = s.respuesta?.estado === 'aceptada';
  const bannerRespuesta = s.respuesta
    ? `
      <div class="decision-banner">
        <div class="decision-icon ${esAceptada ? 'ok' : 'danger'}">
          ${esAceptada ? svgIcon.check : svgIcon.close}
        </div>
        <div>
          <div style="font-weight: 600; font-size: 14px;">
            El dueño ${esAceptada ? 'aceptó tu propuesta' : 'rechazó tu propuesta'}
          </div>
          <div style="font-size: 12px; color: var(--text-muted);">
            ${esc(new Date(s.respuesta.respondidaEn).toLocaleDateString('es-CO'))}
          </div>
        </div>
      </div>`
    : '';

  const subtituloVehiculo = [v.trim, v.placa].filter(Boolean).map((x) => esc(x)).join(' · ');

  const esMoto = v.tipoVehiculo === 'motocicleta';
  const cilindradaTxt = v.motor.cilindrada
    ? (esMoto ? `${Math.round(v.motor.cilindrada * 1000)} cc` : `${esc(v.motor.cilindrada)}L`)
    : '';

  return `
    ${renderTopBar(tiempoRestante, true)}
    <div class="container">
      ${bannerRespuesta}

      <!-- Cabecera del Vehículo -->
      <div class="card">
        <div class="vehiculo-title">
          ${esc(v.marca)} ${esc(v.modelo)} ${esc(v.anio)}
        </div>
        ${subtituloVehiculo ? `<div class="vehiculo-sub">${subtituloVehiculo}</div>` : ''}

        <div class="metrics-strip">
          <div class="metric-cell">
            <div class="metric-label">Odómetro</div>
            <div class="metric-val tabular">${esc(formatearKm(v.kilometrajeActual))}</div>
          </div>
          <div class="metric-cell">
            <div class="metric-label">${esMoto ? 'Transmisión' : 'Tracción'}</div>
            <div class="metric-val">${esc(v.drivetrain)}</div>
          </div>
          <div class="metric-cell">
            <div class="metric-label">Uso</div>
            <div class="metric-val">${v.tipoUso === 'severo' ? 'Severo' : 'Normal'}</div>
          </div>
        </div>

        ${v.vin ? `
          <div class="chip-row">
            <span class="chip-quiet tabular">VIN · ${esc(v.vin)}</span>
          </div>
        ` : ''}

        ${v.notasUso ? `
          <div class="note-box">
            Nota del propietario: ${esc(v.notasUso)}
          </div>
        ` : ''}
      </div>

      <!-- Tren motriz agrupado -->
      <div class="section-header">
        <span>Componentes mecánicos</span>
        ${v.motor.esSwap || v.transmision.esSwap ? '<span class="chip-quiet chip-swap">Con Swap</span>' : ''}
      </div>
      <div class="grouped-card">
        <div class="grouped-section">
          <div class="comp-head">
            <span class="comp-title">Motor · ${esc(v.motor.codigo)}</span>
            ${v.motor.esSwap ? `<span class="chip-quiet chip-swap">Swap (OEM: ${esc(v.motor.original || 'N/D')})</span>` : ''}
          </div>
          <div class="specs-grid">
            ${cilindradaTxt ? `<div><div class="spec-label">Cilindrada</div><div class="spec-value tabular">${esc(cilindradaTxt)} ${v.motor.cilindros ? `(${esc(v.motor.cilindros)} cil)` : ''}</div></div>` : ''}
            ${v.motor.aspiracion ? `<div><div class="spec-label">Aspiración</div><div class="spec-value">${esc(v.motor.aspiracion)}</div></div>` : ''}
            ${v.motor.potenciaHp ? `<div><div class="spec-label">Potencia</div><div class="spec-value tabular">${esc(v.motor.potenciaHp)} HP</div></div>` : ''}
            ${v.motor.torqueNm ? `<div><div class="spec-label">Torque</div><div class="spec-value tabular">${esc(v.motor.torqueNm)} Nm</div></div>` : ''}
            ${v.motor.combustible ? `<div><div class="spec-label">Combustible</div><div class="spec-value">${esc(v.motor.combustible)}</div></div>` : ''}
          </div>
        </div>

        <div class="grouped-section">
          <div class="comp-head">
            <span class="comp-title">Transmisión · ${esc(v.transmision.codigo)}</span>
            ${v.transmision.esSwap ? `<span class="chip-quiet chip-swap">Swap (OEM: ${esc(v.transmision.original || 'N/D')})</span>` : ''}
          </div>
          <div class="specs-grid">
            ${v.transmision.tipo ? `<div><div class="spec-label">Tipo</div><div class="spec-value">${esc(v.transmision.tipo)}</div></div>` : ''}
            ${v.transmision.marchas ? `<div><div class="spec-label">Marchas</div><div class="spec-value tabular">${esc(v.transmision.marchas)} vel</div></div>` : ''}
          </div>
        </div>
      </div>

      <!-- Alertas técnicas / Swap -->
      ${alertas.length > 0 ? `
        <div class="section-header">
          <span>Vigilancia técnica</span>
          <span class="tabular">${alertas.length}</span>
        </div>
        <div class="grouped-card">
          ${alertas.map((a) => {
            const sevSafe = safeClass(a.severidad, ['alta', 'media', 'recomendacion'], 'media');
            return `
              <div class="alerta-row">
                <span class="sev-dot ${sevSafe}"></span>
                <div style="flex: 1; min-width: 0;">
                  <div class="alerta-titulo">${esc(a.titulo)}</div>
                  <div class="alerta-meta">${esc(a.componenteAfectado)} · ${esc(a.vector)}</div>
                  <div class="alerta-desc">${esc(a.diagnostico)}</div>
                  ${a.recomendacionUpgrade ? `<div class="alerta-upgrade">Sugerencia: ${esc(a.recomendacionUpgrade)}</div>` : ''}
                </div>
              </div>
            `;
          }).join('')}
        </div>
      ` : ''}

      <!-- Segmentado neutro Plan / Historial -->
      <div class="segmented" role="tablist">
        <button class="seg-btn tab-btn ${state.tab === 'plan' ? 'activo' : ''}" data-tab="plan">
          Plan de mantenimiento
        </button>
        ${h.length > 0 ? `
          <button class="seg-btn tab-btn ${state.tab === 'historial' ? 'activo' : ''}" data-tab="historial">
            Historial (${h.length})
          </button>
        ` : ''}
      </div>

      ${state.tab === 'plan' ? renderTabPlan(itemsFiltrados, conteoVencidos, conteoProximos, conteoOk, conteoDesconocidos) : ''}
      ${state.tab === 'historial' ? renderTabHistorial(h) : ''}

      <!-- Barra inferior flotante -->
      <div class="bottom-bar">
        <div class="bottom-bar-inner">
          <button id="btn-abrir-propuesta" class="btn btn-primary btn-block">
            ${svgIcon.wrench}
            <span>Registrar servicio${state.itemsSeleccionados.size > 0 ? ` (${state.itemsSeleccionados.size})` : ''}</span>
          </button>
        </div>
      </div>

      ${state.modalAbierto ? renderModalPropuesta() : ''}
    </div>
  `;
}

function renderTabPlan(
  items: Array<{
    item: SnapshotItemPlan;
    estado: EstadoItem;
    intKm: number;
    intMeses: number | undefined;
  }>,
  vencidos: number,
  proximos: number,
  ok: number,
  desconocidos: number
): string {
  const total = vencidos + proximos + ok + desconocidos;
  return `
    <!-- Buscador -->
    <div class="search-wrap">
      <span class="search-icon">${svgIcon.search}</span>
      <input
        type="search"
        id="input-busqueda"
        placeholder="Buscar tarea o repuesto..."
        class="search-input"
        value="${esc(state.busqueda)}"
      />
    </div>

    <!-- Filtros discretos -->
    <div class="filtro-chips">
      <button class="chip-btn tab-btn ${state.filtroEstado === 'todos' ? 'activo' : ''}" data-filtro="todos">
        Todos <span class="tabular">(${total})</span>
      </button>
      <button class="chip-btn tab-btn ${state.filtroEstado === 'vencido' ? 'activo' : ''}" data-filtro="vencido">
        <span class="dot dot-vencido"></span> Vencidos <span class="tabular">(${vencidos})</span>
      </button>
      <button class="chip-btn tab-btn ${state.filtroEstado === 'proximo' ? 'activo' : ''}" data-filtro="proximo">
        <span class="dot dot-proximo"></span> Próximos <span class="tabular">(${proximos})</span>
      </button>
      <button class="chip-btn tab-btn ${state.filtroEstado === 'ok' ? 'activo' : ''}" data-filtro="ok">
        <span class="dot dot-ok"></span> Al día <span class="tabular">(${ok})</span>
      </button>
      <button class="chip-btn tab-btn ${state.filtroEstado === 'desconocido' ? 'activo' : ''}" data-filtro="desconocido">
        <span class="dot dot-desconocido"></span> Sin registro <span class="tabular">(${desconocidos})</span>
      </button>
    </div>

    <!-- Lista agrupada -->
    ${items.length === 0 ? `
      <div class="card empty-state">
        No se encontraron ítems de mantenimiento para este filtro.
      </div>
    ` : `
      <div class="grouped-card">
        ${items.map(({ item, estado, intKm, intMeses }) => {
          const seleccionado = state.itemsSeleccionados.has(item.id);
          const estadoSafe = safeClass(estado, ['vencido', 'proximo', 'ok', 'desconocido'], 'desconocido');
          const kmRestantes = item.ultimaVezKm !== undefined && item.ultimaVezKm !== null
            ? intKm - (state.sesion!.snapshot.vehiculo.kilometrajeActual - item.ultimaVezKm)
            : null;

          let etiquetaKm = `Cada ${formatearNumero(intKm)} km`;
          if (intMeses) etiquetaKm += ` · ${intMeses} m`;

          let textoDetalle = '';
          if (estado === 'vencido' && kmRestantes !== null && kmRestantes < 0) {
            textoDetalle = `Vencido hace ${formatearNumero(Math.abs(kmRestantes))} km`;
          } else if (estado === 'proximo' && kmRestantes !== null) {
            textoDetalle = `Faltan ${formatearNumero(kmRestantes)} km`;
          } else if (estado === 'ok') {
            textoDetalle = kmRestantes !== null ? `Faltan ${formatearNumero(kmRestantes)} km` : 'Al día';
          } else {
            textoDetalle = 'Sin registro previo';
          }

          const etiquetaEstado = estado === 'vencido'
            ? 'Vencido'
            : estado === 'proximo'
              ? 'Próximo'
              : estado === 'ok'
                ? 'Al día'
                : 'Sin registro';

          return `
            <div class="checklist-row checklist-item ${seleccionado ? 'seleccionado' : ''}" data-item-id="${esc(item.id)}">
              <div class="check-circle">
                ${seleccionado ? svgIcon.check : ''}
              </div>
              <div style="flex: 1; min-width: 0;">
                <div class="item-head">
                  <span class="item-desc">${esc(item.descripcion)}</span>
                  <span class="estado-pill estado-${estadoSafe}">${etiquetaEstado}</span>
                </div>
                <div class="item-meta tabular">
                  <span>${esc(etiquetaKm)}</span>
                  <span style="font-weight: 500; color: ${estado === 'vencido' ? 'var(--danger)' : estado === 'proximo' ? 'var(--warn)' : 'var(--text-muted)'};">
                    ${esc(textoDetalle)}
                  </span>
                </div>
                ${item.esVigilanciaSwap ? `
                  <div style="margin-top: 6px;">
                    <span class="chip-quiet chip-swap">Vigilancia Swap</span>
                  </div>
                ` : ''}
              </div>
            </div>
          `;
        }).join('')}
      </div>
    `}
  `;
}

function renderTabHistorial(historial: any[]): string {
  return `
    <div class="grouped-card">
      ${historial.map((reg) => `
        <div class="grouped-section">
          <div style="display: flex; justify-content: space-between; align-items: flex-start; gap: 10px;">
            <div>
              <div class="tabular" style="font-weight: 600; font-size: 15px;">${esc(formatearKm(reg.kilometraje))}</div>
              <div class="tabular" style="font-size: 12.5px; color: var(--text-muted);">${esc(reg.fecha)}${reg.taller ? ` · ${esc(reg.taller)}` : ''}</div>
            </div>
            <span class="estado-pill estado-ok">
              ${reg.nivelVerificacion === 'selladoTaller' ? 'Sellado taller' : 'Propietario'}
            </span>
          </div>

          <ul style="margin-top: 8px; padding-left: 18px; font-size: 13.5px; color: var(--text);">
            ${(Array.isArray(reg.items) ? reg.items : []).map((it: any) => `<li>${esc(it.descripcion)}</li>`).join('')}
          </ul>

          ${reg.costo ? `
            <div class="tabular" style="margin-top: 8px; font-size: 13px; font-weight: 600; color: var(--text-muted);">
              Total: ${esc(formatearCop(reg.costo))}
            </div>
          ` : ''}
        </div>
      `).join('')}
    </div>
  `;
}

function renderModalPropuesta(): string {
  if (state.propuestaExito) {
    return `
      <div class="modal-overlay">
        <div class="modal-content">
          <div class="drag-handle"></div>
          <div class="success-card">
            <div class="success-icon">${svgIcon.checkLg}</div>
            <h2 class="ingreso-title" style="margin-bottom: 8px;">Propuesta enviada</h2>
            <p class="ingreso-desc" style="margin-bottom: 22px;">
              El propietario recibió tu reporte en su app para revisarlo y sellarlo en el historial técnico.
            </p>
            <button id="btn-cerrar-exito" class="btn btn-primary btn-block">
              Volver a la ficha
            </button>
          </div>
        </div>
      </div>
    `;
  }

  const vehiculoKm = state.sesion!.snapshot.vehiculo.kilometrajeActual;
  const kmActualNum = typeof state.kmServicio === 'number' ? state.kmServicio : Number(state.kmServicio);
  const esSaltoMayor = kmActualNum > vehiculoKm * 1.2 || kmActualNum - vehiculoKm > 50000;
  const itemsArray = Array.from(state.itemsSeleccionados.entries());

  return `
    <div class="modal-overlay">
      <div class="modal-content">
        <div class="drag-handle"></div>
        <div style="display: flex; justify-content: space-between; align-items: center; margin-bottom: 6px;">
          <h2 style="font-size: 18px; font-weight: 700; letter-spacing: -0.3px;">Registrar servicio</h2>
          <button id="btn-cerrar-modal" class="icon-btn-close" type="button" aria-label="Cerrar">${svgIcon.close}</button>
        </div>

        <p style="font-size: 13px; color: var(--text-muted); margin-bottom: 16px;">
          Se enviará al dueño para aprobarlo y actualizar el historial del vehículo.
        </p>

        ${state.propuestaError ? `
          <div class="error-box">${esc(state.propuestaError)}</div>
        ` : ''}

        <div class="grid-2">
          <div class="form-group">
            <label class="form-label">Odómetro (km)*</label>
            <input
              type="number"
              id="input-propuesta-km"
              class="form-input tabular"
              value="${esc(state.kmServicio)}"
              min="${esc(vehiculoKm)}"
              step="1"
              required
            />
          </div>

          <div class="form-group">
            <label class="form-label">Fecha*</label>
            <input
              type="date"
              id="input-propuesta-fecha"
              class="form-input tabular"
              value="${esc(state.fechaServicio)}"
              max="${esc(new Date().toISOString().split('T')[0])}"
              required
            />
          </div>
        </div>

        ${esSaltoMayor ? `
          <div class="warn-box">
            El kilometraje ingresado (${esc(formatearKm(kmActualNum))}) supera ampliamente el previo (${esc(formatearKm(vehiculoKm))}). Verifica el tablero.
          </div>
        ` : ''}

        <div class="form-group">
          <div style="display: flex; justify-content: space-between; align-items: center; margin-bottom: 8px;">
            <label class="form-label" style="margin-bottom: 0;">Trabajos realizados (${itemsArray.length})</label>
            <button id="btn-toggle-extra" class="btn btn-secondary btn-sm" type="button">
              ${svgIcon.plus}<span>Adicional</span>
            </button>
          </div>

          ${state.mostrarFormExtra ? `
            <div class="extra-item-form">
              <div class="grid-2" style="margin-bottom: 8px;">
                <select id="select-extra-cat" class="form-select">
                  <option value="motor">Motor</option>
                  <option value="transmision">Transmisión</option>
                  <option value="frenos">Frenos</option>
                  <option value="refrigeracion">Refrigeración</option>
                  <option value="diferencial">Diferencial</option>
                  <option value="suspension">Suspensión</option>
                  <option value="electrico">Eléctrico</option>
                  <option value="escape">Escape</option>
                  <option value="inspeccion">Inspección</option>
                </select>
                <select id="select-extra-comp" class="form-select">
                  <option value="motor">Componente: Motor</option>
                  <option value="transmision">Componente: Transmisión</option>
                  <option value="frenos">Componente: Frenos</option>
                  <option value="suspension">Componente: Suspensión</option>
                  <option value="otro">Componente: Otro</option>
                </select>
              </div>
              <input
                type="text"
                id="input-extra-desc"
                placeholder="Descripción (ej: Cambio correa accesoria)..."
                class="form-input"
                style="margin-bottom: 8px;"
                value="${esc(state.extraDescripcion)}"
              />
              <div style="display: flex; gap: 8px; justify-content: flex-end;">
                <button id="btn-cancelar-extra" class="btn btn-outline btn-sm" type="button">Cancelar</button>
                <button id="btn-guardar-extra" class="btn btn-primary btn-sm" type="button">Agregar</button>
              </div>
            </div>
          ` : ''}

          ${itemsArray.length === 0 ? `
            <div class="empty-state" style="border: 1px dashed var(--hairline); border-radius: 12px; padding: 14px;">
              Marca ítems de la lista o agrega un trabajo adicional.
            </div>
          ` : `
            <div class="selected-list">
              ${itemsArray.map(([id, it]) => `
                <div class="selected-row">
                  <div>
                    <span style="font-weight: 600;">${esc(it.descripcion)}</span>
                    <span style="font-size: 11.5px; color: var(--text-muted); margin-left: 6px;">${esc(it.categoria)}</span>
                  </div>
                  <button class="btn-eliminar-item icon-btn-close" type="button" data-id="${esc(id)}" aria-label="Quitar">${svgIcon.close}</button>
                </div>
              `).join('')}
            </div>
          `}
        </div>

        <div class="grid-2">
          <div class="form-group">
            <label class="form-label">Taller</label>
            <input
              type="text"
              id="input-propuesta-taller"
              placeholder="Ej: AutoMotors"
              class="form-input"
              value="${esc(state.taller)}"
            />
          </div>

          <div class="form-group">
            <label class="form-label">Mecánico</label>
            <input
              type="text"
              id="input-propuesta-mecanico"
              placeholder="Ej: Juan Pérez"
              class="form-input"
              value="${esc(state.mecanico)}"
            />
          </div>
        </div>

        <div class="form-group">
          <label class="form-label">Costo total COP (opcional)</label>
          <input
            type="text"
            id="input-propuesta-costo"
            placeholder="$ 0"
            class="form-input tabular"
            value="${esc(state.costoTexto)}"
            inputmode="numeric"
          />
        </div>

        <div class="form-group">
          <label class="form-label">Observaciones técnicas</label>
          <textarea
            id="input-propuesta-notas"
            class="form-textarea"
            placeholder="Fluidos utilizados, hallazgos o recomendaciones..."
          >${esc(state.notas)}</textarea>
        </div>

        <div style="display: flex; gap: 10px; margin-top: 18px;">
          <button id="btn-cancelar-modal" class="btn btn-secondary" type="button" style="flex: 1;">
            Cancelar
          </button>
          <button
            id="btn-enviar-propuesta"
            class="btn btn-primary"
            type="button"
            style="flex: 2;"
            ${state.propuestaEnviando || itemsArray.length === 0 ? 'disabled' : ''}
          >
            ${state.propuestaEnviando ? 'Enviando...' : 'Enviar al dueño'}
          </button>
        </div>
      </div>
    </div>
  `;
}

// ----------------------------------------------------
// Render Principal y Binding de Eventos
// ----------------------------------------------------

function render() {
  if (state.cargando) {
    appEl.innerHTML = renderCargando();
    return;
  }

  if (state.error) {
    appEl.innerHTML = renderError();
    vincularEventosError();
    return;
  }

  if (!state.sesion) {
    appEl.innerHTML = renderIngreso();
    vincularEventosIngreso();
    return;
  }

  appEl.innerHTML = renderFicha();
  vincularEventosFicha();
}

function vincularEventosIngreso() {
  const form = document.getElementById('form-ingreso');
  const input = document.getElementById('input-codigo') as HTMLInputElement | null;

  if (input) {
    input.focus();
    input.addEventListener('input', () => {
      input.value = input.value.toUpperCase().trim();
    });
  }

  form?.addEventListener('submit', (e) => {
    e.preventDefault();
    if (input && input.value.trim().length === 6) {
      const codigo = input.value.trim();
      state.codigoOToken = codigo;
      const url = new URL(window.location.href);
      url.searchParams.set('c', codigo);
      window.history.pushState({}, '', url.toString());
      cargarSesion(codigo);
    }
  });
}

function vincularEventosError() {
  document.getElementById('btn-reintentar')?.addEventListener('click', () => {
    if (state.codigoOToken) {
      cargarSesion(state.codigoOToken);
    } else {
      state.error = null;
      render();
    }
  });

  document.getElementById('btn-otro-codigo')?.addEventListener('click', () => {
    detenerMonitorSesion();
    state.error = null;
    state.codigoOToken = null;
    const url = new URL(window.location.href);
    url.search = '';
    window.history.pushState({}, '', url.toString());
    render();
  });
}

function vincularEventosFicha() {
  // Pestañas principales
  document.querySelectorAll<HTMLButtonElement>('.tab-btn[data-tab]').forEach((btn) => {
    btn.addEventListener('click', () => {
      state.tab = btn.dataset.tab as any;
      render();
    });
  });

  // Filtros de estado en plan
  document.querySelectorAll<HTMLButtonElement>('.tab-btn[data-filtro]').forEach((btn) => {
    btn.addEventListener('click', () => {
      state.filtroEstado = btn.dataset.filtro as any;
      render();
    });
  });

  // Buscador
  const inputBusqueda = document.getElementById('input-busqueda') as HTMLInputElement | null;
  if (inputBusqueda) {
    inputBusqueda.addEventListener('input', () => {
      const selStart = inputBusqueda.selectionStart;
      const selEnd = inputBusqueda.selectionEnd;
      state.busqueda = inputBusqueda.value;
      render();
      const restored = document.getElementById('input-busqueda') as HTMLInputElement | null;
      if (restored) {
        restored.focus();
        if (selStart !== null && selEnd !== null) {
          restored.setSelectionRange(selStart, selEnd);
        }
      }
    });
  }

  // Toggle ítem de checklist
  document.querySelectorAll<HTMLDivElement>('.checklist-item[data-item-id]').forEach((el) => {
    el.addEventListener('click', () => {
      const itemId = el.dataset.itemId;
      if (!itemId || !state.sesion) return;
      const item = state.sesion.snapshot.plan.items.find((x) => x.id === itemId);
      if (item) {
        toggleItemPlan(item);
      }
    });
  });

  // Botón abrir propuesta
  document.getElementById('btn-abrir-propuesta')?.addEventListener('click', () => {
    state.modalAbierto = true;
    state.propuestaExito = false;
    state.propuestaError = null;
    render();
  });

  // Eventos del modal
  if (state.modalAbierto) {
    vincularEventosModal();
  }
}

function vincularEventosModal() {
  document.getElementById('btn-cerrar-modal')?.addEventListener('click', () => {
    state.modalAbierto = false;
    render();
  });

  document.getElementById('btn-cancelar-modal')?.addEventListener('click', () => {
    state.modalAbierto = false;
    render();
  });

  document.getElementById('btn-cerrar-exito')?.addEventListener('click', () => {
    state.modalAbierto = false;
    state.propuestaExito = false;
    state.itemsSeleccionados.clear();
    render();
  });

  // Inputs del formulario
  const kmInput = document.getElementById('input-propuesta-km') as HTMLInputElement | null;
  kmInput?.addEventListener('input', () => {
    state.kmServicio = kmInput.value ? Number(kmInput.value) : '';
  });

  const fechaInput = document.getElementById('input-propuesta-fecha') as HTMLInputElement | null;
  fechaInput?.addEventListener('change', () => {
    state.fechaServicio = fechaInput.value;
  });

  const tallerInput = document.getElementById('input-propuesta-taller') as HTMLInputElement | null;
  tallerInput?.addEventListener('input', () => {
    state.taller = tallerInput.value;
  });

  const mecanicoInput = document.getElementById('input-propuesta-mecanico') as HTMLInputElement | null;
  mecanicoInput?.addEventListener('input', () => {
    state.mecanico = mecanicoInput.value;
  });

  const costoInput = document.getElementById('input-propuesta-costo') as HTMLInputElement | null;
  costoInput?.addEventListener('input', () => {
    const digitos = costoInput.value.replace(/\D/g, '');
    if (digitos) {
      const num = parseInt(digitos, 10);
      state.costo = num;
      state.costoTexto = formatearCop(num);
      costoInput.value = state.costoTexto;
    } else {
      state.costo = null;
      state.costoTexto = '';
      costoInput.value = '';
    }
  });

  const notasInput = document.getElementById('input-propuesta-notas') as HTMLTextAreaElement | null;
  notasInput?.addEventListener('input', () => {
    state.notas = notasInput.value;
  });

  // Eliminar ítem seleccionado
  document.querySelectorAll<HTMLButtonElement>('.btn-eliminar-item').forEach((btn) => {
    btn.addEventListener('click', (e) => {
      e.stopPropagation();
      const id = btn.dataset.id;
      if (id) {
        eliminarItemSeleccionado(id);
      }
    });
  });

  // Formulario ítem extra
  document.getElementById('btn-toggle-extra')?.addEventListener('click', () => {
    state.mostrarFormExtra = !state.mostrarFormExtra;
    render();
  });

  document.getElementById('btn-cancelar-extra')?.addEventListener('click', () => {
    state.mostrarFormExtra = false;
    render();
  });

  document.getElementById('btn-guardar-extra')?.addEventListener('click', () => {
    const descInput = document.getElementById('input-extra-desc') as HTMLInputElement | null;
    const catSelect = document.getElementById('select-extra-cat') as HTMLSelectElement | null;
    const compSelect = document.getElementById('select-extra-comp') as HTMLSelectElement | null;

    if (descInput && catSelect && compSelect) {
      state.extraDescripcion = descInput.value;
      state.extraCategoria = catSelect.value as CategoriaMantenimiento;
      state.extraComponente = compSelect.value as TipoComponente;
      agregarItemExtra();
    }
  });

  // Enviar propuesta
  document.getElementById('btn-enviar-propuesta')?.addEventListener('click', () => {
    enviarReporteServicio();
  });
}

document.addEventListener('visibilitychange', () => {
  if (document.visibilityState === 'visible') {
    verificarEstadoSesion();
  }
});

// Inicializar la aplicación
inicializarDesdeUrl();
