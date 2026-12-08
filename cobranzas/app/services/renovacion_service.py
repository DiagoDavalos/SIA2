"""Renovación de letras.

El saldo pendiente de la letra anterior pasa íntegro a una letra nueva con otro vencimiento.
Orden obligatorio: 1) letra nueva  2) renovación  3) detalle  4) marcar la anterior como renovada.
"""
from ..db import ErrorNegocio, transaccion, fecha_hoy_cur


def renovar_letra(usuario_id, id_letra_anterior, nuevo_vencimiento, motivo, observacion=None):
    if not motivo:
        raise ErrorNegocio("Indica el motivo de la renovación.")

    with transaccion(usuario_id) as cur:
        hoy = fecha_hoy_cur(cur)
        cur.execute("""SELECT id_cliente, numero_letra, estado, fecha_vencimiento
                       FROM letra WHERE id_letra = %s FOR UPDATE""", (id_letra_anterior,))
        ant = cur.fetchone()
        if not ant:
            raise ErrorNegocio("La letra no existe.")
        if ant["estado"] not in ("vigente", "protestada"):
            raise ErrorNegocio(f"Solo se renueva una letra vigente o protestada (estado actual: {ant['estado']}).")

        cur.execute("SELECT fn_saldo_letra(%s) AS saldo", (id_letra_anterior,))
        saldo = cur.fetchone()["saldo"]
        if saldo <= 0:
            raise ErrorNegocio("La letra no tiene saldo pendiente que renovar.")
        if nuevo_vencimiento <= ant["fecha_vencimiento"]:
            raise ErrorNegocio("El nuevo vencimiento debe ser posterior al vencimiento actual "
                               f"({ant['fecha_vencimiento']:%d/%m/%Y}).")
        if nuevo_vencimiento <= hoy:
            raise ErrorNegocio("El nuevo vencimiento debe ser posterior a la fecha de hoy.")

        # 1) letra nueva (origen renovación) por el saldo pendiente
        cur.execute("SELECT set_config('app.motivo', %s, true)",
                    (f"Letra emitida por renovación de {ant['numero_letra']}",))
        cur.execute("""INSERT INTO letra (id_cliente, numero_letra, origen, monto,
                                          fecha_emision, fecha_vencimiento)
                       VALUES (%s, %s, 'renovacion', %s, %s, %s) RETURNING id_letra""",
                    (ant["id_cliente"], f"RN-{id_letra_anterior:06d}", saldo, hoy, nuevo_vencimiento))
        id_nueva = cur.fetchone()["id_letra"]

        # 2) cabecera de la renovación
        cur.execute("""INSERT INTO renovacion (id_usuario, motivo, observacion)
                       VALUES (%s, %s, %s) RETURNING id_renovacion""",
                    (usuario_id, motivo, observacion))
        id_renovacion = cur.fetchone()["id_renovacion"]

        # 3) detalle: letra anterior -> letra nueva
        cur.execute("""INSERT INTO detalle_renovacion (id_renovacion, id_letra_anterior,
                                                       id_letra_nueva, monto_transferido)
                       VALUES (%s, %s, %s, %s)""",
                    (id_renovacion, id_letra_anterior, id_nueva, saldo))

        # 4) recién ahora la anterior pasa a 'renovada'
        cur.execute("SELECT set_config('app.motivo', %s, true)", (f"Renovación: {motivo}",))
        cur.execute("UPDATE letra SET estado = 'renovada' WHERE id_letra = %s", (id_letra_anterior,))
        cur.execute("SELECT set_config('app.motivo', '', true)")
    return id_nueva
