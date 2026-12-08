"""Módulo de letras: listado, detalle (saldo e historial) y protesto."""
from flask import Blueprint, abort, flash, redirect, render_template, request, session, url_for

from ..db import (consultar, consultar_uno, fecha_de, fecha_hoy, limpio, mensaje_error,
                  ERRORES_CAPTURABLES)
from ..seguridad import GESTION, rol_requerido
from ..services import protesto_service

bp = Blueprint("letras", __name__, url_prefix="/letras")


@bp.route("/")
def listado():
    estado = request.args.get("estado", "").strip()
    id_cliente = request.args.get("cliente", "").strip()
    q = request.args.get("q", "").strip()
    sql = """SELECT s.*, GREATEST(fn_fecha_hoy() - s.fecha_vencimiento, 0) AS dias_mora
             FROM vw_saldo_letras s WHERE TRUE"""
    params = []
    if estado:
        sql += " AND s.estado = %s"
        params.append(estado)
    if id_cliente.isdigit():
        sql += " AND s.id_cliente = %s"
        params.append(int(id_cliente))
    if q:
        sql += " AND (s.numero_letra ILIKE %s OR s.cliente ILIKE %s)"
        params += [f"%{q}%", f"%{q}%"]
    sql += " ORDER BY s.fecha_vencimiento, s.id_letra LIMIT 300"
    try:
        filas = consultar(sql, params)
        clientes = consultar("SELECT id_cliente, nombre_razon_social FROM cliente ORDER BY nombre_razon_social")
    except ERRORES_CAPTURABLES as e:
        flash(mensaje_error(e), "danger")
        filas, clientes = [], []
    return render_template("letras/listado.html", letras=filas, clientes=clientes,
                           f_estado=estado, f_cliente=id_cliente, q=q)


@bp.route("/<int:id_letra>")
def detalle(id_letra):
    letra = consultar_uno("""SELECT s.*, GREATEST(fn_fecha_hoy() - s.fecha_vencimiento, 0) AS dias_mora
                             FROM vw_saldo_letras s WHERE s.id_letra = %s""", (id_letra,))
    if not letra:
        abort(404)
    pagos = consultar("""SELECT p.id_pago, p.fecha_pago, mp.nombre AS medio, dp.monto_aplicado,
                                p.numero_operacion, p.estado
                         FROM detalle_pago dp JOIN pago p ON p.id_pago = dp.id_pago
                         JOIN medio_pago mp ON mp.id_medio_pago = p.id_medio_pago
                         WHERE dp.id_letra = %s ORDER BY p.fecha_pago""", (id_letra,))
    historial = consultar("SELECT * FROM vw_historial_letra WHERE id_letra = %s ORDER BY id_historial",
                          (id_letra,))
    genealogia = consultar("""SELECT * FROM vw_genealogia_renovaciones
                              WHERE id_letra_anterior = %s OR id_letra_nueva = %s""", (id_letra, id_letra))
    protesto = consultar_uno("""SELECT p.*, u.nombre_usuario FROM protesto p
                                JOIN usuario u ON u.id_usuario = p.id_usuario WHERE p.id_letra = %s""",
                             (id_letra,))
    canje = consultar_uno("""SELECT DISTINCT dc.id_canje FROM distribucion_canje d
                             JOIN detalle_canje dc ON dc.id_detalle_canje = d.id_detalle_canje
                             WHERE d.id_letra = %s""", (id_letra,))
    abierta = letra["estado"] in ("vigente", "protestada") and letra["saldo_pendiente"] > 0
    hoy = fecha_hoy()
    puede_protestar = (letra["estado"] == "vigente" and letra["saldo_pendiente"] > 0
                       and letra["fecha_vencimiento"] < hoy)
    return render_template("letras/detalle.html", l=letra, pagos=pagos, historial=historial,
                           genealogia=genealogia, protesto=protesto, canje=canje, abierta=abierta,
                           puede_protestar=puede_protestar, hoy=hoy)


@bp.route("/<int:id_letra>/protestar", methods=["POST"])
@rol_requerido(*GESTION)
def protestar(id_letra):
    f = request.form
    try:
        protesto_service.registrar_protesto(
            session["usuario_id"], id_letra, fecha_de(f.get("fecha_protesto"), "fecha de protesto"),
            limpio(f.get("motivo")), limpio(f.get("observacion")))
        flash("Protesto registrado: la letra pasó a «protestada».", "success")
    except ERRORES_CAPTURABLES as e:
        flash(mensaje_error(e), "danger")
    return redirect(url_for("letras.detalle", id_letra=id_letra))
