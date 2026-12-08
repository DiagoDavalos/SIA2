// Cálculo de cuotas del formulario de canje (vista previa; el servidor recalcula y valida todo)
(function () {
  const form = document.getElementById('form-canje');
  if (!form) return;

  const checks = form.querySelectorAll('.chk-deuda');
  const nInput = document.getElementById('n_letras');
  const primera = document.getElementById('primer_venc');
  const intervalo = document.getElementById('intervalo');
  const tbody = document.getElementById('tabla-letras');
  const totalEl = document.getElementById('total-canje');
  const btnGuardar = document.getElementById('btn-guardar');
  const btnGenerar = document.getElementById('btn-generar');

  const soles = (n) => 'S/ ' + n.toLocaleString('es-PE', { minimumFractionDigits: 2, maximumFractionDigits: 2 });

  function aIso(fecha) {
    const y = fecha.getFullYear();
    const m = String(fecha.getMonth() + 1).padStart(2, '0');
    const d = String(fecha.getDate()).padStart(2, '0');
    return `${y}-${m}-${d}`;
  }
  function sumarDias(iso, dias) {
    const [y, m, d] = iso.split('-').map(Number);
    const f = new Date(y, m - 1, d);
    f.setDate(f.getDate() + dias);
    return aIso(f);
  }

  // Primer vencimiento sugerido: hoy + 30 días
  primera.value = sumarDias(form.dataset.hoy, 30);

  function totalCentimos() {
    let total = 0;
    checks.forEach((c) => {
      if (c.checked) {
        const v = parseFloat(document.getElementById('monto_' + c.dataset.id).value);
        if (!isNaN(v) && v > 0) total += Math.round(v * 100);
      }
    });
    return total;
  }

  function cuotas(total, n) {
    const base = Math.floor(total / n);
    const lista = Array(n).fill(base);
    lista[n - 1] = total - base * (n - 1);
    return lista;
  }

  function actualizarMontos() {
    const total = totalCentimos();
    totalEl.textContent = soles(total / 100);
    const celdas = tbody.querySelectorAll('.monto-letra');
    if (celdas.length) {
      const reparto = cuotas(total, celdas.length);
      celdas.forEach((c, i) => (c.textContent = soles(reparto[i] / 100)));
    }
    btnGuardar.disabled = !(total > 0 && celdas.length > 0);
  }

  function generarCronograma() {
    const n = Math.max(1, Math.min(36, parseInt(nInput.value, 10) || 1));
    const dias = Math.max(1, parseInt(intervalo.value, 10) || 30);
    if (!primera.value) primera.value = sumarDias(form.dataset.hoy, 30);
    tbody.innerHTML = '';
    for (let i = 0; i < n; i++) {
      const tr = document.createElement('tr');
      tr.innerHTML =
        `<td>Letra ${i + 1} de ${n}</td>` +
        `<td><input type="date" name="vencimiento" class="form-control form-control-sm" style="max-width:200px" ` +
        `min="${sumarDias(form.dataset.hoy, 1)}" value="${sumarDias(primera.value, i * dias)}" required></td>` +
        `<td class="num monto-letra"></td>`;
      tbody.appendChild(tr);
    }
    actualizarMontos();
  }

  checks.forEach((c) => {
    c.addEventListener('change', () => {
      document.getElementById('monto_' + c.dataset.id).disabled = !c.checked;
      if (!tbody.querySelector('.monto-letra')) generarCronograma(); else actualizarMontos();
    });
  });
  form.querySelectorAll('.monto-deuda').forEach((i) => i.addEventListener('input', actualizarMontos));
  btnGenerar.addEventListener('click', generarCronograma);
  nInput.addEventListener('change', generarCronograma);

  // Evita enviar el formulario si el total es cero
  form.addEventListener('submit', (e) => {
    if (totalCentimos() <= 0) { e.preventDefault(); alert('Marca al menos una deuda con monto mayor a cero.'); }
  });
})();
