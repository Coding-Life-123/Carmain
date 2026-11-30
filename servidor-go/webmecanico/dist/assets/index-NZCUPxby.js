var R=Object.defineProperty;var H=(o,e,a)=>e in o?R(o,e,{enumerable:!0,configurable:!0,writable:!0,value:a}):o[e]=a;var O=(o,e,a)=>H(o,typeof e!="symbol"?e+"":e,a);(function(){const e=document.createElement("link").relList;if(e&&e.supports&&e.supports("modulepreload"))return;for(const n of document.querySelectorAll('link[rel="modulepreload"]'))i(n);new MutationObserver(n=>{for(const r of n)if(r.type==="childList")for(const d of r.addedNodes)d.tagName==="LINK"&&d.rel==="modulepreload"&&i(d)}).observe(document,{childList:!0,subtree:!0});function a(n){const r={};return n.integrity&&(r.integrity=n.integrity),n.referrerPolicy&&(r.referrerPolicy=n.referrerPolicy),n.crossOrigin==="use-credentials"?r.credentials="include":n.crossOrigin==="anonymous"?r.credentials="omit":r.credentials="same-origin",r}function i(n){if(n.ep)return;n.ep=!0;const r=a(n);fetch(n.href,r)}})();class x extends Error{constructor(a,i){super(a);O(this,"status");this.status=i,this.name="ApiError"}}async function V(o){const e=await fetch(`/api/sesion/${encodeURIComponent(o)}`,{headers:{Accept:"application/json"}});if(!e.ok)throw e.status===404?new x("La sesión no existe o ya ha expirado.",404):e.status===429?new x("Demasiadas solicitudes. Por favor espera un momento.",429):new x(`Error del servidor (${e.status})`,e.status);return e.json()}async function J(o,e){const a=await fetch(`/api/sesion/${encodeURIComponent(o)}/propuesta`,{method:"POST",headers:{"Content-Type":"application/json",Accept:"application/json"},body:JSON.stringify(e)});if(!a.ok){if(a.status===413)throw new x("El tamaño del reporte excede el límite permitido (64 KB).",413);if(a.status===404)throw new x("La sesión ya no está activa para recibir propuestas.",404);const i=await a.json().catch(()=>({}));throw new x(i.error||`Error enviando propuesta (${a.status})`,a.status)}return a.json()}function q(o,e){return e==="severo"?o.intervaloSeveroKm??Math.round(o.intervaloKm*.7):o.intervaloKm}function F(o,e){if(!(o.intervaloMeses===void 0||o.intervaloMeses===null))return e==="severo"?Math.floor(o.intervaloMeses/2):o.intervaloMeses}function Q(o,e){const a=new Date(o.getTime()),i=a.getDate();a.setDate(1),a.setMonth(a.getMonth()+e);const n=new Date(a.getFullYear(),a.getMonth()+1,0).getDate();return a.setDate(Math.min(i,n)),a}function W(o,e,a){if(e>0&&(o.ultimaVezKm===void 0||o.ultimaVezKm===null)&&(o.ultimaVezFecha===void 0||o.ultimaVezFecha===null))return"desconocido";const i=q(o,a),n=F(o,a),r=o.ultimaVezKm??0,d=e-r,u=i-d,y=Math.min(Math.max(Math.round(i*.12),500),1e4);let f=!1,b=!1;u<=0?f=!0:u<=y&&(b=!0);let $=!1,m=!1;if(n!==void 0&&o.ultimaVezFecha){const p=new Date(o.ultimaVezFecha);if(!isNaN(p.getTime())){const v=Q(p,n),h=new Date,k=Math.floor((v.getTime()-h.getTime())/(1e3*60*60*24)),M=Math.min(Math.max(Math.round(n*30.4375*.12),7),45);k<=0?$=!0:k<=M&&(m=!0)}}return f||$?"vencido":b||m?"proximo":"ok"}function E(o){const e=Math.round(o).toString().split("");let a="";for(let i=0;i<e.length;i++)i>0&&(e.length-i)%3===0&&(a+="."),a+=e[i];return a}function N(o){return o<0?`-$ ${E(Math.abs(o))}`:`$ ${E(o)}`}function w(o){return`${E(o)} km`}const t={codigoOToken:null,cargando:!1,error:null,sesion:null,tab:"plan",filtroEstado:"todos",busqueda:"",itemsSeleccionados:new Map,modalAbierto:!1,propuestaEnviando:!1,propuestaExito:!1,propuestaError:null,kmServicio:"",fechaServicio:new Date().toISOString().split("T")[0],taller:"",mecanico:"",costo:null,costoTexto:"",notas:"",mostrarFormExtra:!1,extraCategoria:"motor",extraComponente:"motor",extraDescripcion:""},L=document.getElementById("app");function X(){const o=new URLSearchParams(window.location.search),e=o.get("s")||o.get("token"),a=o.get("c")||o.get("codigo");if((e||a)&&window.history.replaceState({},"",window.location.pathname),e)t.codigoOToken=e,S(e);else if(a)t.codigoOToken=a,S(a);else{const i=window.location.pathname.split("/").filter(Boolean),n=i.indexOf("m");if(n!==-1&&i[n+1]){const r=i[n+1];t.codigoOToken=r,S(r)}else l()}}let C=null,P=0,j=!1;function A(){C&&(C.close(),C=null)}function T(o){A(),!(!t.sesion&&t.error===o)&&(t.sesion=null,t.modalAbierto=!1,t.propuestaEnviando=!1,t.propuestaExito=!1,t.propuestaError=null,t.itemsSeleccionados.clear(),t.error=o,l())}async function U(){if(!t.sesion||!t.codigoOToken||j)return;const o=Date.now();if(!(o-P<2500)){P=o,j=!0;try{await V(t.codigoOToken)}catch(e){e instanceof x&&e.status===404&&T("El propietario revocó el acceso a esta ficha o la sesión expiró.")}finally{j=!1}}}function Y(o){if(A(),typeof EventSource>"u")return;const e=new EventSource(`/api/sesion/${encodeURIComponent(o)}/eventos`);C=e,e.addEventListener("revocada",()=>{T("El propietario revocó el acceso a esta ficha.")}),e.addEventListener("expirada",()=>{T("La sesión de acceso ha expirado.")}),e.addEventListener("error",()=>{U()})}async function S(o){A(),t.cargando=!0,t.error=null,l();try{const e=await V(o);t.sesion=e,t.kmServicio=e.snapshot.vehiculo.kilometrajeActual,t.cargando=!1,l(),Y(o)}catch(e){t.cargando=!1,e instanceof x?t.error=e.message:t.error="No se pudo conectar con el servidor. Verifica tu conexión.",l()}}function G(o){const a=new Date(o).getTime()-Date.now();if(a<=0)return"Expirada";const i=Math.floor(a/6e4);if(i<60)return`Expira en ${i}m`;const n=Math.floor(i/60);return n<24?`Expira en ${n}h ${i%60}m`:`Expira en ${Math.floor(n/24)}d`}function s(o){return String(o??"").replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;").replace(/"/g,"&quot;").replace(/'/g,"&#39;")}function K(o,e,a){const i=String(o??"");return e.includes(i)?i:a}function Z(){if(typeof crypto<"u"&&typeof crypto.randomUUID=="function")return crypto.randomUUID();const o=new Uint8Array(16);typeof crypto<"u"&&typeof crypto.getRandomValues=="function"&&crypto.getRandomValues(o),o[6]=o[6]&15|64,o[8]=o[8]&63|128;const e=Array.from(o,a=>a.toString(16).padStart(2,"0")).join("");return`${e.slice(0,8)}-${e.slice(8,12)}-${e.slice(12,16)}-${e.slice(16,20)}-${e.slice(20)}`}function _(o){t.itemsSeleccionados.has(o.id)?t.itemsSeleccionados.delete(o.id):t.itemsSeleccionados.set(o.id,{itemId:o.id,categoria:o.categoria,componenteAplica:o.componenteAplica,descripcion:o.descripcion}),l()}function ee(o){t.itemsSeleccionados.delete(o),l()}function te(){const o=t.extraDescripcion.trim();if(!o)return;const e=`extra-${Date.now()}`;t.itemsSeleccionados.set(e,{categoria:t.extraCategoria,componenteAplica:t.extraComponente,descripcion:o}),t.extraDescripcion="",t.mostrarFormExtra=!1,l()}async function oe(){if(!t.sesion||!t.codigoOToken)return;const o=typeof t.kmServicio=="number"?t.kmServicio:Number(t.kmServicio);if(isNaN(o)||o<0){t.propuestaError="Ingresa un kilometraje válido.",l();return}const e=t.sesion.snapshot.vehiculo.kilometrajeActual;if(o<e){t.propuestaError=`El kilometraje (${w(o)}) no puede ser menor al actual (${w(e)}).`,l();return}if(t.itemsSeleccionados.size===0){t.propuestaError="Debes marcar o agregar al menos un trabajo realizado.",l();return}t.propuestaEnviando=!0,t.propuestaError=null,l();try{const a=Array.from(t.itemsSeleccionados.values()),i={schema:1,id:Z(),creadaEn:new Date().toISOString(),mecanico:{taller:t.taller.trim()||void 0,nombre:t.mecanico.trim()||void 0},kilometraje:o,fecha:t.fechaServicio,costo:t.costo??void 0,moneda:"COP",notas:t.notas.trim()||void 0,itemsRealizados:a};await J(t.codigoOToken,i),t.propuestaEnviando=!1,t.propuestaExito=!0,l()}catch(a){if(t.propuestaEnviando=!1,a instanceof x&&a.status===404){T("El propietario revocó el acceso a esta ficha o la sesión expiró.");return}a instanceof x?t.propuestaError=a.message:t.propuestaError="Error al enviar el reporte. Verifica tu conexión e inténtalo de nuevo.",l()}}const g={lock:'<svg width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="11" width="18" height="11" rx="2"/><path d="M7 11V7a5 5 0 0 1 10 0v4"/></svg>',search:'<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="11" cy="11" r="8"/><path d="m21 21-4.3-4.3"/></svg>',check:'<svg width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"><path d="M20 6 9 17l-5-5"/></svg>',checkLg:'<svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M20 6 9 17l-5-5"/></svg>',close:'<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M18 6 6 18"/><path d="m6 6 12 12"/></svg>',alert:'<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="10"/><line x1="12" y1="8" x2="12" y2="12"/><line x1="12" y1="16" x2="12.01" y2="16"/></svg>',wrench:'<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M14.7 6.3a1 1 0 0 0 0 1.4l1.6 1.6a1 1 0 0 0 1.4 0l3.77-3.77a6 6 0 0 1-7.94 7.94l-6.91 6.91a2.12 2.12 0 0 1-3-3l6.91-6.91a6 6 0 0 1 7.94-7.94l-3.76 3.76z"/></svg>',plus:'<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 5v14"/><path d="M5 12h14"/></svg>'};function I(o,e=!1){return`
    <header class="top-bar">
      <div class="top-bar-inner">
        <div class="brand">
          <div class="brand-mark">C</div>
          <div>
            <div class="brand-title">CarMain · Taller</div>
            <div class="brand-sub">${s(o)}</div>
          </div>
        </div>
        ${e?`<div class="badge-readonly">${g.lock}<span>Solo lectura</span></div>`:""}
      </div>
    </header>
  `}function ae(){return`
    ${I("Portal de taller")}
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
  `}function ie(){return`
    ${I("Cargando ficha...")}
    <div class="container container-narrow" style="text-align: center; padding-top: 72px;">
      <div class="spinner"></div>
      <p style="color: var(--text-muted); font-size: 14px;">Cargando ficha del vehículo...</p>
    </div>
  `}function ne(){return`
    ${I("Portal de taller")}
    <div class="container container-narrow">
      <div class="card ingreso-card">
        <div style="color: var(--warn); display: inline-flex; margin-bottom: 10px;">
          ${g.alert}
        </div>
        <h2 class="ingreso-title">No se pudo abrir la ficha</h2>
        <p class="ingreso-desc" style="margin-bottom: 22px;">
          ${s(t.error||"La sesión no existe o ha expirado.")}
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
  `}function se(){var B;const o=t.sesion,e=o.snapshot.vehiculo,a=o.snapshot.plan,i=o.snapshot.historial||[],n=a.items.map(c=>({item:c,estado:W(c,e.kilometrajeActual,e.tipoUso),intKm:q(c,e.tipoUso),intMeses:F(c,e.tipoUso)})),r=n.filter(c=>c.estado==="vencido").length,d=n.filter(c=>c.estado==="proximo").length,u=n.filter(c=>c.estado==="ok").length,y=n.filter(c=>c.estado==="desconocido").length,f=a.alertasIngenieria||[],b=t.busqueda.toLowerCase().trim(),$=n.filter(c=>t.filtroEstado!=="todos"&&c.estado!==t.filtroEstado?!1:b?c.item.descripcion.toLowerCase().includes(b)||c.item.categoria.toLowerCase().includes(b):!0).sort((c,D)=>{const z={vencido:0,proximo:1,desconocido:2,ok:3};return z[c.estado]-z[D.estado]}),m=G(o.expiraEn),p=((B=o.respuesta)==null?void 0:B.estado)==="aceptada",v=o.respuesta?`
      <div class="decision-banner">
        <div class="decision-icon ${p?"ok":"danger"}">
          ${p?g.check:g.close}
        </div>
        <div>
          <div style="font-weight: 600; font-size: 14px;">
            El dueño ${p?"aceptó tu propuesta":"rechazó tu propuesta"}
          </div>
          <div style="font-size: 12px; color: var(--text-muted);">
            ${s(new Date(o.respuesta.respondidaEn).toLocaleDateString("es-CO"))}
          </div>
        </div>
      </div>`:"",h=[e.trim,e.placa].filter(Boolean).map(c=>s(c)).join(" · "),k=e.tipoVehiculo==="motocicleta",M=e.motor.cilindrada?k?`${Math.round(e.motor.cilindrada*1e3)} cc`:`${s(e.motor.cilindrada)}L`:"";return`
    ${I(m,!0)}
    <div class="container">
      ${v}

      <!-- Cabecera del Vehículo -->
      <div class="card">
        <div class="vehiculo-title">
          ${s(e.marca)} ${s(e.modelo)} ${s(e.anio)}
        </div>
        ${h?`<div class="vehiculo-sub">${h}</div>`:""}

        <div class="metrics-strip">
          <div class="metric-cell">
            <div class="metric-label">Odómetro</div>
            <div class="metric-val tabular">${s(w(e.kilometrajeActual))}</div>
          </div>
          <div class="metric-cell">
            <div class="metric-label">${k?"Transmisión":"Tracción"}</div>
            <div class="metric-val">${s(e.drivetrain)}</div>
          </div>
          <div class="metric-cell">
            <div class="metric-label">Uso</div>
            <div class="metric-val">${e.tipoUso==="severo"?"Severo":"Normal"}</div>
          </div>
        </div>

        ${e.vin?`
          <div class="chip-row">
            <span class="chip-quiet tabular">VIN · ${s(e.vin)}</span>
          </div>
        `:""}

        ${e.notasUso?`
          <div class="note-box">
            Nota del propietario: ${s(e.notasUso)}
          </div>
        `:""}
      </div>

      <!-- Tren motriz agrupado -->
      <div class="section-header">
        <span>Componentes mecánicos</span>
        ${e.motor.esSwap||e.transmision.esSwap?'<span class="chip-quiet chip-swap">Con Swap</span>':""}
      </div>
      <div class="grouped-card">
        <div class="grouped-section">
          <div class="comp-head">
            <span class="comp-title">Motor · ${s(e.motor.codigo)}</span>
            ${e.motor.esSwap?`<span class="chip-quiet chip-swap">Swap (OEM: ${s(e.motor.original||"N/D")})</span>`:""}
          </div>
          <div class="specs-grid">
            ${M?`<div><div class="spec-label">Cilindrada</div><div class="spec-value tabular">${s(M)} ${e.motor.cilindros?`(${s(e.motor.cilindros)} cil)`:""}</div></div>`:""}
            ${e.motor.aspiracion?`<div><div class="spec-label">Aspiración</div><div class="spec-value">${s(e.motor.aspiracion)}</div></div>`:""}
            ${e.motor.potenciaHp?`<div><div class="spec-label">Potencia</div><div class="spec-value tabular">${s(e.motor.potenciaHp)} HP</div></div>`:""}
            ${e.motor.torqueNm?`<div><div class="spec-label">Torque</div><div class="spec-value tabular">${s(e.motor.torqueNm)} Nm</div></div>`:""}
            ${e.motor.combustible?`<div><div class="spec-label">Combustible</div><div class="spec-value">${s(e.motor.combustible)}</div></div>`:""}
          </div>
        </div>

        <div class="grouped-section">
          <div class="comp-head">
            <span class="comp-title">Transmisión · ${s(e.transmision.codigo)}</span>
            ${e.transmision.esSwap?`<span class="chip-quiet chip-swap">Swap (OEM: ${s(e.transmision.original||"N/D")})</span>`:""}
          </div>
          <div class="specs-grid">
            ${e.transmision.tipo?`<div><div class="spec-label">Tipo</div><div class="spec-value">${s(e.transmision.tipo)}</div></div>`:""}
            ${e.transmision.marchas?`<div><div class="spec-label">Marchas</div><div class="spec-value tabular">${s(e.transmision.marchas)} vel</div></div>`:""}
          </div>
        </div>
      </div>

      <!-- Alertas técnicas / Swap -->
      ${f.length>0?`
        <div class="section-header">
          <span>Vigilancia técnica</span>
          <span class="tabular">${f.length}</span>
        </div>
        <div class="grouped-card">
          ${f.map(c=>`
              <div class="alerta-row">
                <span class="sev-dot ${K(c.severidad,["alta","media","recomendacion"],"media")}"></span>
                <div style="flex: 1; min-width: 0;">
                  <div class="alerta-titulo">${s(c.titulo)}</div>
                  <div class="alerta-meta">${s(c.componenteAfectado)} · ${s(c.vector)}</div>
                  <div class="alerta-desc">${s(c.diagnostico)}</div>
                  ${c.recomendacionUpgrade?`<div class="alerta-upgrade">Sugerencia: ${s(c.recomendacionUpgrade)}</div>`:""}
                </div>
              </div>
            `).join("")}
        </div>
      `:""}

      <!-- Segmentado neutro Plan / Historial -->
      <div class="segmented" role="tablist">
        <button class="seg-btn tab-btn ${t.tab==="plan"?"activo":""}" data-tab="plan">
          Plan de mantenimiento
        </button>
        ${i.length>0?`
          <button class="seg-btn tab-btn ${t.tab==="historial"?"activo":""}" data-tab="historial">
            Historial (${i.length})
          </button>
        `:""}
      </div>

      ${t.tab==="plan"?re($,r,d,u,y):""}
      ${t.tab==="historial"?ce(i):""}

      <!-- Barra inferior flotante -->
      <div class="bottom-bar">
        <div class="bottom-bar-inner">
          <button id="btn-abrir-propuesta" class="btn btn-primary btn-block">
            ${g.wrench}
            <span>Registrar servicio${t.itemsSeleccionados.size>0?` (${t.itemsSeleccionados.size})`:""}</span>
          </button>
        </div>
      </div>

      ${t.modalAbierto?le():""}
    </div>
  `}function re(o,e,a,i,n){const r=e+a+i+n;return`
    <!-- Buscador -->
    <div class="search-wrap">
      <span class="search-icon">${g.search}</span>
      <input
        type="search"
        id="input-busqueda"
        placeholder="Buscar tarea o repuesto..."
        class="search-input"
        value="${s(t.busqueda)}"
      />
    </div>

    <!-- Filtros discretos -->
    <div class="filtro-chips">
      <button class="chip-btn tab-btn ${t.filtroEstado==="todos"?"activo":""}" data-filtro="todos">
        Todos <span class="tabular">(${r})</span>
      </button>
      <button class="chip-btn tab-btn ${t.filtroEstado==="vencido"?"activo":""}" data-filtro="vencido">
        <span class="dot dot-vencido"></span> Vencidos <span class="tabular">(${e})</span>
      </button>
      <button class="chip-btn tab-btn ${t.filtroEstado==="proximo"?"activo":""}" data-filtro="proximo">
        <span class="dot dot-proximo"></span> Próximos <span class="tabular">(${a})</span>
      </button>
      <button class="chip-btn tab-btn ${t.filtroEstado==="ok"?"activo":""}" data-filtro="ok">
        <span class="dot dot-ok"></span> Al día <span class="tabular">(${i})</span>
      </button>
      <button class="chip-btn tab-btn ${t.filtroEstado==="desconocido"?"activo":""}" data-filtro="desconocido">
        <span class="dot dot-desconocido"></span> Sin registro <span class="tabular">(${n})</span>
      </button>
    </div>

    <!-- Lista agrupada -->
    ${o.length===0?`
      <div class="card empty-state">
        No se encontraron ítems de mantenimiento para este filtro.
      </div>
    `:`
      <div class="grouped-card">
        ${o.map(({item:d,estado:u,intKm:y,intMeses:f})=>{const b=t.itemsSeleccionados.has(d.id),$=K(u,["vencido","proximo","ok","desconocido"],"desconocido"),m=d.ultimaVezKm!==void 0&&d.ultimaVezKm!==null?y-(t.sesion.snapshot.vehiculo.kilometrajeActual-d.ultimaVezKm):null;let p=`Cada ${E(y)} km`;f&&(p+=` · ${f} m`);let v="";u==="vencido"&&m!==null&&m<0?v=`Vencido hace ${E(Math.abs(m))} km`:u==="proximo"&&m!==null?v=`Faltan ${E(m)} km`:u==="ok"?v=m!==null?`Faltan ${E(m)} km`:"Al día":v="Sin registro previo";const h=u==="vencido"?"Vencido":u==="proximo"?"Próximo":u==="ok"?"Al día":"Sin registro";return`
            <div class="checklist-row checklist-item ${b?"seleccionado":""}" data-item-id="${s(d.id)}">
              <div class="check-circle">
                ${b?g.check:""}
              </div>
              <div style="flex: 1; min-width: 0;">
                <div class="item-head">
                  <span class="item-desc">${s(d.descripcion)}</span>
                  <span class="estado-pill estado-${$}">${h}</span>
                </div>
                <div class="item-meta tabular">
                  <span>${s(p)}</span>
                  <span style="font-weight: 500; color: ${u==="vencido"?"var(--danger)":u==="proximo"?"var(--warn)":"var(--text-muted)"};">
                    ${s(v)}
                  </span>
                </div>
                ${d.esVigilanciaSwap?`
                  <div style="margin-top: 6px;">
                    <span class="chip-quiet chip-swap">Vigilancia Swap</span>
                  </div>
                `:""}
              </div>
            </div>
          `}).join("")}
      </div>
    `}
  `}function ce(o){return`
    <div class="grouped-card">
      ${o.map(e=>`
        <div class="grouped-section">
          <div style="display: flex; justify-content: space-between; align-items: flex-start; gap: 10px;">
            <div>
              <div class="tabular" style="font-weight: 600; font-size: 15px;">${s(w(e.kilometraje))}</div>
              <div class="tabular" style="font-size: 12.5px; color: var(--text-muted);">${s(e.fecha)}${e.taller?` · ${s(e.taller)}`:""}</div>
            </div>
            <span class="estado-pill estado-ok">
              ${e.nivelVerificacion==="selladoTaller"?"Sellado taller":"Propietario"}
            </span>
          </div>

          <ul style="margin-top: 8px; padding-left: 18px; font-size: 13.5px; color: var(--text);">
            ${(Array.isArray(e.items)?e.items:[]).map(a=>`<li>${s(a.descripcion)}</li>`).join("")}
          </ul>

          ${e.costo?`
            <div class="tabular" style="margin-top: 8px; font-size: 13px; font-weight: 600; color: var(--text-muted);">
              Total: ${s(N(e.costo))}
            </div>
          `:""}
        </div>
      `).join("")}
    </div>
  `}function le(){if(t.propuestaExito)return`
      <div class="modal-overlay">
        <div class="modal-content">
          <div class="drag-handle"></div>
          <div class="success-card">
            <div class="success-icon">${g.checkLg}</div>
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
    `;const o=t.sesion.snapshot.vehiculo.kilometrajeActual,e=typeof t.kmServicio=="number"?t.kmServicio:Number(t.kmServicio),a=e>o*1.2||e-o>5e4,i=Array.from(t.itemsSeleccionados.entries());return`
    <div class="modal-overlay">
      <div class="modal-content">
        <div class="drag-handle"></div>
        <div style="display: flex; justify-content: space-between; align-items: center; margin-bottom: 6px;">
          <h2 style="font-size: 18px; font-weight: 700; letter-spacing: -0.3px;">Registrar servicio</h2>
          <button id="btn-cerrar-modal" class="icon-btn-close" type="button" aria-label="Cerrar">${g.close}</button>
        </div>

        <p style="font-size: 13px; color: var(--text-muted); margin-bottom: 16px;">
          Se enviará al dueño para aprobarlo y actualizar el historial del vehículo.
        </p>

        ${t.propuestaError?`
          <div class="error-box">${s(t.propuestaError)}</div>
        `:""}

        <div class="grid-2">
          <div class="form-group">
            <label class="form-label">Odómetro (km)*</label>
            <input
              type="number"
              id="input-propuesta-km"
              class="form-input tabular"
              value="${s(t.kmServicio)}"
              min="${s(o)}"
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
              value="${s(t.fechaServicio)}"
              max="${s(new Date().toISOString().split("T")[0])}"
              required
            />
          </div>
        </div>

        ${a?`
          <div class="warn-box">
            El kilometraje ingresado (${s(w(e))}) supera ampliamente el previo (${s(w(o))}). Verifica el tablero.
          </div>
        `:""}

        <div class="form-group">
          <div style="display: flex; justify-content: space-between; align-items: center; margin-bottom: 8px;">
            <label class="form-label" style="margin-bottom: 0;">Trabajos realizados (${i.length})</label>
            <button id="btn-toggle-extra" class="btn btn-secondary btn-sm" type="button">
              ${g.plus}<span>Adicional</span>
            </button>
          </div>

          ${t.mostrarFormExtra?`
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
                value="${s(t.extraDescripcion)}"
              />
              <div style="display: flex; gap: 8px; justify-content: flex-end;">
                <button id="btn-cancelar-extra" class="btn btn-outline btn-sm" type="button">Cancelar</button>
                <button id="btn-guardar-extra" class="btn btn-primary btn-sm" type="button">Agregar</button>
              </div>
            </div>
          `:""}

          ${i.length===0?`
            <div class="empty-state" style="border: 1px dashed var(--hairline); border-radius: 12px; padding: 14px;">
              Marca ítems de la lista o agrega un trabajo adicional.
            </div>
          `:`
            <div class="selected-list">
              ${i.map(([n,r])=>`
                <div class="selected-row">
                  <div>
                    <span style="font-weight: 600;">${s(r.descripcion)}</span>
                    <span style="font-size: 11.5px; color: var(--text-muted); margin-left: 6px;">${s(r.categoria)}</span>
                  </div>
                  <button class="btn-eliminar-item icon-btn-close" type="button" data-id="${s(n)}" aria-label="Quitar">${g.close}</button>
                </div>
              `).join("")}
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
              value="${s(t.taller)}"
            />
          </div>

          <div class="form-group">
            <label class="form-label">Mecánico</label>
            <input
              type="text"
              id="input-propuesta-mecanico"
              placeholder="Ej: Juan Pérez"
              class="form-input"
              value="${s(t.mecanico)}"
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
            value="${s(t.costoTexto)}"
            inputmode="numeric"
          />
        </div>

        <div class="form-group">
          <label class="form-label">Observaciones técnicas</label>
          <textarea
            id="input-propuesta-notas"
            class="form-textarea"
            placeholder="Fluidos utilizados, hallazgos o recomendaciones..."
          >${s(t.notas)}</textarea>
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
            ${t.propuestaEnviando||i.length===0?"disabled":""}
          >
            ${t.propuestaEnviando?"Enviando...":"Enviar al dueño"}
          </button>
        </div>
      </div>
    </div>
  `}function l(){if(t.cargando){L.innerHTML=ie();return}if(t.error){L.innerHTML=ne(),pe();return}if(!t.sesion){L.innerHTML=ae(),de();return}L.innerHTML=se(),ue()}function de(){const o=document.getElementById("form-ingreso"),e=document.getElementById("input-codigo");e&&(e.focus(),e.addEventListener("input",()=>{e.value=e.value.toUpperCase().trim()})),o==null||o.addEventListener("submit",a=>{if(a.preventDefault(),e&&e.value.trim().length===6){const i=e.value.trim();t.codigoOToken=i;const n=new URL(window.location.href);n.searchParams.set("c",i),window.history.pushState({},"",n.toString()),S(i)}})}function pe(){var o,e;(o=document.getElementById("btn-reintentar"))==null||o.addEventListener("click",()=>{t.codigoOToken?S(t.codigoOToken):(t.error=null,l())}),(e=document.getElementById("btn-otro-codigo"))==null||e.addEventListener("click",()=>{A(),t.error=null,t.codigoOToken=null;const a=new URL(window.location.href);a.search="",window.history.pushState({},"",a.toString()),l()})}function ue(){var e;document.querySelectorAll(".tab-btn[data-tab]").forEach(a=>{a.addEventListener("click",()=>{t.tab=a.dataset.tab,l()})}),document.querySelectorAll(".tab-btn[data-filtro]").forEach(a=>{a.addEventListener("click",()=>{t.filtroEstado=a.dataset.filtro,l()})});const o=document.getElementById("input-busqueda");o&&o.addEventListener("input",()=>{const a=o.selectionStart,i=o.selectionEnd;t.busqueda=o.value,l();const n=document.getElementById("input-busqueda");n&&(n.focus(),a!==null&&i!==null&&n.setSelectionRange(a,i))}),document.querySelectorAll(".checklist-item[data-item-id]").forEach(a=>{a.addEventListener("click",()=>{const i=a.dataset.itemId;if(!i||!t.sesion)return;const n=t.sesion.snapshot.plan.items.find(r=>r.id===i);n&&_(n)})}),(e=document.getElementById("btn-abrir-propuesta"))==null||e.addEventListener("click",()=>{t.modalAbierto=!0,t.propuestaExito=!1,t.propuestaError=null,l()}),t.modalAbierto&&ve()}function ve(){var d,u,y,f,b,$,m;(d=document.getElementById("btn-cerrar-modal"))==null||d.addEventListener("click",()=>{t.modalAbierto=!1,l()}),(u=document.getElementById("btn-cancelar-modal"))==null||u.addEventListener("click",()=>{t.modalAbierto=!1,l()}),(y=document.getElementById("btn-cerrar-exito"))==null||y.addEventListener("click",()=>{t.modalAbierto=!1,t.propuestaExito=!1,t.itemsSeleccionados.clear(),l()});const o=document.getElementById("input-propuesta-km");o==null||o.addEventListener("input",()=>{t.kmServicio=o.value?Number(o.value):""});const e=document.getElementById("input-propuesta-fecha");e==null||e.addEventListener("change",()=>{t.fechaServicio=e.value});const a=document.getElementById("input-propuesta-taller");a==null||a.addEventListener("input",()=>{t.taller=a.value});const i=document.getElementById("input-propuesta-mecanico");i==null||i.addEventListener("input",()=>{t.mecanico=i.value});const n=document.getElementById("input-propuesta-costo");n==null||n.addEventListener("input",()=>{const p=n.value.replace(/\D/g,"");if(p){const v=parseInt(p,10);t.costo=v,t.costoTexto=N(v),n.value=t.costoTexto}else t.costo=null,t.costoTexto="",n.value=""});const r=document.getElementById("input-propuesta-notas");r==null||r.addEventListener("input",()=>{t.notas=r.value}),document.querySelectorAll(".btn-eliminar-item").forEach(p=>{p.addEventListener("click",v=>{v.stopPropagation();const h=p.dataset.id;h&&ee(h)})}),(f=document.getElementById("btn-toggle-extra"))==null||f.addEventListener("click",()=>{t.mostrarFormExtra=!t.mostrarFormExtra,l()}),(b=document.getElementById("btn-cancelar-extra"))==null||b.addEventListener("click",()=>{t.mostrarFormExtra=!1,l()}),($=document.getElementById("btn-guardar-extra"))==null||$.addEventListener("click",()=>{const p=document.getElementById("input-extra-desc"),v=document.getElementById("select-extra-cat"),h=document.getElementById("select-extra-comp");p&&v&&h&&(t.extraDescripcion=p.value,t.extraCategoria=v.value,t.extraComponente=h.value,te())}),(m=document.getElementById("btn-enviar-propuesta"))==null||m.addEventListener("click",()=>{oe()})}document.addEventListener("visibilitychange",()=>{document.visibilityState==="visible"&&U()});X();
