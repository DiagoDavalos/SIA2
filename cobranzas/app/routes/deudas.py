"""Módulo de deudas (ventas al crédito)."""
from flask import Blueprint, flash, redirect, render_template, request, session, url_for

from ..db import (consultar, decimal_de, entero_de, ejecutar, fecha_de, fecha_hoy, limpio,
                  mensaje_error, ERRORES_CAPTURABLES)
from ..seguridad import GESTION, rol_requerido

bp = Blueprint("deudas", __name__, url_prefix="/deudas")


@bp.route("/")
def listado():
    id_cliente = request.args.get("cliente", "").strip()
    estado = request.args.get("estado", "").strip()
    sql = "SELECT * FROM vw_saldo_deudas WHERE TRUE"
    params = []
    if id_cliente.isdigit():
        sql += " AND id_cliente = %s"
        params.append(int(id_cliente))
    if estado:
        sql += " AND estado = %s"
        params.append(estado)
    sql += " ORDER BY fecha_emision DESC, id_deuda DESC LIMIT 300"
    try:
        filas = consultar(sql, params)
        clientes = consultar("SELECT id_cliente, nombre_razon_social FROM cliente ORDER BY nombre_razon_social")
    except ERRORES_CAPTURABLES as e:
        flash(mensaje_error(e), "danger")
        filas, clientes = [], []
    total = sum((f["saldo_por_canjear"] for f in filas if f["estado"] in ("pendiente", "parcialmente_canjeada")), 0)
    return render_template("deudas/listado.html", deudas=filas, clientes=clientes,
                           f_cliente=id_cliente, f_estado=estado, total=total)


@bp.route("/nueva", methods=["GET", "POST"])
def nueva():
    clientes = consultar("SELECT id_cliente, nombre_razon_social, numero_documento FROM cliente "
                         "WHERE estado ORDER BY nombre_razon_social")
    hoy = fecha_hoy()
    if request.method == "POST":
        f = request.form
        try:
            ejecutar("""INSERT INTO deuda (id_cliente, tipo_documento_origen, numero_documento_origen,
                                           concepto, fecha_emision, fecha_vencimiento, monto_original)
                        VALUES (%s, %s, %s, %s, %s, %s, %s)""",
                     (entero_de(f.get("id_cliente"), "cliente"), f.get("tipo_documento_origen"),
                      f.get("numero_documento_origen", "").strip(), f.get("concepto", "").strip(),
                      fecha_de(f.get("fecha_emision"), "fecha de emisión"),
                      fecha_de(f.get("fecha_vencimiento"), "fecha de vencimiento", obligatoria=False),
                      decimal_de(f.get("monto_original"), "monto")),
                     usuario_id=session["usuario_id"])
            flash("Deuda registrada correctamente.", "success")
            return redirect(url_for("deudas.listado", cliente=f.get("id_cliente")))
        except ERRORES_CAPTURABLES as e:
            flash(mensaje_error(e), "danger")
        return render_template("deudas/formulario.html", clientes=clientes, datos=f, hoy=hoy)
    datos = {"id_cliente": request.args.get("cliente", ""), "fecha_emision": hoy.isoformat()}
    return render_template("deudas/formulario.html", clientes=clientes, datos=datos, hoy=hoy)


@bp.route("/<int:id_deuda>/cancelar", methods=["POST"])
@rol_requerido(*GESTION)
def cancelar(id_deuda):
    try:
        ejecutar("UPDATE deuda SET estado = 'cancelada' WHERE id_deuda = %s", (id_deuda,),
                 usuario_id=session["usuario_id"])
        flash("La deuda fue cancelada.", "success")
    except ERRORES_CAPTURABLES as e:
        flash(mensaje_error(e), "danger")
    return redirect(url_for("deudas.listado"))
