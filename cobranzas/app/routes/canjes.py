"""Módulo de canje de deudas por letras."""
from flask import Blueprint, abort, flash, redirect, render_template, request, session, url_for

from ..db import (consultar, consultar_uno, decimal_de, entero_de, fecha_de, fecha_hoy, limpio,
                  mensaje_error, ErrorNegocio, ERRORES_CAPTURABLES)
from ..seguridad import GESTION, rol_requerido
from ..services import canje_service

bp = Blueprint("canjes", __name__, url_prefix="/canjes")


@bp.before_request
@rol_requerido(*GESTION)
def _solo_gestion():
    return None


@bp.route("/")
def listado():
    filas = consultar("""
        SELECT ca.id_canje, ca.fecha_canje, ca.monto_total, ca.estado, c.nombre_razon_social AS cliente,
               (SELECT COUNT(DISTINCT d.id_letra) FROM distribucion_canje d
                  JOIN detalle_canje dc ON dc.id_detalle_canje = d.id_detalle_canje
                 WHERE dc.id_canje = ca.id_canje) AS letras
        FROM canje ca JOIN cliente c ON c.id_cliente = ca.id_cliente
        ORDER BY ca.id_canje DESC LIMIT 200""")
    return render_template("canjes/listado.html", canjes=filas)


@bp.route("/nuevo", methods=["GET", "POST"])
def nuevo():
    hoy = fecha_hoy()
    clientes = consultar("""
        SELECT DISTINCT c.id_cliente, c.nombre_razon_social
        FROM cliente c JOIN vw_saldo_deudas d ON d.id_cliente = c.id_cliente
        WHERE c.estado AND d.estado IN ('pendiente','parcialmente_canjeada') AND d.saldo_por_canjear > 0
        ORDER BY c.nombre_razon_social""")

    if request.method == "POST":
        f = request.form
        try:
            id_cliente = entero_de(f.get("id_cliente"), "cliente")
            deudas = []
            for valor in f.getlist("deuda_id"):
                id_deuda = entero_de(valor, "deuda")
                deudas.append((id_deuda, decimal_de(f.get(f"monto_{id_deuda}"), "monto a canjear")))
            vencimientos = [fecha_de(v, "fecha de vencimiento") for v in f.getlist("vencimiento")]
            if not vencimientos:
                raise ErrorNegocio("Define al menos una letra con su vencimiento.")
            id_canje = canje_service.crear_canje(session["usuario_id"], id_cliente, deudas,
                                                 vencimientos, limpio(f.get("observacion")))
            flash("Canje registrado. Estas son las letras generadas.", "success")
            return redirect(url_for("canjes.detalle", id_canje=id_canje))
        except ERRORES_CAPTURABLES as e:
            flash(mensaje_error(e), "danger")
        return redirect(url_for("canjes.nuevo", cliente=f.get("id_cliente")))

    id_cliente = request.args.get("cliente", "")
    deudas = []
    if id_cliente.isdigit():
        deudas = consultar("""SELECT * FROM vw_saldo_deudas
                              WHERE id_cliente = %s AND estado IN ('pendiente','parcialmente_canjeada')
                                AND saldo_por_canjear > 0 ORDER BY fecha_emision, id_deuda""",
                           (int(id_cliente),))
    return render_template("canjes/nuevo.html", clientes=clientes, id_cliente=id_cliente,
                           deudas=deudas, hoy=hoy)


@bp.route("/<int:id_canje>")
def detalle(id_canje):
    canje = consultar_uno("""SELECT ca.*, c.nombre_razon_social AS cliente, u.nombre_usuario AS usuario
                             FROM canje ca JOIN cliente c ON c.id_cliente = ca.id_cliente
                             JOIN usuario u ON u.id_usuario = ca.id_usuario
                             WHERE ca.id_canje = %s""", (id_canje,))
    if not canje:
        abort(404)
    deudas = consultar("""SELECT d.numero_documento_origen, d.tipo_documento_origen, d.concepto, dc.monto_aplicado
                          FROM detalle_canje dc JOIN deuda d ON d.id_deuda = dc.id_deuda
                          WHERE dc.id_canje = %s ORDER BY dc.id_detalle_canje""", (id_canje,))
    cronograma = consultar("SELECT * FROM vw_cronograma_canje WHERE id_canje = %s ORDER BY nro_letra", (id_canje,))
    return render_template("canjes/detalle.html", c=canje, deudas=deudas, cronograma=cronograma)


@bp.route("/<int:id_canje>/anular", methods=["POST"])
def anular(id_canje):
    try:
        canje_service.anular_canje(session["usuario_id"], id_canje)
        flash("Canje anulado: sus letras quedaron canceladas y las deudas vuelven a estar disponibles.", "success")
    except ERRORES_CAPTURABLES as e:
        flash(mensaje_error(e), "danger")
    return redirect(url_for("canjes.detalle", id_canje=id_canje))
