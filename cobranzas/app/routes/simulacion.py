"""Producto diferenciador: simulación paso a paso del ciclo de una letra renovada."""
from flask import Blueprint, flash, render_template, request, session

from ..db import decimal_de, entero_de, mensaje_error, ErrorNegocio, ERRORES_CAPTURABLES
from ..seguridad import GESTION, rol_requerido
from ..services import simulacion_service

bp = Blueprint("simulacion", __name__, url_prefix="/simulacion")

DEFECTO = {"monto": "3000.00", "abono": "500.00", "plazo": "60"}


@bp.route("/", methods=["GET", "POST"])
@rol_requerido(*GESTION)
def ciclo():
    resultado, datos = None, dict(DEFECTO)
    if request.method == "POST":
        datos = {k: request.form.get(k, v) for k, v in DEFECTO.items()}
        try:
            monto = decimal_de(datos["monto"], "monto de la venta")
            abono = decimal_de(datos["abono"], "abono")
            plazo = entero_de(datos["plazo"], "plazo de renovación")
            if monto < 100:
                raise ErrorNegocio("El monto de la venta debe ser de al menos S/ 100.")
            if not 5 <= plazo <= 180:
                raise ErrorNegocio("El plazo de renovación debe estar entre 5 y 180 días.")
            resultado = simulacion_service.simular(session["usuario_id"], monto, abono, plazo)
        except ERRORES_CAPTURABLES as e:
            flash(mensaje_error(e), "danger")
    return render_template("simulacion/ciclo.html", r=resultado, datos=datos)
