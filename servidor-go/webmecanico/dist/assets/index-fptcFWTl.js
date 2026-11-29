var j=Object.defineProperty;var L=(o,e,a)=>e in o?j(o,e,{enumerable:!0,configurable:!0,writable:!0,value:a}):o[e]=a;var k=(o,e,a)=>L(o,typeof e!="symbol"?e+"":e,a);(function(){const e=document.createElement("link").relList;if(e&&e.supports&&e.supports("modulepreload"))return;for(const s of document.querySelectorAll('link[rel="modulepreload"]'))i(s);new MutationObserver(s=>{for(const r of s)if(r.type==="childList")for(const d of r.addedNodes)d.tagName==="LINK"&&d.rel==="modulepreload"&&i(d)}).observe(document,{childList:!0,subtree:!0});function a(s){const r={};return s.integrity&&(r.integrity=s.integrity),s.referrerPolicy&&(r.referrerPolicy=s.referrerPolicy),s.crossOrigin==="use-credentials"?r.credentials="include":s.crossOrigin==="anonymous"?r.credentials="omit":r.credentials="same-origin",r}function i(s){if(s.ep)return;s.ep=!0;const r=a(s);fetch(s.href,r)}})();class h extends Error{constructor(a,i){super(a);k(this,"status");this.status=i,this.name="ApiError"}}async function C(o){const e=await fetch(`/api/sesion/${encodeURIComponent(o)}`,{headers:{Accept:"application/json"}});if(!e.ok)throw e.status===404?new h("La sesión no existe o ya ha expirado.",404):e.status===429?new h("Demasiadas solicitudes. Por favor espera un momento.",429):new h(`Error del servidor (${e.status})`,e.status);return e.json()}async function P(o,e){const a=await fetch(`/api/sesion/${encodeURIComponent(o)}/propuesta`,{method:"POST",headers:{"Content-Type":"application/json",Accept:"application/json"},body:JSON.stringify(e)});if(!a.ok){if(a.status===413)throw new h("El tamaño del reporte excede el límite permitido (64 KB).",413);if(a.status===404)throw new h("La sesión ya no está activa para recibir propuestas.",404);const i=await a.json().catch(()=>({}));throw new h(i.error||`Error enviando propuesta (${a.status})`,a.status)}return a.json()}function z(o,e){return e==="severo"?o.intervaloSeveroKm??Math.round(o.intervaloKm*.7):o.intervaloKm}function A(o,e){if(!(o.intervaloMeses===void 0||o.intervaloMeses===null))return e==="severo"?Math.floor(o.intervaloMeses/2):o.intervaloMeses}function D(o,e){const a=new Date(o.getTime()),i=a.getDate();a.setDate(1),a.setMonth(a.getMonth()+e);const s=new Date(a.getFullYear(),a.getMonth()+1,0).getDate();return a.setDate(Math.min(i,s)),a}function O(o,e,a){if(e>0&&(o.ultimaVezKm===void 0||o.ultimaVezKm===null)&&(o.ultimaVezFecha===void 0||o.ultimaVezFecha===null))return"desconocido";const i=z(o,a),s=A(o,a),r=o.ultimaVezKm??0,d=e-r,f=i-d,b=Math.min(Math.max(Math.round(i*.12),500),1e4);let m=!1,v=!1;f<=0?m=!0:f<=b&&(v=!0);let u=!1,g=!1;if(s!==void 0&&o.ultimaVezFecha){const p=new Date(o.ultimaVezFecha);if(!isNaN(p.getTime())){const l=D(p,s),x=new Date,E=Math.floor((l.getTime()-x.getTime())/(1e3*60*60*24)),I=Math.min(Math.max(Math.round(s*30.4375*.12),7),45);E<=0?u=!0:E<=I&&(g=!0)}}return m||u?"vencido":v||g?"proximo":"ok"}function y(o){const e=Math.round(o).toString().split("");let a="";for(let i=0;i<e.length;i++)i>0&&(e.length-i)%3===0&&(a+="."),a+=e[i];return a}function M(o){return o<0?`-$ ${y(Math.abs(o))}`:`$ ${y(o)}`}function $(o){return`${y(o)} km`}const t={codigoOToken:null,cargando:!1,error:null,sesion:null,tab:"plan",filtroEstado:"todos",busqueda:"",itemsSeleccionados:new Map,modalAbierto:!1,propuestaEnviando:!1,propuestaExito:!1,propuestaError:null,kmServicio:"",fechaServicio:new Date().toISOString().split("T")[0],taller:"",mecanico:"",costo:null,costoTexto:"",notas:"",mostrarFormExtra:!1,extraCategoria:"motor",extraComponente:"motor",extraDescripcion:""},S=document.getElementById("app");function B(){const o=new URLSearchParams(window.location.search),e=o.get("s")||o.get("token"),a=o.get("c")||o.get("codigo");if((e||a)&&window.history.replaceState({},"",window.location.pathname),e)t.codigoOToken=e,w(e);else if(a)t.codigoOToken=a,w(a);else{const i=window.location.pathname.split("/").filter(Boolean),s=i.indexOf("m");if(s!==-1&&i[s+1]){const r=i[s+1];t.codigoOToken=r,w(r)}else c()}}async function w(o){t.cargando=!0,t.error=null,c();try{const e=await C(o);t.sesion=e,t.kmServicio=e.snapshot.vehiculo.kilometrajeActual,t.cargando=!1,c()}catch(e){t.cargando=!1,e instanceof h?t.error=e.message:t.error="No se pudo conectar con el servidor. Verifica tu conexión.",c()}}function F(o){const a=new Date(o).getTime()-Date.now();if(a<=0)return"Expirada";const i=Math.floor(a/6e4);if(i<60)return`Expira en ${i}m`;const s=Math.floor(i/60);return s<24?`Expira en ${s}h ${i%60}m`:`Expira en ${Math.floor(s/24)}d`}function n(o){return String(o??"").replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;").replace(/"/g,"&quot;").replace(/'/g,"&#39;")}function T(o,e,a){const i=String(o??"");return e.includes(i)?i:a}function V(){if(typeof crypto<"u"&&typeof crypto.randomUUID=="function")return crypto.randomUUID();const o=new Uint8Array(16);typeof crypto<"u"&&typeof crypto.getRandomValues=="function"&&crypto.getRandomValues(o),o[6]=o[6]&15|64,o[8]=o[8]&63|128;const e=Array.from(o,a=>a.toString(16).padStart(2,"0")).join("");return`${e.slice(0,8)}-${e.slice(8,12)}-${e.slice(12,16)}-${e.slice(16,20)}-${e.slice(20)}`}function N(o){t.itemsSeleccionados.has(o.id)?t.itemsSeleccionados.delete(o.id):t.itemsSeleccionados.set(o.id,{itemId:o.id,categoria:o.categoria,componenteAplica:o.componenteAplica,descripcion:o.descripcion}),c()}function U(o){t.itemsSeleccionados.delete(o),c()}function K(){const o=t.extraDescripcion.trim();if(!o)return;const e=`extra-${Date.now()}`;t.itemsSeleccionados.set(e,{categoria:t.extraCategoria,componenteAplica:t.extraComponente,descripcion:o}),t.extraDescripcion="",t.mostrarFormExtra=!1,c()}async function R(){if(!t.sesion||!t.codigoOToken)return;const o=typeof t.kmServicio=="number"?t.kmServicio:Number(t.kmServicio);if(isNaN(o)||o<0){t.propuestaError="Ingresa un kilometraje válido.",c();return}const e=t.sesion.snapshot.vehiculo.kilometrajeActual;if(o<e){t.propuestaError=`El kilometraje (${$(o)}) no puede ser menor al actual (${$(e)}).`,c();return}if(t.itemsSeleccionados.size===0){t.propuestaError="Debes marcar o agregar al menos un trabajo realizado.",c();return}t.propuestaEnviando=!0,t.propuestaError=null,c();try{const a=Array.from(t.itemsSeleccionados.values()),i={schema:1,id:V(),creadaEn:new Date().toISOString(),mecanico:{taller:t.taller.trim()||void 0,nombre:t.mecanico.trim()||void 0},kilometraje:o,fecha:t.fechaServicio,costo:t.costo??void 0,moneda:"COP",notas:t.notas.trim()||void 0,itemsRealizados:a};await P(t.codigoOToken,i),t.propuestaEnviando=!1,t.propuestaExito=!0,c()}catch(a){t.propuestaEnviando=!1,a instanceof h?t.propuestaError=a.message:t.propuestaError="Error al enviar el reporte. Verifica tu conexión e inténtalo de nuevo.",c()}}function q(){return`
    <div class="container">
      <header class="top-bar">
        <div class="brand">
          <div class="brand-logo">C</div>
          <div>
            <div class="brand-title">CarMain</div>
            <div style="font-size: 11px; color: var(--text-muted);">Portal de Taller</div>
          </div>
        </div>
      </header>

      <div class="card ingreso-box">
        <h2 style="font-family: var(--font-heading); font-size: 24px; margin-bottom: 8px;">Ficha del Vehículo</h2>
        <p style="color: var(--text-muted); font-size: 14px; max-width: 400px; margin: 0 auto;">
          Ingresa el código de 6 caracteres compartido por el propietario del vehículo.
        </p>

        <form id="form-ingreso" style="margin-top: 10px;">
          <input
            id="input-codigo"
            type="text"
            maxlength="6"
            placeholder="7X9K2A"
            class="codigo-input"
            autocomplete="off"
            autocapitalize="characters"
            spellcheck="false"
            required
          />

          <button type="submit" class="btn btn-primary btn-block" style="max-width: 280px; margin: 0 auto;">
            Ver Ficha Técnica
          </button>
        </form>

        <div style="margin-top: 32px; font-size: 13px; color: var(--text-muted);">
          ¿No tienes un código? Pídeselo al dueño desde su app CarMain en "Compartir con taller" (no es la placa del auto).
        </div>
      </div>
    </div>
  `}function H(){return`
    <div class="container" style="text-align: center; padding-top: 80px;">
      <div class="brand-logo" style="margin: 0 auto 20px auto; width: 44px; height: 44px; font-size: 22px;">C</div>
      <div class="spinner"></div>
      <p style="color: var(--text-muted); font-size: 14px; margin-top: 16px;">Cargando ficha del vehículo...</p>
    </div>
  `}function J(){return`
    <div class="container" style="padding-top: 40px;">
      <div class="card ingreso-box">
        <div style="font-size: 40px; margin-bottom: 12px;">⚠</div>
        <h2 style="font-family: var(--font-heading); font-size: 22px; margin-bottom: 8px;">No se pudo abrir la ficha</h2>
        <p style="color: var(--text-muted); font-size: 14px; margin-bottom: 24px;">
          ${n(t.error||"La sesión no existe o ha expirado.")}
        </p>

        <button id="btn-reintentar" class="btn btn-primary" style="margin-right: 8px;">
          Reintentar
        </button>
        <button id="btn-otro-codigo" class="btn btn-outline">
          Ingresar otro código
        </button>
      </div>
    </div>
  `}function W(){const o=t.sesion,e=o.snapshot.vehiculo,a=o.snapshot.plan,i=o.snapshot.historial||[],s=a.items.map(l=>({item:l,estado:O(l,e.kilometrajeActual,e.tipoUso),intKm:z(l,e.tipoUso),intMeses:A(l,e.tipoUso)})),r=s.filter(l=>l.estado==="vencido").length,d=s.filter(l=>l.estado==="proximo").length,f=s.filter(l=>l.estado==="ok").length,b=s.filter(l=>l.estado==="desconocido").length,m=a.alertasIngenieria||[],v=t.busqueda.toLowerCase().trim(),u=s.filter(l=>t.filtroEstado!=="todos"&&l.estado!==t.filtroEstado?!1:v?l.item.descripcion.toLowerCase().includes(v)||l.item.categoria.toLowerCase().includes(v):!0).sort((l,x)=>{const E={vencido:0,proximo:1,desconocido:2,ok:3};return E[l.estado]-E[x.estado]}),g=F(o.expiraEn);return`
    <div class="container">
      ${o.respuesta?`
      <div class="card" style="border-left: 4px solid ${o.respuesta.estado==="aceptada"?"#10B981":"#EF4444"}; padding: 14px 16px; margin-bottom: 14px;">
        <div style="font-weight: 700; font-size: 14px;">
          ${o.respuesta.estado==="aceptada"?"✅":"🚫"} El dueño ${o.respuesta.estado==="aceptada"?"aceptó tu propuesta":"rechazó tu propuesta"}
        </div>
        <div style="font-size: 12px; color: var(--text-muted); margin-top: 2px;">
          ${new Date(o.respuesta.respondidaEn).toLocaleDateString("es-CO")}
        </div>
      </div>`:""}
      <!-- Top Bar -->
      <header class="top-bar">
        <div class="brand">
          <div class="brand-logo">C</div>
          <div>
            <div class="brand-title">CarMain · Taller</div>
            <div style="font-size: 11px; color: var(--text-muted);">${n(g)}</div>
          </div>
        </div>
        <div class="badge-readonly">
          <span>🔒 Solo lectura</span>
        </div>
      </header>

      <!-- Vehículo Header -->
      <div class="card vehiculo-header">
        <div class="vehiculo-nombre">
          ${n(e.marca)} ${n(e.modelo)} ${n(e.anio)}
        </div>
        ${e.trim?`<div style="font-size: 14px; color: var(--text-muted);">${n(e.trim)}</div>`:""}

        <div class="vehiculo-meta">
          ${e.placa?`<span class="chip" style="font-weight: 700; border-color: rgba(201,169,110,0.4);">${n(e.placa)}</span>`:""}
          <span class="chip">📍 ${n($(e.kilometrajeActual))}</span>
          <span class="chip">⚙ ${n(e.drivetrain.toUpperCase())}</span>
          <span class="chip">${e.tipoUso==="severo"?"🚨 Uso Severo":"🌱 Uso Normal"}</span>
          ${e.vin?`<span class="chip" style="font-size: 11px;">VIN: ${n(e.vin)}</span>`:""}
        </div>

        ${e.notasUso?`
          <div style="margin-top: 8px; font-size: 13px; color: var(--text-muted); background: var(--surface-card); padding: 8px 12px; border-radius: 8px;">
            💬 <i>${n(e.notasUso)}</i>
          </div>
        `:""}
      </div>

      <!-- Motor y Transmisión -->
      <div class="card">
        <div class="card-title">
          <span>Componentes Mecánicos</span>
          ${e.motor.esSwap||e.transmision.esSwap?'<span class="chip chip-swap">Modificado / Swap</span>':""}
        </div>

        <div style="display: flex; flex-direction: column; gap: 12px;">
          <!-- Motor -->
          <div style="background: var(--surface-card); padding: 12px; border-radius: var(--radius-sm);">
            <div style="display: flex; justify-content: space-between; align-items: center; margin-bottom: 6px;">
              <span style="font-weight: 700; font-size: 15px;">Motor: ${n(e.motor.codigo)}</span>
              ${e.motor.esSwap?`<span class="chip chip-swap" style="font-size: 11px;">SWAP (Orig: ${n(e.motor.original||"OEM")})</span>`:""}
            </div>
            <div class="specs-grid">
              ${e.motor.cilindrada?`<div class="spec-cell"><div class="spec-label">Cilindrada</div><div class="spec-value">${n(e.motor.cilindrada)}L ${e.motor.cilindros?`(${n(e.motor.cilindros)} cyl)`:""}</div></div>`:""}
              ${e.motor.aspiracion?`<div class="spec-cell"><div class="spec-label">Aspiración</div><div class="spec-value">${n(e.motor.aspiracion)}</div></div>`:""}
              ${e.motor.potenciaHp?`<div class="spec-cell"><div class="spec-label">Potencia</div><div class="spec-value">${n(e.motor.potenciaHp)} HP</div></div>`:""}
              ${e.motor.torqueNm?`<div class="spec-cell"><div class="spec-label">Torque</div><div class="spec-value">${n(e.motor.torqueNm)} Nm</div></div>`:""}
              ${e.motor.combustible?`<div class="spec-cell"><div class="spec-label">Combustible</div><div class="spec-value">${n(e.motor.combustible)}</div></div>`:""}
            </div>
          </div>

          <!-- Transmisión -->
          <div style="background: var(--surface-card); padding: 12px; border-radius: var(--radius-sm);">
            <div style="display: flex; justify-content: space-between; align-items: center; margin-bottom: 6px;">
              <span style="font-weight: 700; font-size: 15px;">Transmisión: ${n(e.transmision.codigo)}</span>
              ${e.transmision.esSwap?`<span class="chip chip-swap" style="font-size: 11px;">SWAP (Orig: ${n(e.transmision.original||"OEM")})</span>`:""}
            </div>
            <div class="specs-grid">
              ${e.transmision.tipo?`<div class="spec-cell"><div class="spec-label">Tipo</div><div class="spec-value">${n(e.transmision.tipo)}</div></div>`:""}
              ${e.transmision.marchas?`<div class="spec-cell"><div class="spec-label">Marchas</div><div class="spec-value">${n(e.transmision.marchas)} vel</div></div>`:""}
            </div>
          </div>
        </div>
      </div>

      <!-- Alertas de Ingeniería (si existen) -->
      ${m.length>0?`
        <div class="card" style="border-color: rgba(245, 158, 11, 0.4);">
          <div class="card-title" style="color: var(--warning);">
            <span>⚠ Alertas de Swap / Vigilancia Técnica</span>
            <span class="count-badge proximo">${m.length}</span>
          </div>
          ${m.map(l=>`
            <div class="alerta-box ${T(l.severidad,["alta","media","recomendacion"],"media")}">
              <div class="alerta-titulo">${n(l.titulo)}</div>
              <div class="alerta-desc"><strong>Vector:</strong> ${n(l.vector)} · <strong>Componente:</strong> ${n(l.componenteAfectado)}</div>
              <div class="alerta-desc" style="margin-top: 4px;">${n(l.diagnostico)}</div>
              ${l.recomendacionUpgrade?`<div class="alerta-desc" style="margin-top: 4px; color: var(--primary);"><strong>Recomendación:</strong> ${n(l.recomendacionUpgrade)}</div>`:""}
            </div>
          `).join("")}
        </div>
      `:""}

      <!-- Pestañas Principales -->
      <div class="filtro-tabs" style="margin-top: 8px;">
        <button class="tab-btn ${t.tab==="plan"?"activo":""}" data-tab="plan">
          Plan de Mantenimiento
        </button>
        ${i.length>0?`
          <button class="tab-btn ${t.tab==="historial"?"activo":""}" data-tab="historial">
            Historial Previo (${i.length})
          </button>
        `:""}
      </div>

      ${t.tab==="plan"?X(u,r,d,f,b):""}
      ${t.tab==="historial"?Y(i):""}

      <!-- Barra Flotante Inferior -->
      <div class="bottom-bar">
        <div class="bottom-bar-inner">
          <button id="btn-abrir-propuesta" class="btn btn-primary btn-block">
            🛠 Registrar Servicio Realizado
            ${t.itemsSeleccionados.size>0?`(${t.itemsSeleccionados.size} seleccionados)`:""}
          </button>
        </div>
      </div>

      <!-- Modal de Propuesta -->
      ${t.modalAbierto?G():""}
    </div>
  `}function X(o,e,a,i,s){return`
    <!-- Filtros de Urgencia -->
    <div class="filtro-tabs">
      <button class="tab-btn ${t.filtroEstado==="todos"?"activo":""}" data-filtro="todos">
        Todos (${e+a+i+s})
      </button>
      <button class="tab-btn ${t.filtroEstado==="vencido"?"activo":""}" data-filtro="vencido">
        ⚠ Vencidos <span class="count-badge vencido">${e}</span>
      </button>
      <button class="tab-btn ${t.filtroEstado==="proximo"?"activo":""}" data-filtro="proximo">
        ⏱ Próximos <span class="count-badge proximo">${a}</span>
      </button>
      <button class="tab-btn ${t.filtroEstado==="ok"?"activo":""}" data-filtro="ok">
        ✔ Al día <span class="count-badge ok">${i}</span>
      </button>
      <button class="tab-btn ${t.filtroEstado==="desconocido"?"activo":""}" data-filtro="desconocido">
        ❔ Sin registro <span class="count-badge desconocido">${s}</span>
      </button>
    </div>

    <!-- Buscador -->
    <div class="search-box">
      <input
        type="search"
        id="input-busqueda"
        placeholder="Buscar tarea o repuesto..."
        class="search-input"
        value="${n(t.busqueda)}"
      />
    </div>

    <!-- Lista de Ítems del Plan -->
    <div style="margin-top: 10px;">
      ${o.length===0?`
        <div class="card empty-state">
          No se encontraron ítems de mantenimiento para este filtro.
        </div>
      `:o.map(({item:r,estado:d,intKm:f,intMeses:b})=>{const m=t.itemsSeleccionados.has(r.id),v=T(d,["vencido","proximo","ok","desconocido"],"desconocido"),u=r.ultimaVezKm!==void 0&&r.ultimaVezKm!==null?f-(t.sesion.snapshot.vehiculo.kilometrajeActual-r.ultimaVezKm):null;let g=`Cada ${y(f)} km`;b&&(g+=` o ${b} meses`);let p="";return d==="vencido"&&u!==null&&u<0?p=`Vencido hace ${y(Math.abs(u))} km`:d==="proximo"&&u!==null?p=`Faltan ${y(u)} km`:d==="ok"?p=u!==null?`Al día (faltan ${y(u)} km)`:"Al día":p="Sin registro previo de cambio",`
          <div class="checklist-item ${m?"seleccionado":""}" data-item-id="${n(r.id)}">
            <div class="checkbox-custom">
              ${m?"✔":""}
            </div>
            <div style="flex: 1; min-width: 0;">
              <div style="display: flex; justify-content: space-between; align-items: flex-start; gap: 8px;">
                <span class="item-desc">${n(r.descripcion)}</span>
                <span class="estado-pill estado-${v}">
                  ${d==="vencido"?"⚠ Vencido":d==="proximo"?"⏱ Próximo":d==="ok"?"✔ Al día":"❔ Sin registro"}
                </span>
              </div>
              <div class="item-meta" style="margin-top: 4px;">
                <span>${n(g)}</span>
                <span style="font-weight: 600; color: ${d==="vencido"?"#FCA5A5":d==="proximo"?"#FCD34D":"inherit"};">
                  ${n(p)}
                </span>
              </div>
              ${r.esVigilanciaSwap?`
                <div style="margin-top: 4px;">
                  <span class="chip chip-swap" style="font-size: 11px; padding: 2px 8px;">Vigilancia Swap</span>
                </div>
              `:""}
            </div>
          </div>
        `}).join("")}
    </div>
  `}function Y(o){return`
    <div style="display: flex; flex-direction: column; gap: 12px; margin-top: 10px;">
      ${o.map(e=>`
        <div class="card" style="margin-bottom: 0;">
          <div style="display: flex; justify-content: space-between; align-items: flex-start;">
            <div>
              <div style="font-weight: 700; font-size: 16px;">${n($(e.kilometraje))}</div>
              <div style="font-size: 12px; color: var(--text-muted);">${n(e.fecha)} ${e.taller?`· ${n(e.taller)}`:""}</div>
            </div>
            <span class="estado-pill estado-ok" style="font-size: 10px;">
              ${e.nivelVerificacion==="selladoTaller"?"Nivel 3 · Sellado Taller":"Nivel 1 · Propietario"}
            </span>
          </div>

          <div style="margin-top: 10px; border-top: 1px solid var(--border); padding-top: 8px;">
            <div style="font-size: 12px; font-weight: 600; color: var(--text-muted); margin-bottom: 4px;">Trabajos realizados:</div>
            <ul style="padding-left: 18px; font-size: 13px;">
              ${(Array.isArray(e.items)?e.items:[]).map(a=>`<li>${n(a.descripcion)}</li>`).join("")}
            </ul>
          </div>

          ${e.costo?`
            <div style="margin-top: 8px; font-size: 13px; font-weight: 600; color: var(--primary);">
              Costo: ${n(M(e.costo))}
            </div>
          `:""}
        </div>
      `).join("")}
    </div>
  `}function G(){if(t.propuestaExito)return`
      <div class="modal-overlay">
        <div class="modal-content">
          <div class="success-card">
            <div class="success-icon">✔</div>
            <h2 class="success-title">¡Propuesta Enviada!</h2>
            <p class="success-desc">
              Tu propuesta de servicio fue enviada con éxito. El dueño del vehículo recibirá la notificación en su app para revisarla y sellarla como <strong>Nivel 3 (Sellado por taller)</strong>.
            </p>
            <button id="btn-cerrar-exito" class="btn btn-primary btn-block">
              Volver a la Ficha Técnica
            </button>
          </div>
        </div>
      </div>
    `;const o=t.sesion.snapshot.vehiculo.kilometrajeActual,e=typeof t.kmServicio=="number"?t.kmServicio:Number(t.kmServicio),a=e>o*1.2||e-o>5e4,i=Array.from(t.itemsSeleccionados.entries());return`
    <div class="modal-overlay">
      <div class="modal-content">
        <div style="display: flex; justify-content: space-between; align-items: center; margin-bottom: 16px;">
          <h2 style="font-family: var(--font-heading); font-size: 20px;">Registrar Servicio Realizado</h2>
          <button id="btn-cerrar-modal" class="btn btn-outline btn-sm" style="padding: 4px 10px; font-size: 18px;">✕</button>
        </div>

        <p style="font-size: 13px; color: var(--text-muted); margin-bottom: 18px;">
          Esta información se enviará al dueño del vehículo para sellar el mantenimiento en el historial técnico.
        </p>

        ${t.propuestaError?`
          <div class="error-box">
            ${n(t.propuestaError)}
          </div>
        `:""}

        <!-- Kilometraje y Fecha -->
        <div style="display: grid; grid-template-columns: 1fr 1fr; gap: 12px;">
          <div class="form-group">
            <label class="form-label">Odómetro del servicio (km)*</label>
            <input
              type="number"
              id="input-propuesta-km"
              class="form-input"
              value="${n(t.kmServicio)}"
              min="${n(o)}"
              step="1"
              required
            />
          </div>

          <div class="form-group">
            <label class="form-label">Fecha del servicio*</label>
            <input
              type="date"
              id="input-propuesta-fecha"
              class="form-input"
              value="${n(t.fechaServicio)}"
              max="${n(new Date().toISOString().split("T")[0])}"
              required
            />
          </div>
        </div>

        ${a?`
          <div class="warn-box" style="margin-bottom: 14px;">
            ⚠ <strong>Aviso:</strong> El kilometraje ingresado (${n($(e))}) es significativamente superior al odómetro previo (${n($(o))}). Verifica el tablero.
          </div>
        `:""}

        <!-- Trabajos incluidos -->
        <div class="form-group">
          <div style="display: flex; justify-content: space-between; align-items: center; margin-bottom: 8px;">
            <label class="form-label" style="margin-bottom: 0;">Trabajos realizados (${i.length})*</label>
            <button id="btn-toggle-extra" class="btn btn-outline btn-sm" type="button">
              ＋ Otro trabajo
            </button>
          </div>

          ${t.mostrarFormExtra?`
            <div class="extra-item-form">
              <div style="font-weight: 700; font-size: 13px; margin-bottom: 8px;">Agregar trabajo adicional:</div>
              <div style="display: grid; grid-template-columns: 1fr 1fr; gap: 8px; margin-bottom: 8px;">
                <select id="select-extra-cat" class="form-select">
                  <option value="motor">Motor</option>
                  <option value="transmision">Transmisión</option>
                  <option value="frenos">Frenos</option>
                  <option value="refrigeracion">Refrigeración</option>
                  <option value="suspension">Suspensión</option>
                  <option value="electrico">Eléctrico</option>
                  <option value="escape">Escape</option>
                  <option value="inspeccion">Inspección</option>
                </select>
                <select id="select-extra-comp" class="form-select">
                  <option value="motor">Aplica a: Motor</option>
                  <option value="transmision">Aplica a: Transmisión</option>
                  <option value="frenos">Aplica a: Frenos</option>
                  <option value="suspension">Aplica a: Suspensión</option>
                  <option value="otro">Aplica a: Otro</option>
                </select>
              </div>
              <input
                type="text"
                id="input-extra-desc"
                placeholder="Descripción del trabajo (ej: Cambio de correa accesoria)..."
                class="form-input"
                style="margin-bottom: 8px;"
                value="${n(t.extraDescripcion)}"
              />
              <div style="display: flex; gap: 8px; justify-content: flex-end;">
                <button id="btn-cancelar-extra" class="btn btn-outline btn-sm" type="button">Cancelar</button>
                <button id="btn-guardar-extra" class="btn btn-primary btn-sm" type="button">Agregar</button>
              </div>
            </div>
          `:""}

          ${i.length===0?`
            <div style="background: var(--surface-card); border: 1px dashed var(--border); padding: 14px; border-radius: var(--radius-sm); text-align: center; color: var(--text-muted); font-size: 13px;">
              No has seleccionado ningún trabajo del plan ni agregado trabajos adicionales.
            </div>
          `:`
            <div style="display: flex; flex-direction: column; gap: 6px; max-height: 200px; overflow-y: auto;">
              ${i.map(([s,r])=>`
                <div style="display: flex; justify-content: space-between; align-items: center; background: var(--surface-card); padding: 8px 12px; border-radius: var(--radius-sm); font-size: 13px; border: 1px solid var(--border);">
                  <div>
                    <span style="font-weight: 600;">${n(r.descripcion)}</span>
                    <span style="font-size: 11px; color: var(--text-muted); margin-left: 6px;">[${n(r.categoria)}]</span>
                  </div>
                  <button class="btn-eliminar-item" data-id="${n(s)}" style="background: none; border: none; color: var(--danger); cursor: pointer; font-size: 15px; padding: 2px 6px;">✕</button>
                </div>
              `).join("")}
            </div>
          `}
        </div>

        <!-- Taller y Mecánico -->
        <div style="display: grid; grid-template-columns: 1fr 1fr; gap: 12px;">
          <div class="form-group">
            <label class="form-label">Nombre del taller</label>
            <input
              type="text"
              id="input-propuesta-taller"
              placeholder="Ej: AutoMotors Bogotá"
              class="form-input"
              value="${n(t.taller)}"
            />
          </div>

          <div class="form-group">
            <label class="form-label">Mecánico responsable</label>
            <input
              type="text"
              id="input-propuesta-mecanico"
              placeholder="Ej: Juan Pérez"
              class="form-input"
              value="${n(t.mecanico)}"
            />
          </div>
        </div>

        <!-- Costo COP -->
        <div class="form-group">
          <label class="form-label">Costo total del servicio (COP opcional)</label>
          <input
            type="text"
            id="input-propuesta-costo"
            placeholder="$ 0"
            class="form-input"
            value="${n(t.costoTexto)}"
            inputmode="numeric"
          />
        </div>

        <!-- Notas -->
        <div class="form-group">
          <label class="form-label">Observaciones y recomendaciones técnicas</label>
          <textarea
            id="input-propuesta-notas"
            class="form-textarea"
            placeholder="Especificaciones de fluidos usados, estado general o recomendaciones para la próxima visita..."
          >${n(t.notas)}</textarea>
        </div>

        <!-- Acciones -->
        <div style="display: flex; gap: 10px; margin-top: 20px;">
          <button id="btn-cancelar-modal" class="btn btn-outline" style="flex: 1;">
            Cancelar
          </button>
          <button
            id="btn-enviar-propuesta"
            class="btn btn-success"
            style="flex: 2;"
            ${t.propuestaEnviando||i.length===0?"disabled":""}
          >
            ${t.propuestaEnviando?"Enviando...":"Enviar al Dueño"}
          </button>
        </div>
      </div>
    </div>
  `}function c(){if(t.cargando){S.innerHTML=H();return}if(t.error){S.innerHTML=J(),Z();return}if(!t.sesion){S.innerHTML=q(),Q();return}S.innerHTML=W(),_()}function Q(){const o=document.getElementById("form-ingreso"),e=document.getElementById("input-codigo");e&&(e.focus(),e.addEventListener("input",()=>{e.value=e.value.toUpperCase().trim()})),o==null||o.addEventListener("submit",a=>{if(a.preventDefault(),e&&e.value.trim().length===6){const i=e.value.trim();t.codigoOToken=i;const s=new URL(window.location.href);s.searchParams.set("c",i),window.history.pushState({},"",s.toString()),w(i)}})}function Z(){var o,e;(o=document.getElementById("btn-reintentar"))==null||o.addEventListener("click",()=>{t.codigoOToken?w(t.codigoOToken):(t.error=null,c())}),(e=document.getElementById("btn-otro-codigo"))==null||e.addEventListener("click",()=>{t.error=null,t.codigoOToken=null;const a=new URL(window.location.href);a.search="",window.history.pushState({},"",a.toString()),c()})}function _(){var e;document.querySelectorAll(".tab-btn[data-tab]").forEach(a=>{a.addEventListener("click",()=>{t.tab=a.dataset.tab,c()})}),document.querySelectorAll(".tab-btn[data-filtro]").forEach(a=>{a.addEventListener("click",()=>{t.filtroEstado=a.dataset.filtro,c()})});const o=document.getElementById("input-busqueda");o&&o.addEventListener("input",()=>{t.busqueda=o.value,c()}),document.querySelectorAll(".checklist-item[data-item-id]").forEach(a=>{a.addEventListener("click",()=>{const i=a.dataset.itemId;if(!i||!t.sesion)return;const s=t.sesion.snapshot.plan.items.find(r=>r.id===i);s&&N(s)})}),(e=document.getElementById("btn-abrir-propuesta"))==null||e.addEventListener("click",()=>{t.modalAbierto=!0,t.propuestaExito=!1,t.propuestaError=null,c()}),t.modalAbierto&&ee()}function ee(){var d,f,b,m,v,u,g;(d=document.getElementById("btn-cerrar-modal"))==null||d.addEventListener("click",()=>{t.modalAbierto=!1,c()}),(f=document.getElementById("btn-cancelar-modal"))==null||f.addEventListener("click",()=>{t.modalAbierto=!1,c()}),(b=document.getElementById("btn-cerrar-exito"))==null||b.addEventListener("click",()=>{t.modalAbierto=!1,t.propuestaExito=!1,t.itemsSeleccionados.clear(),c()});const o=document.getElementById("input-propuesta-km");o==null||o.addEventListener("input",()=>{t.kmServicio=o.value?Number(o.value):""});const e=document.getElementById("input-propuesta-fecha");e==null||e.addEventListener("change",()=>{t.fechaServicio=e.value});const a=document.getElementById("input-propuesta-taller");a==null||a.addEventListener("input",()=>{t.taller=a.value});const i=document.getElementById("input-propuesta-mecanico");i==null||i.addEventListener("input",()=>{t.mecanico=i.value});const s=document.getElementById("input-propuesta-costo");s==null||s.addEventListener("input",()=>{const p=s.value.replace(/\D/g,"");if(p){const l=parseInt(p,10);t.costo=l,t.costoTexto=M(l),s.value=t.costoTexto}else t.costo=null,t.costoTexto="",s.value=""});const r=document.getElementById("input-propuesta-notas");r==null||r.addEventListener("input",()=>{t.notas=r.value}),document.querySelectorAll(".btn-eliminar-item").forEach(p=>{p.addEventListener("click",l=>{l.stopPropagation();const x=p.dataset.id;x&&U(x)})}),(m=document.getElementById("btn-toggle-extra"))==null||m.addEventListener("click",()=>{t.mostrarFormExtra=!t.mostrarFormExtra,c()}),(v=document.getElementById("btn-cancelar-extra"))==null||v.addEventListener("click",()=>{t.mostrarFormExtra=!1,c()}),(u=document.getElementById("btn-guardar-extra"))==null||u.addEventListener("click",()=>{const p=document.getElementById("input-extra-desc"),l=document.getElementById("select-extra-cat"),x=document.getElementById("select-extra-comp");p&&l&&x&&(t.extraDescripcion=p.value,t.extraCategoria=l.value,t.extraComponente=x.value,K())}),(g=document.getElementById("btn-enviar-propuesta"))==null||g.addEventListener("click",()=>{R()})}B();
