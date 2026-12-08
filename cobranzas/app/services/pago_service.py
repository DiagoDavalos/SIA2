"""Registro y anulación de pagos (un pago puede aplicarse a varias letras)."""
from decimal import Decimal

from ..db import ErrorNegocio, transaccion


def registrar_pago(usuario_id, id_cliente, id_medio, fecha_pago, aplicaciones,
                   numero_operacion=None, observacion=None):
    """aplicaciones: [(id_letra, Decimal monto)]  ->  devuelve id_pago"""
    aplicaciones = [(i, m) for i, m in aplicaciones if m and m > 0]
    if not aplicaciones:
        raise ErrorNegocio("Indica el monto a pagar en al menos una letra.")
    total = sum((m for _, m in aplicaciones), Decimal("0"))

    with transaccion(usuario_id) as cur:
        # comprobación amable de saldos (la BD también lo valida)
        for id_letra, monto in aplicaciones:
            cur.execute("""SELECT numero_letra, saldo_pendiente, id_cliente
                           FROM vw_saldo_letras WHERE id_letra = %s""", (id_letra,))
            l = cur.fetchone()
            if not l or l["id_cliente"] != id_cliente:
                raise ErrorNegocio("Una de las letras no pertenece al cliente elegido.")
            if monto > l["saldo_pendiente"]:
                raise ErrorNegocio(
                    f"El pago a {l['numero_letra']} (S/ {monto:,.2f}) supera su saldo "
                    f"pendiente (S/ {l['saldo_pendiente']:,.2f}).")

        cur.execute("""INSERT INTO pago (id_cliente, id_usuario, id_medio_pago, fecha_pago,
                                         monto_total, numero_operacion, observacion)
                       VALUES (%s, %s, %s, %s::date + LOCALTIME, %s, %s, %s)
                       RETURNING id_pago""",
                    (id_cliente, usuario_id, id_medio, fecha_pago, total,
                     numero_operacion, observacion))
        id_pago = cur.fetchone()["id_pago"]

        for id_letra, monto in aplicaciones:
            cur.execute("""INSERT INTO detalle_pago (id_pago, id_letra, monto_aplicado)
                           VALUES (%s, %s, %s)""", (id_pago, id_letra, monto))
    return id_pago


def anular_pago(usuario_id, id_pago):
    """Anula el pago; las letras que quedaron canceladas se reabren automáticamente."""
    with transaccion(usuario_id) as cur:
        cur.execute("SELECT estado FROM pago WHERE id_pago = %s FOR UPDATE", (id_pago,))
        p = cur.fetchone()
        if not p:
            raise ErrorNegocio("El pago no existe.")
        if p["estado"] != "confirmado":
            raise ErrorNegocio("Solo se puede anular un pago confirmado.")
        cur.execute("UPDATE pago SET estado = 'anulado' WHERE id_pago = %s", (id_pago,))
