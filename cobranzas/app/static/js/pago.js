// Formulario de pago: suma el total y exige N° de operación según el medio elegido
(function () {
  const form = document.getElementById('form-pago');
  if (!form) return;
  const montos = form.querySelectorAll('.monto-pago');
  const totalEl = document.getElementById('total-pago');
  const medio = document.getElementById('medio');
  const numOp = document.getElementById('num-op');
  const marca = document.getElementById('req-op');

  const soles = (n) => 'S/ ' + n.toLocaleString('es-PE', { minimumFractionDigits: 2, maximumFractionDigits: 2 });

  function total() {
    let t = 0;
    montos.forEach((i) => { const v = parseFloat(i.value); if (!isNaN(v) && v > 0) t += Math.round(v * 100); });
    totalEl.textContent = soles(t / 100);
    return t;
  }
  function medioCambio() {
    const requiere = medio.selectedOptions[0].dataset.requiere === '1';
    numOp.required = requiere;
    marca.textContent = requiere ? '*' : '';
  }

  montos.forEach((i) => i.addEventListener('input', total));
  form.querySelectorAll('.btn-saldo').forEach((b) => b.addEventListener('click', () => {
    document.getElementById(b.dataset.target).value = b.dataset.saldo; total();
  }));
  medio.addEventListener('change', medioCambio);
  form.addEventListener('submit', (e) => {
    if (total() <= 0) { e.preventDefault(); alert('Indica el monto a pagar en al menos una letra.'); }
  });
  total(); medioCambio();
})();
