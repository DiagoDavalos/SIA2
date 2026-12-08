"""Administración de usuarios (solo Administrador)."""
from flask import Blueprint, flash, redirect, render_template, request, session, url_for

from ..db import (consultar, ejecutar, limpio, mensaje_error, transaccion, ErrorNegocio,
                  ERRORES_CAPTURABLES)
from ..seguridad import ADMIN, rol_requerido
from .auth import hasher

bp = Blueprint("usuarios", __name__, url_prefix="/usuarios")


@bp.route("/", methods=["GET", "POST"])
@rol_requerido(ADMIN)
def lista():
    datos = request.form if request.method == "POST" else {}
    if request.method == "POST":
        try:
            clave = request.form.get("clave", "")
            if len(clave) < 8:
                raise ErrorNegocio("La contraseña debe tener al menos 8 caracteres.")
            if clave != request.form.get("clave2", ""):
                raise ErrorNegocio("Las contraseñas no coinciden.")
            with transaccion(session["usuario_id"]) as cur:
                cur.execute("""INSERT INTO usuario (id_rol, nombre_usuario, contrasena_hash,
                                                    nombre_completo, correo)
                               VALUES (%s, %s, %s, %s, %s)""",
                            (int(request.form["id_rol"]), request.form.get("nombre_usuario", "").strip(),
                             hasher.hash(clave), request.form.get("nombre_completo", "").strip(),
                             limpio(request.form.get("correo"))))
            flash("Usuario creado correctamente.", "success")
            return redirect(url_for("usuarios.lista"))
        except (ValueError, KeyError):
            flash("Elige un rol válido.", "danger")
        except ERRORES_CAPTURABLES as e:
            flash(mensaje_error(e), "danger")

    usuarios = consultar("""SELECT u.id_usuario, u.nombre_usuario, u.nombre_completo, u.correo,
                                   u.estado, u.fecha_registro, r.nombre AS rol
                            FROM usuario u JOIN rol r ON r.id_rol = u.id_rol ORDER BY u.id_usuario""")
    roles = consultar("SELECT id_rol, nombre FROM rol WHERE estado ORDER BY id_rol")
    return render_template("usuarios/lista.html", usuarios=usuarios, roles=roles, datos=datos)


@bp.route("/<int:id_usuario>/estado", methods=["POST"])
@rol_requerido(ADMIN)
def cambiar_estado(id_usuario):
    if id_usuario == session["usuario_id"]:
        flash("No puedes desactivar tu propio usuario.", "warning")
        return redirect(url_for("usuarios.lista"))
    try:
        ejecutar("UPDATE usuario SET estado = NOT estado WHERE id_usuario = %s",
                 (id_usuario,), usuario_id=session["usuario_id"])
        flash("Estado del usuario actualizado.", "success")
    except ERRORES_CAPTURABLES as e:
        flash(mensaje_error(e), "danger")
    return redirect(url_for("usuarios.lista"))
