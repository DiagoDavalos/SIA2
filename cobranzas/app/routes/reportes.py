"""Reportes: aging, ranking de morosidad, cobranza del período y cronograma."""
from flask import Blueprint, flash, render_template, request

from ..db import (consultar, consultar_uno, fecha_de, fecha_hoy, mensaje_error, ErrorNegocio,
                  ERRORES_CAPTURABLES)

bp = Blueprint("reportes", __name__, url_prefix="/reportes")


@bp.route("/aging")
def aging():
    filas = consultar("SELECT * FROM vw_aging_cartera ORDER BY total_moroso DESC, cliente")
    claves = ("dias_1_30", "dias_31_60", "dias_61_90", "mas_90_dias")
    totales = {k: sum((f[k] for f in filas), 0) for k in claves}
    totales["total"] = sum((f["total_moroso"] for f in filas), 0)
    return render_template("reportes/aging.html", filas=filas, totales=totales, hoy=fecha_hoy())


@bp.route("/ranking")
def ranking():
    filas = consultar("SELECT * FROM vw_ranking_morosidad ORDER BY posicion, cliente")
    total = sum((f["total_moroso"] for f in filas), 0)
    maximo = max((f["total_moroso"] for f in filas), default=0)
    return render_template("reportes/ranking.html", filas=filas, total=total, maximo=maximo, hoy=fecha_hoy())


@bp.route("/cobranza")
def cobranza():
    hoy = fecha_hoy()
    desde_txt = request.args.get("desde") or hoy.replace(day=1).isoformat()
    hasta_txt = request.args.get("hasta") or hoy.isoformat()
    filas, por_medio, total = [], [], 0
    try:
        desde, hasta = fecha_de(desde_txt, "fecha inicial"), fecha_de(hasta_txt, "fecha final")
        if desde > hasta:
            raise ErrorNegocio("La fecha inicial no puede ser posterior a la final.")
        filas = consultar("""SELECT * FROM vw_cobranza_periodo
                             WHERE fecha_pago::date BETWEEN %s AND %s ORDER BY fecha_pago DESC""", (desde, hasta))
        por_medio = consultar("""SELECT medio_pago, COUNT(*) AS pagos, SUM(monto_total) AS total
                                 FROM vw_cobranza_periodo WHERE fecha_pago::date BETWEEN %s AND %s
                                 GROUP BY medio_pago ORDER BY total DESC""", (desde, hasta))
        total = sum((f["monto_total"] for f in filas), 0)
    except ERRORES_CAPTURABLES as e:
        flash(mensaje_error(e), "danger")
    return render_template("reportes/cobranza.html", filas=filas, por_medio=por_medio, total=total,
                           desde=desde_txt, hasta=hasta_txt)


@bp.route("/cronograma")
def cronograma():
    situacion = request.args.get("situacion", "").strip()
    id_cliente = request.args.get("cliente", "").strip()
    sql = "SELECT * FROM vw_cronograma_letras WHERE TRUE"
    params = []
    if situacion in ("VENCIDA", "VENCE HOY", "PENDIENTE"):
        sql += " AND situacion = %s"
        params.append(situacion)
    if id_cliente.isdigit():
        sql += " AND id_cliente = %s"
        params.append(int(id_cliente))
    sql += " ORDER BY fecha_vencimiento, numero_letra"
    filas = consultar(sql, params)
    clientes = consultar("SELECT id_cliente, nombre_razon_social FROM cliente ORDER BY nombre_razon_social")
    total = sum((f["saldo_pendiente"] for f in filas), 0)
    return render_template("reportes/cronograma.html", filas=filas, clientes=clientes,
                           f_situacion=situacion, f_cliente=id_cliente, total=total, hoy=fecha_hoy())
