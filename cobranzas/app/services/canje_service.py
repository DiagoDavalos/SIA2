"""Canje de deudas por letras (la operación más delicada del sistema).

Todo ocurre en UNA transacción: canje -> letras -> detalle -> distribución.
Las validaciones diferidas de PostgreSQL se comprueban al hacer COMMIT.
"""
from decimal import Decimal

from ..db import ErrorNegocio, fecha_hoy_cur, transaccion


def _centimos(monto):
    return int((monto * 100).to_integral_value())


def _soles(centimos):
    return Decimal(centimos) / 100


def repartir_cuotas(total_centimos, n):
    """Cuotas iguales; la última absorbe el redondeo."""
    base = total_centimos // n
    return [base] * (n - 1) + [total_centimos - base * (n - 1)]


def distribuir(montos_deuda, cuotas):
    """Reparte las deudas (en orden) entre las letras como una 'cascada'.
    Devuelve [(indice_deuda, indice_letra, centimos)]."""
    resultado, j = [], 0
    resto_letra = cuotas[0]
    for i, pendiente in enumerate(montos_deuda):
        while pendiente > 0:
            tomar = min(pendiente, resto_letra)
            resultado.append((i, j, tomar))
            pendiente -= tomar
            resto_letra -= tomar
            if resto_letra == 0 and j + 1 < len(cuotas):
                j += 1
                resto_letra = cuotas[j]
    return resultado


def crear_canje(usuario_id, id_cliente, deudas, vencimientos, observacion=None):
    """deudas: [(id_deuda, Decimal monto_a_canjear)]; vencimientos: [date, ...]"""
    if not deudas:
        raise ErrorNegocio("Selecciona al menos una deuda para canjear.")
    n = len(vencimientos)
    if not 1 <= n <= 36:
        raise ErrorNegocio("El número de letras debe estar entre 1 y 36.")

    montos = [_centimos(m) for _, m in deudas]
    if any(m <= 0 for m in montos):
        raise ErrorNegocio("Cada monto a canjear debe ser mayor a cero.")
    total = sum(montos)
    cuotas = repartir_cuotas(total, n)
    if min(cuotas) <= 0:
        raise ErrorNegocio("El monto total es muy pequeño para dividirlo en tantas letras.")

    with transaccion(usuario_id) as cur:
        hoy = fecha_hoy_cur(cur)
        for v in vencimientos:
            if v <= hoy:
                raise ErrorNegocio("Todos los vencimientos deben ser posteriores a la fecha de hoy.")

        # comprobación amable de saldos (la BD también lo valida)
        for (id_deuda, monto), _m in zip(deudas, montos):
            cur.execute("""SELECT numero_documento_origen, saldo_por_canjear, estado, id_cliente
                           FROM vw_saldo_deudas WHERE id_deuda = %s""", (id_deuda,))
            d = cur.fetchone()
            if not d or d["id_cliente"] != id_cliente:
                raise ErrorNegocio("Una de las deudas no pertenece al cliente elegido.")
            if monto > d["saldo_por_canjear"]:
                raise ErrorNegocio(
                    f"El monto a canjear de {d['numero_documento_origen']} supera su saldo por canjear "
                    f"(S/ {d['saldo_por_canjear']:,.2f}).")

        cur.execute("""INSERT INTO canje (id_cliente, id_usuario, monto_total, observacion)
                       VALUES (%s, %s, %s, %s) RETURNING id_canje""",
                    (id_cliente, usuario_id, _soles(total), observacion))
        id_canje = cur.fetchone()["id_canje"]

        # letras del cronograma
        ids_letras = []
        for k, (cuota, venc) in enumerate(zip(cuotas, vencimientos), start=1):
            cur.execute("""INSERT INTO letra (id_cliente, numero_letra, origen, monto,
                                              fecha_emision, fecha_vencimiento)
                           VALUES (%s, %s, 'canje', %s, %s, %s) RETURNING id_letra""",
                        (id_cliente, f"LT-{id_canje:05d}-{k:02d}", _soles(cuota), hoy, venc))
            ids_letras.append(cur.fetchone()["id_letra"])

        # detalle del canje (una fila por deuda)
        ids_detalle = []
        for (id_deuda, _), m in zip(deudas, montos):
            cur.execute("""INSERT INTO detalle_canje (id_canje, id_deuda, monto_aplicado)
                           VALUES (%s, %s, %s) RETURNING id_detalle_canje""",
                        (id_canje, id_deuda, _soles(m)))
            ids_detalle.append(cur.fetchone()["id_detalle_canje"])

        # distribución de cada deuda entre las letras
        for i, j, c in distribuir(montos, cuotas):
            cur.execute("""INSERT INTO distribucion_canje (id_detalle_canje, id_letra, monto_asignado)
                           VALUES (%s, %s, %s)""", (ids_detalle[i], ids_letras[j], _soles(c)))
    return id_canje


def anular_canje(usuario_id, id_canje):
    """Anula el canje (si ninguna letra tiene pagos/protesto/renovación) y cancela sus letras."""
    with transaccion(usuario_id) as cur:
        cur.execute("SELECT estado FROM canje WHERE id_canje = %s FOR UPDATE", (id_canje,))
        c = cur.fetchone()
        if not c:
            raise ErrorNegocio("El canje no existe.")
        if c["estado"] != "confirmado":
            raise ErrorNegocio("Solo se puede anular un canje confirmado.")

        cur.execute("SELECT set_config('app.motivo', 'Canje anulado', true)")
        # primero el canje (las letras aún están vigentes) y luego sus letras
        cur.execute("UPDATE canje SET estado = 'anulado' WHERE id_canje = %s", (id_canje,))
        cur.execute("""SELECT DISTINCT d.id_letra
                       FROM distribucion_canje d
                       JOIN detalle_canje dc ON dc.id_detalle_canje = d.id_detalle_canje
                       WHERE dc.id_canje = %s""", (id_canje,))
        for fila in cur.fetchall():
            cur.execute("UPDATE letra SET estado = 'cancelada' WHERE id_letra = %s",
                        (fila["id_letra"],))
        cur.execute("SELECT set_config('app.motivo', '', true)")
