"""Conexión a PostgreSQL y manejo de transacciones.

Cada operación que modifica datos usa `transaccion(...)`, que:
  1. abre una transacción,
  2. ejecuta  SET LOCAL app.usuario_id  (lo exige el historial de letras y la auditoría),
  3. hace COMMIT al terminar (aquí se disparan las validaciones diferidas de la BD),
  4. hace ROLLBACK si algo falla.
"""
from contextlib import contextmanager
from datetime import datetime
from decimal import Decimal, InvalidOperation

import psycopg
from psycopg import errors
from psycopg.rows import dict_row
from flask import current_app


class ErrorNegocio(Exception):
    """Error de regla de negocio detectado por la aplicación (mensaje ya amigable)."""


# ---------------------------------------------------------------- conexión
def conectar():
    c = current_app.config
    return psycopg.connect(
        host=c["DB_HOST"], port=c["DB_PORT"], dbname=c["DB_NAME"],
        user=c["DB_USER"], password=c["DB_PASSWORD"],
        row_factory=dict_row, connect_timeout=5,
    )


def _preparar(cur, usuario_id=None):
    """Equivale a SET LOCAL app.usuario_id (set_config con is_local = true)."""
    if usuario_id is not None:
        cur.execute("SELECT set_config('app.usuario_id', %s, true)", (str(usuario_id),))


@contextmanager
def transaccion(usuario_id=None):
    """Transacción normal: COMMIT al final, ROLLBACK si hay error."""
    conn = conectar()
    try:
        with conn.cursor() as cur:
            _preparar(cur, usuario_id)
            yield cur
        conn.commit()          # <- aquí se validan los triggers diferidos
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


@contextmanager
def transaccion_simulada(usuario_id=None):
    """Transacción que SIEMPRE termina en ROLLBACK (para la simulación)."""
    conn = conectar()
    try:
        with conn.cursor() as cur:
            _preparar(cur, usuario_id)
            yield cur
            cur.execute("SET CONSTRAINTS ALL IMMEDIATE")   # valida todo una última vez
    finally:
        conn.rollback()
        conn.close()


# ---------------------------------------------------------------- consultas
def consultar(sql, params=None):
    with conectar() as conn:
        with conn.cursor() as cur:
            cur.execute(sql, params)
            return cur.fetchall()


def consultar_uno(sql, params=None):
    filas = consultar(sql, params)
    return filas[0] if filas else None


def ejecutar(sql, params=None, usuario_id=None):
    with transaccion(usuario_id) as cur:
        cur.execute(sql, params)


def fecha_hoy():
    """Fecha del sistema según PostgreSQL (zona America/Lima)."""
    return consultar_uno("SELECT fn_fecha_hoy() AS hoy")["hoy"]


def fecha_hoy_cur(cur):
    cur.execute("SELECT fn_fecha_hoy() AS hoy")
    return cur.fetchone()["hoy"]


# ---------------------------------------------------------------- utilidades de formularios
def limpio(valor):
    """Texto sin espacios sobrantes; vacío -> None."""
    if valor is None:
        return None
    valor = valor.strip()
    return valor or None


def decimal_de(valor, nombre="monto"):
    try:
        d = Decimal(str(valor).strip().replace(",", "."))
    except (InvalidOperation, ValueError):
        raise ErrorNegocio(f"El {nombre} no es un número válido.")
    return d.quantize(Decimal("0.01"))


def fecha_de(valor, nombre="fecha", obligatoria=True):
    valor = (valor or "").strip()
    if not valor:
        if obligatoria:
            raise ErrorNegocio(f"Indica la {nombre}.")
        return None
    try:
        return datetime.strptime(valor, "%Y-%m-%d").date()
    except ValueError:
        raise ErrorNegocio(f"La {nombre} no es una fecha válida.")


def entero_de(valor, nombre="valor"):
    try:
        return int(str(valor).strip())
    except (ValueError, TypeError):
        raise ErrorNegocio(f"El {nombre} no es un número entero válido.")


# ---------------------------------------------------------------- errores amigables
_CHECKS = {
    "ck_cliente_documento": "El número de documento no corresponde al tipo elegido (DNI: 8 dígitos, RUC: 11, CE: 9 a 12).",
    "ck_cliente_telefono": "El teléfono solo admite números, +, paréntesis, espacios y guiones (6 a 15 caracteres).",
    "ck_cliente_correo": "El correo electrónico no tiene un formato válido.",
    "ck_cliente_nombre": "El nombre o razón social no puede estar vacío.",
    "ck_deuda_monto": "El monto de la deuda debe ser mayor a cero.",
    "ck_deuda_fechas": "El vencimiento de la deuda no puede ser anterior a su emisión.",
    "ck_deuda_numero_origen": "El número del documento de origen no puede estar vacío.",
    "ck_deuda_concepto": "El concepto no puede estar vacío.",
    "ck_letra_fechas": "El vencimiento de la letra debe ser posterior a su emisión.",
    "ck_letra_monto": "El monto de la letra debe ser mayor a cero.",
    "ck_pago_monto": "El monto del pago debe ser mayor a cero.",
    "ck_detalle_pago_monto": "Cada monto aplicado a una letra debe ser mayor a cero.",
    "ck_usuario_nombre": "El usuario debe tener de 4 a 40 caracteres (letras, números, punto, guion o guion bajo).",
    "ck_usuario_correo": "El correo electrónico no tiene un formato válido.",
    "ck_protesto_motivo": "Indica el motivo del protesto.",
    "ck_renovacion_motivo": "Indica el motivo de la renovación.",
}
_UNICOS = {
    "uq_cliente_documento": "Ya existe un cliente con ese tipo y número de documento.",
    "uq_documento_origen": "Ese documento de origen ya fue registrado para este cliente.",
    "uq_usuario_nombre": "Ya existe un usuario con ese nombre.",
    "uq_usuario_correo": "Ya existe un usuario con ese correo.",
    "uq_pago_operacion": "Ese número de operación ya fue registrado con el mismo medio de pago.",
    "letra_numero_letra_key": "Ya existe una letra con ese número.",
    "protesto_id_letra_key": "Esa letra ya fue protestada anteriormente.",
}


def mensaje_error(e):
    """Convierte cualquier error en un mensaje entendible para el usuario."""
    if isinstance(e, ErrorNegocio):
        return str(e)
    if isinstance(e, errors.RaiseException):          # mensajes escritos en los triggers
        return e.diag.message_primary or "La base de datos rechazó la operación."
    if isinstance(e, errors.CheckViolation):
        return _CHECKS.get(e.diag.constraint_name, "Algún dato no cumple las reglas del sistema.")
    if isinstance(e, errors.UniqueViolation):
        return _UNICOS.get(e.diag.constraint_name, "Ya existe un registro con esos datos.")
    if isinstance(e, errors.ForeignKeyViolation):
        return "El registro está relacionado con otros datos y no se puede completar la operación."
    if isinstance(e, errors.NotNullViolation):
        return "Falta completar un dato obligatorio."
    if isinstance(e, (errors.DataError, errors.InvalidTextRepresentation)):
        return "Algún dato tiene un formato inválido."
    if isinstance(e, psycopg.OperationalError):
        return ("No se pudo conectar a PostgreSQL. Verifica que el servicio esté encendido "
                "y que los datos del archivo .env sean correctos.")
    try:
        current_app.logger.exception("Error de base de datos")
    except Exception:
        pass
    return "Ocurrió un error inesperado en la base de datos."


ERRORES_CAPTURABLES = (ErrorNegocio, psycopg.Error)
