"""Módulo de clientes."""
from flask import Blueprint, abort, flash, redirect, render_template, request, session, url_for

from ..db import (consultar, consultar_uno, ejecutar, limpio, mensaje_error, transaccion,
                  ERRORES_CAPTURABLES)
from ..seguridad import GESTION, rol_requerido

bp = Blueprint("clientes", __name__, url_prefix="/clientes")


@bp.route("/")
def listado():
    q = request.args.get("q", "").strip()
    estado = request.args.get("estado", "activos")
    sql = """SELECT c.*,
                    (SELECT COALESCE(SUM(saldo_pendiente),0) FROM vw_saldo_letras s
                      WHERE s.id_cliente = c.id_cliente AND s.estado IN ('vigente','protestada')) AS cartera
             FROM cliente c WHERE TRUE"""
    params = []
    if q:
        sql += " AND (c.nombre_razon_social ILIKE %s OR c.numero_documento ILIKE %s)"
        params += [f"%{q}%", f"%{q}%"]
    if estado == "activos":
        sql += " AND c.estado"
    elif estado == "inactivos":
        sql += " AND NOT c.estado"
    sql += " ORDER BY c.nombre_razon_social LIMIT 300"
    try:
        filas = consultar(sql, params)
    except ERRORES_CAPTURABLES as e:
        flash(mensaje_error(e), "danger")
        filas = []
    return render_template("clientes/listado.html", clientes=filas, q=q, estado=estado)


@bp.route("/nuevo", methods=["GET", "POST"])
def nuevo():
    if request.method == "POST":
        f = request.form
        try:
            with transaccion(session["usuario_id"]) as cur:
                cur.execute("""INSERT INTO cliente (tipo_documento, numero_documento, nombre_razon_social,
                                                    direccion, telefono, correo)
                               VALUES (%s, %s, %s, %s, %s, %s) RETURNING id_cliente""",
                            (f.get("tipo_documento"), f.get("numero_documento", "").strip(),
                             f.get("nombre_razon_social", "").strip(), limpio(f.get("direccion")),
                             limpio(f.get("telefono")), limpio(f.get("correo"))))
                nuevo_id = cur.fetchone()["id_cliente"]
            flash("Cliente registrado correctamente.", "success")
            return redirect(url_for("clientes.detalle", id_cliente=nuevo_id))
        except ERRORES_CAPTURABLES as e:
            flash(mensaje_error(e), "danger")
        return render_template("clientes/formulario.html", cliente=None, datos=f)
    return render_template("clientes/formulario.html", cliente=None, datos={})


@bp.route("/<int:id_cliente>")
def detalle(id_cliente):
    cliente = consultar_uno("SELECT * FROM cliente WHERE id_cliente = %s", (id_cliente,))
    if not cliente:
        abort(404)
    deudas = consultar("SELECT * FROM vw_saldo_deudas WHERE id_cliente = %s ORDER BY fecha_emision DESC",
                       (id_cliente,))
    letras = consultar("SELECT * FROM vw_saldo_letras WHERE id_cliente = %s ORDER BY fecha_vencimiento DESC",
                       (id_cliente,))
    pagos = consultar("""SELECT id_pago, fecha_pago, medio_pago, monto_total, numero_operacion
                         FROM vw_cobranza_periodo WHERE id_cliente = %s ORDER BY fecha_pago DESC LIMIT 20""",
                      (id_cliente,))
    cartera = sum((l["saldo_pendiente"] for l in letras if l["estado"] in ("vigente", "protestada")), 0)
    return render_template("clientes/detalle.html", c=cliente, deudas=deudas, letras=letras,
                           pagos=pagos, cartera=cartera)


@bp.route("/<int:id_cliente>/editar", methods=["GET", "POST"])
def editar(id_cliente):
    cliente = consultar_uno("SELECT * FROM cliente WHERE id_cliente = %s", (id_cliente,))
    if not cliente:
        abort(404)
    if request.method == "POST":
        f = request.form
        try:
            ejecutar("""UPDATE cliente SET nombre_razon_social = %s, direccion = %s,
                               telefono = %s, correo = %s WHERE id_cliente = %s""",
                     (f.get("nombre_razon_social", "").strip(), limpio(f.get("direccion")),
                      limpio(f.get("telefono")), limpio(f.get("correo")), id_cliente),
                     usuario_id=session["usuario_id"])
            flash("Datos del cliente actualizados.", "success")
            return redirect(url_for("clientes.detalle", id_cliente=id_cliente))
        except ERRORES_CAPTURABLES as e:
            flash(mensaje_error(e), "danger")
        return render_template("clientes/formulario.html", cliente=cliente, datos=f)
    return render_template("clientes/formulario.html", cliente=cliente, datos=cliente)


@bp.route("/<int:id_cliente>/estado", methods=["POST"])
@rol_requerido(*GESTION)
def cambiar_estado(id_cliente):
    try:
        ejecutar("UPDATE cliente SET estado = NOT estado WHERE id_cliente = %s", (id_cliente,),
                 usuario_id=session["usuario_id"])
        flash("Estado del cliente actualizado.", "success")
    except ERRORES_CAPTURABLES as e:
        flash(mensaje_error(e), "danger")
    return redirect(url_for("clientes.detalle", id_cliente=id_cliente))
