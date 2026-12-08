"""Login obligatorio, protección CSRF y permisos por rol."""
import secrets
from functools import wraps

from flask import abort, redirect, request, session, url_for

ADMIN, SUPERVISOR, COBRADOR = "Administrador", "Supervisor", "Cobrador"
TODOS = (ADMIN, SUPERVISOR, COBRADOR)
GESTION = (ADMIN, SUPERVISOR)          # canjes, renovaciones, protestos, simulación

RUTAS_PUBLICAS = {"auth.login", "static", "inicio.salud"}


def csrf_token():
    if "_csrf" not in session:
        session["_csrf"] = secrets.token_hex(16)
    return session["_csrf"]


def rol_requerido(*roles):
    """Decorador: solo entran los roles indicados (403 para el resto)."""
    def decorador(f):
        @wraps(f)
        def interior(*args, **kwargs):
            if session.get("rol") not in roles:
                abort(403)
            return f(*args, **kwargs)
        return interior
    return decorador


def registrar_seguridad(app):
    app.jinja_env.globals["csrf_token"] = csrf_token
    @app.before_request
    def proteger():
        if request.method == "POST":
            enviado = request.form.get("csrf_token", "")
            if not secrets.compare_digest(enviado, session.get("_csrf", "")):
                abort(400)
        if request.endpoint in RUTAS_PUBLICAS or request.endpoint is None:
            return None
        if "usuario_id" not in session:
            return redirect(url_for("auth.login", next=request.full_path.rstrip("?")))
        return None

    @app.context_processor
    def variables_globales():
        return {
            "csrf_token": csrf_token,
            "rol_actual": session.get("rol"),
            "nombre_actual": session.get("nombre"),
            "puede": lambda *roles: session.get("rol") in roles,
            "ADMIN": ADMIN, "SUPERVISOR": SUPERVISOR, "COBRADOR": COBRADOR,
            "GESTION": GESTION,
        }
