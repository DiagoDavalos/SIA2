"""Inicio y cierre de sesión."""
from argon2 import PasswordHasher
from argon2.exceptions import InvalidHashError, VerificationError
from flask import Blueprint, flash, redirect, render_template, request, session, url_for

from ..db import consultar_uno, ejecutar, mensaje_error, ERRORES_CAPTURABLES

bp = Blueprint("auth", __name__)
hasher = PasswordHasher()


def _destino_seguro(destino):
    return destino if destino and destino.startswith("/") and not destino.startswith("//") else None


def _auditar(id_usuario, accion, texto):
    try:
        ejecutar("""INSERT INTO auditoria (id_usuario, tabla_afectada, id_registro, accion, descripcion)
                    VALUES (%s, 'usuario', %s, %s, %s)""", (id_usuario, id_usuario, accion, texto))
    except ERRORES_CAPTURABLES:
        pass


@bp.route("/login", methods=["GET", "POST"])
def login():
    if request.method == "POST":
        nombre = request.form.get("usuario", "").strip()
        clave = request.form.get("clave", "")
        try:
            u = consultar_uno("""
                SELECT u.id_usuario, u.nombre_usuario, u.nombre_completo, u.contrasena_hash, r.nombre AS rol
                FROM usuario u JOIN rol r ON r.id_rol = u.id_rol
                WHERE LOWER(u.nombre_usuario) = LOWER(%s) AND u.estado AND r.estado""", (nombre,))
        except ERRORES_CAPTURABLES as e:
            flash(mensaje_error(e), "danger")
            return render_template("login.html")

        valido = False
        if u:
            try:
                hasher.verify(u["contrasena_hash"], clave)
                valido = True
            except (VerificationError, InvalidHashError):
                valido = False

        if valido:
            destino = _destino_seguro(request.args.get("next"))
            session.clear()
            session.permanent = True
            session.update(usuario_id=u["id_usuario"], usuario=u["nombre_usuario"],
                           nombre=u["nombre_completo"], rol=u["rol"])
            _auditar(u["id_usuario"], "LOGIN", "Inicio de sesión")
            return redirect(destino or url_for("inicio.dashboard"))
        flash("Usuario o contraseña incorrectos.", "danger")
    return render_template("login.html")


@bp.route("/logout", methods=["POST"])
def logout():
    if "usuario_id" in session:
        _auditar(session["usuario_id"], "LOGOUT", "Cierre de sesión")
    session.clear()
    flash("Sesión cerrada.", "info")
    return redirect(url_for("auth.login"))
