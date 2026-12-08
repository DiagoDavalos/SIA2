"""Página de inicio (dashboard) y prueba de conexión."""
from flask import Blueprint, render_template

from ..db import consultar, consultar_uno, fecha_hoy, mensaje_error, ERRORES_CAPTURABLES

bp = Blueprint("inicio", __name__)


@bp.route("/salud")
def salud():
    """Fase 2: confirma que Flask se conecta a PostgreSQL (sin necesidad de login)."""
    try:
        v = consultar_uno("SELECT version() AS v, fn_fecha_hoy() AS hoy")
        return (f"<h2> Flask se conectó a PostgreSQL</h2><p>{v['v']}</p>"
                f"<p>Fecha del sistema: {v['hoy']}</p>")
    except ERRORES_CAPTURABLES as e:
        return f"<h2> No hay conexión</h2><p>{mensaje_error(e)}</p>", 500


@bp.route("/")
def dashboard():
    d = {}
    try:
        d["hoy"] = fecha_hoy()
        d["clientes"] = consultar_uno("SELECT COUNT(*) AS n FROM cliente WHERE estado")["n"]
        d["por_canjear"] = consultar_uno(
            "SELECT COALESCE(SUM(saldo_por_canjear),0) AS t FROM vw_saldo_deudas "
            "WHERE estado IN ('pendiente','parcialmente_canjeada')")["t"]
        d["cartera"] = consultar_uno(
            "SELECT COALESCE(SUM(saldo_pendiente),0) AS t FROM vw_saldo_letras "
            "WHERE estado IN ('vigente','protestada')")["t"]
        d["mora"] = consultar_uno("SELECT COALESCE(SUM(total_moroso),0) AS t FROM vw_aging_cartera")["t"]
        d["cobrado_mes"] = consultar_uno(
            "SELECT COALESCE(SUM(monto_total),0) AS t FROM vw_cobranza_periodo "
            "WHERE date_trunc('month', fecha_pago) = date_trunc('month', fn_fecha_hoy()::timestamp)")["t"]
        d["protestadas"] = consultar_uno("SELECT COUNT(*) AS n FROM letra WHERE estado = 'protestada'")["n"]
        d["top_morosos"] = consultar(
            "SELECT cliente, total_moroso, posicion FROM vw_ranking_morosidad ORDER BY posicion, cliente LIMIT 5")
        d["proximas"] = consultar(
            "SELECT id_letra, numero_letra, cliente, saldo_pendiente, fecha_vencimiento, situacion, "
            "dias_hasta_vencimiento FROM vw_cronograma_letras WHERE dias_hasta_vencimiento BETWEEN 0 AND 15 "
            "ORDER BY fecha_vencimiento LIMIT 8")
    except ERRORES_CAPTURABLES as e:
        from flask import flash
        flash(mensaje_error(e), "danger")
    return render_template("dashboard.html", d=d)
