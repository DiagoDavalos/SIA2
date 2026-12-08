"""Módulo de renovaciones de letras."""
from datetime import timedelta

from flask import Blueprint, flash, redirect, render_template, request, session, url_for

from ..db import (consultar, consultar_uno, entero_de, fecha_de, limpio, mensaje_error,
                  ERRORES_CAPTURABLES)
from ..seguridad import GESTION, rol_requerido
from ..services import renovacion_service

bp = Blueprint("renovaciones", __name__, url_prefix="/renovaciones")


@bp.before_request
@rol_requerido(*GESTION)
def _solo_gestion():
    return None


@bp.route("/")
def listado():
    filas = consultar("SELECT * FROM vw_genealogia_renovaciones ORDER BY fecha_renovacion DESC, id_renovacion DESC LIMIT 200")
    return render_template("renovaciones/listado.html", renovaciones=filas)


@bp.route("/nueva", methods=["GET", "POST"])
def nueva():
    if request.method == "POST":
        f = request.form
        try:
            id_letra = entero_de(f.get("id_letra"), "letra")
            id_nueva = renovacion_service.renovar_letra(
                session["usuario_id"], id_letra, fecha_de(f.get("nuevo_vencimiento"), "nueva fecha de vencimiento"),
                limpio(f.get("motivo")), limpio(f.get("observacion")))
            flash("Renovación registrada: la letra anterior quedó «renovada» y se emitió una letra nueva.", "success")
            return redirect(url_for("letras.detalle", id_letra=id_nueva))
        except ERRORES_CAPTURABLES as e:
            flash(mensaje_error(e), "danger")
        return redirect(url_for("renovaciones.nueva", letra=f.get("id_letra")))

    renovables = consultar("""SELECT id_letra, numero_letra, cliente, saldo_pendiente, fecha_vencimiento, estado
                              FROM vw_saldo_letras WHERE estado IN ('vigente','protestada') AND saldo_pendiente > 0
                              ORDER BY fecha_vencimiento""")
    letra = None
    sugerido = ""
    id_letra = request.args.get("letra", "")
    if id_letra.isdigit():
        letra = consultar_uno("""SELECT *, GREATEST(fn_fecha_hoy() - fecha_vencimiento, 0) AS dias_mora
                                 FROM vw_saldo_letras WHERE id_letra = %s""", (int(id_letra),))
        if letra:
            sugerido = (letra["fecha_vencimiento"] + timedelta(days=30)).isoformat()
    return render_template("renovaciones/nueva.html", renovables=renovables, letra=letra, sugerido=sugerido)
