"""Crea la aplicación Flask y registra los módulos."""
from flask import Flask, render_template

from config import Config


def crear_app():
    app = Flask(__name__)
    app.config.from_object(Config)

    from .seguridad import registrar_seguridad
    registrar_seguridad(app)

    # ---- filtros para las plantillas
    @app.template_filter("soles")
    def soles(valor):
        return "S/ {:,.2f}".format(valor or 0)

    @app.template_filter("fecha")
    def fecha(valor):
        return valor.strftime("%d/%m/%Y") if valor else "—"

    @app.template_filter("fechahora")
    def fechahora(valor):
        return valor.strftime("%d/%m/%Y %H:%M") if valor else "—"

    # ---- módulos
    from .routes import (auth, clientes, deudas, canjes, letras, renovaciones,
                         pagos, reportes, simulacion, inicio, usuarios)
    for modulo in (auth, inicio, clientes, deudas, canjes, letras, renovaciones,
                   pagos, reportes, simulacion, usuarios):
        app.register_blueprint(modulo.bp)

    # ---- páginas de error amigables
    @app.errorhandler(400)
    def e400(_):
        return render_template("error.html", codigo=400, titulo="Solicitud no válida",
                               texto="La sesión del formulario expiró. Vuelve atrás, recarga la página e inténtalo de nuevo."), 400

    @app.errorhandler(403)
    def e403(_):
        return render_template("error.html", codigo=403, titulo="Sin permiso",
                               texto="Tu rol no tiene acceso a esta sección."), 403

    @app.errorhandler(404)
    def e404(_):
        return render_template("error.html", codigo=404, titulo="No encontrado",
                               texto="La página o el registro que buscas no existe."), 404

    @app.errorhandler(500)
    def e500(_):
        return render_template("error.html", codigo=500, titulo="Error del servidor",
                               texto="Ocurrió un problema inesperado. Revisa la consola donde corre Flask."), 500

    return app
