"""Módulo de pagos: un pago puede aplicarse a varias letras."""
from flask import Blueprint, abort, flash, redirect, render_template, request, session, url_for

from ..db import (consultar, consultar_uno, decimal_de, entero_de, fecha_de, fecha_hoy, limpio,
                  mensaje_error, ERRORES_CAPTURABLES)
from ..seguridad import GESTION, rol_requerido
from ..services import pago_service

bp = Blueprint("pagos", __name__, url_prefix="/pagos")


@bp.route("/")
def listado():
    estado = request.args.get("estado", "").strip()
    sql = """SELECT p.id_pago, p.fecha_pago, p.monto_total, p.numero_operacion, p.estado,
                    c.nombre_razon_social AS cliente, mp.nombre AS medio
             FROM pago p JOIN cliente c ON c.id_cliente = p.id_cliente
             JOIN medio_pago mp ON mp.id_medio_pago = p.id_medio_pago WHERE TRUE"""
    params = []
    if estado:
        sql += " AND p.estado = %s"
        params.append(estado)
    sql += " ORDER BY p.fecha_pago DESC, p.id_pago DESC LIMIT 200"
    return render_template("pagos/listado.html", pagos=consultar(sql, params), f_estado=estado)


@bp.route("/nuevo", methods=["GET", "POST"])
def nuevo():
    hoy = fecha_hoy()
    medios = consultar("SELECT * FROM medio_pago WHERE estado ORDER BY id_medio_pago")
    clientes = consultar("""SELECT DISTINCT c.id_cliente, c.nombre_razon_social
                            FROM cliente c JOIN vw_saldo_letras l ON l.id_cliente = c.id_cliente
                            WHERE c.estado AND l.estado IN ('vigente','protestada') AND l.saldo_pendiente > 0
                            ORDER BY c.nombre_razon_social""")
    if request.method == "POST":
        f = request.form
        try:
            id_cliente = entero_de(f.get("id_cliente"), "cliente")
            aplicaciones = []
            for clave, valor in f.items():
                if clave.startswith("monto_") and valor.strip():
                    aplicaciones.append((int(clave[6:]), decimal_de(valor, "monto")))
            id_pago = pago_service.registrar_pago(
                session["usuario_id"], id_cliente, entero_de(f.get("id_medio_pago"), "medio de pago"),
                fecha_de(f.get("fecha_pago"), "fecha del pago"), aplicaciones,
                limpio(f.get("numero_operacion")), limpio(f.get("observacion")))
            flash("Pago registrado correctamente.", "success")
            return redirect(url_for("pagos.detalle", id_pago=id_pago))
        except ERRORES_CAPTURABLES as e:
            flash(mensaje_error(e), "danger")
        return redirect(url_for("pagos.nuevo", cliente=f.get("id_cliente")))

    id_cliente = request.args.get("cliente", "")
    id_letra = request.args.get("letra", "")
    if not id_cliente.isdigit() and id_letra.isdigit():       # llega desde el detalle de una letra
        fila = consultar_uno("SELECT id_cliente FROM letra WHERE id_letra = %s", (int(id_letra),))
        id_cliente = str(fila["id_cliente"]) if fila else ""
    letras = []
    if id_cliente.isdigit():
        letras = consultar("""SELECT s.*, GREATEST(fn_fecha_hoy() - s.fecha_vencimiento, 0) AS dias_mora
                              FROM vw_saldo_letras s
                              WHERE s.id_cliente = %s AND s.estado IN ('vigente','protestada')
                                AND s.saldo_pendiente > 0 ORDER BY s.fecha_vencimiento""", (int(id_cliente),))
    return render_template("pagos/nuevo.html", clientes=clientes, medios=medios, letras=letras,
                           id_cliente=id_cliente, id_letra=id_letra, hoy=hoy)


@bp.route("/<int:id_pago>")
def detalle(id_pago):
    pago = consultar_uno("""SELECT p.*, c.nombre_razon_social AS cliente, mp.nombre AS medio,
                                   u.nombre_usuario AS usuario
                            FROM pago p JOIN cliente c ON c.id_cliente = p.id_cliente
                            JOIN medio_pago mp ON mp.id_medio_pago = p.id_medio_pago
                            JOIN usuario u ON u.id_usuario = p.id_usuario WHERE p.id_pago = %s""", (id_pago,))
    if not pago:
        abort(404)
    detalle_ = consultar("""SELECT l.id_letra, l.numero_letra, l.fecha_vencimiento, dp.monto_aplicado, l.estado
                            FROM detalle_pago dp JOIN letra l ON l.id_letra = dp.id_letra
                            WHERE dp.id_pago = %s ORDER BY l.fecha_vencimiento""", (id_pago,))
    return render_template("pagos/detalle.html", p=pago, detalle=detalle_)


@bp.route("/<int:id_pago>/anular", methods=["POST"])
@rol_requerido(*GESTION)
def anular(id_pago):
    try:
        pago_service.anular_pago(session["usuario_id"], id_pago)
        flash("Pago anulado: las letras afectadas recuperaron su saldo.", "success")
    except ERRORES_CAPTURABLES as e:
        flash(mensaje_error(e), "danger")
    return redirect(url_for("pagos.detalle", id_pago=id_pago))
