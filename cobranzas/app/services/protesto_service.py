"""Protesto de letras vencidas."""
from ..db import ErrorNegocio, transaccion


def registrar_protesto(usuario_id, id_letra, fecha_protesto, motivo, observacion=None):
    """Inserta el protesto; un trigger pasa la letra a 'protestada' y deja el historial."""
    if not motivo:
        raise ErrorNegocio("Indica el motivo del protesto.")
    with transaccion(usuario_id) as cur:
        cur.execute("""INSERT INTO protesto (id_letra, id_usuario, fecha_protesto, motivo, observacion)
                       VALUES (%s, %s, %s, %s, %s) RETURNING id_protesto""",
                    (id_letra, usuario_id, fecha_protesto, motivo, observacion))
        return cur.fetchone()["id_protesto"]
