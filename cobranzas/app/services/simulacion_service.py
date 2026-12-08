"""Simulación completa del ciclo de una letra renovada.

Corre dentro de una transacción que SIEMPRE termina en ROLLBACK: no deja datos.
El paso del tiempo se simula con  set_config('app.fecha_simulada', ...)  y por eso
las vistas (aging, cronograma) cambian como si pasaran los días.
"""
import random
from datetime import timedelta
from decimal import Decimal

from ..db import ErrorNegocio, fecha_hoy_cur, transaccion_simulada
from .canje_service import repartir_cuotas, _centimos, _soles


def _validar(cur):
    """'COMMIT simulado': dispara las validaciones diferidas."""
    cur.execute("SET CONSTRAINTS ALL IMMEDIATE")
    cur.execute("SET CONSTRAINTS ALL DEFERRED")


def _fijar_fecha(cur, fecha):
    cur.execute("SELECT set_config('app.fecha_simulada', %s, true)", (fecha.isoformat(),))


def _medio(cur, nombre):
    """Devuelve (id_medio, requiere_operacion); si no existe usa Efectivo."""
    for n in (nombre, "Efectivo"):
        cur.execute("""SELECT id_medio_pago, requiere_numero_operacion, nombre
                       FROM medio_pago WHERE nombre = %s AND estado""", (n,))
        m = cur.fetchone()
        if m:
            return m
    raise ErrorNegocio("No hay medios de pago activos (falta 'Efectivo').")


def _foto(cur, id_cliente, vistos):
    """Estado del cliente en este instante + cambios de estado nuevos del historial."""
    cur.execute("""SELECT numero_letra, origen, monto_original, total_pagado, saldo_pendiente,
                          fecha_vencimiento, estado,
                          GREATEST(fn_fecha_hoy() - fecha_vencimiento, 0) AS dias_mora
                   FROM vw_saldo_letras WHERE id_cliente = %s ORDER BY id_letra""", (id_cliente,))
    letras = cur.fetchall()
    cur.execute("SELECT * FROM vw_aging_cartera WHERE id_cliente = %s", (id_cliente,))
    aging = cur.fetchone()
    cur.execute("""SELECT numero_letra, estado_anterior, estado_nuevo, usuario, motivo
                   FROM vw_historial_letra
                   WHERE id_letra IN (SELECT id_letra FROM letra WHERE id_cliente = %s)
                   ORDER BY id_historial""", (id_cliente,))
    historial = cur.fetchall()
    nuevos = historial[vistos:]
    return letras, aging, nuevos, len(historial)


def simular(usuario_id, monto, abono, plazo_renovacion):
    cuotas = repartir_cuotas(_centimos(monto), 2)
    cuota1, cuota2 = _soles(cuotas[0]), _soles(cuotas[1])
    if abono <= 0 or abono >= cuota1:
        raise ErrorNegocio(f"El abono debe ser mayor a 0 y menor que la primera letra (S/ {cuota1:,.2f}).")

    pasos, vistos = [], 0
    sufijo = "".join(random.choices("0123456789", k=5))

    with transaccion_simulada(usuario_id) as cur:
        d0 = fecha_hoy_cur(cur)

        def registrar(titulo, fecha, texto, regla, cliente):
            nonlocal vistos
            letras, aging, nuevos, vistos = _foto(cur, cliente, vistos)
            pasos.append({"n": len(pasos) + 1, "titulo": titulo, "fecha": fecha,
                          "texto": texto, "regla": regla, "letras": letras,
                          "aging": aging, "cambios": nuevos})

        # ---------------------------------------------------- 1. VENTA AL CRÉDITO
        ruc = "20" + "".join(random.choices("0123456789", k=9))
        cur.execute("""INSERT INTO cliente (tipo_documento, numero_documento, nombre_razon_social)
                       VALUES ('RUC', %s, 'CLIENTE SIMULADO S.A.C.') RETURNING id_cliente""", (ruc,))
        cli = cur.fetchone()["id_cliente"]
        cur.execute("""INSERT INTO deuda (id_cliente, tipo_documento_origen, numero_documento_origen,
                                          concepto, fecha_emision, fecha_vencimiento, monto_original)
                       VALUES (%s, 'FACTURA', %s, 'Venta al crédito (simulación)', %s, %s, %s)
                       RETURNING id_deuda""", (cli, f"F-SIM-{sufijo}", d0, d0 + timedelta(days=30), monto))
        id_deuda = cur.fetchone()["id_deuda"]
        registrar("Venta al crédito", d0,
                  f"Se emite la factura F-SIM-{sufijo} por {monto:,.2f} soles a un cliente de prueba. "
                  "Nace una deuda en estado «pendiente».",
                  "La fecha de emisión no puede ser futura; el monto debe ser mayor a cero.", cli)

        # ---------------------------------------------------- 2. CANJE POR 2 LETRAS
        venc1, venc2 = d0 + timedelta(days=30), d0 + timedelta(days=60)
        cur.execute("""INSERT INTO canje (id_cliente, id_usuario, fecha_canje, monto_total, observacion)
                       VALUES (%s, %s, %s::date + LOCALTIME, %s, 'Canje simulado') RETURNING id_canje""",
                    (cli, usuario_id, d0, monto))
        id_canje = cur.fetchone()["id_canje"]
        ids_letra = []
        for k, (cuota, venc) in enumerate(((cuota1, venc1), (cuota2, venc2)), start=1):
            cur.execute("""INSERT INTO letra (id_cliente, numero_letra, origen, monto,
                                              fecha_emision, fecha_vencimiento)
                           VALUES (%s, %s, 'canje', %s, %s, %s) RETURNING id_letra""",
                        (cli, f"SIM-{sufijo}-L{k}", cuota, d0, venc))
            ids_letra.append(cur.fetchone()["id_letra"])
        cur.execute("""INSERT INTO detalle_canje (id_canje, id_deuda, monto_aplicado)
                       VALUES (%s, %s, %s) RETURNING id_detalle_canje""", (id_canje, id_deuda, monto))
        id_det = cur.fetchone()["id_detalle_canje"]
        for id_l, cuota in zip(ids_letra, (cuota1, cuota2)):
            cur.execute("""INSERT INTO distribucion_canje (id_detalle_canje, id_letra, monto_asignado)
                           VALUES (%s, %s, %s)""", (id_det, id_l, cuota))
        _validar(cur)
        registrar("Canje de la factura por 2 letras", d0,
                  f"La factura se canjea por dos letras: {cuota1:,.2f} (vence {venc1:%d/%m/%Y}) y "
                  f"{cuota2:,.2f} (vence {venc2:%d/%m/%Y}). La deuda pasa a «canjeada» y las letras nacen «vigentes».",
                  "La suma de las letras debe ser igual a lo canjeado; cada letra queda registrada en el historial.", cli)

        # ---------------------------------------------------- 3. VENCIMIENTO Y MORA
        f3 = venc1 + timedelta(days=20)
        _fijar_fecha(cur, f3)
        registrar("Vence la primera letra y entra en mora", f3,
                  f"Pasan {(f3 - d0).days} días. La primera letra venció el {venc1:%d/%m/%Y} y no se pagó: "
                  "ya aparece en el aging, tramo 1 a 30 días.",
                  "El aging se calcula con la fecha del sistema (aquí simulada), sin esperar meses reales.", cli)

        # ---------------------------------------------------- 4. ABONO PARCIAL
        medio = _medio(cur, "Efectivo")
        cur.execute("""INSERT INTO pago (id_cliente, id_usuario, id_medio_pago, fecha_pago, monto_total, observacion)
                       VALUES (%s, %s, %s, %s::date + LOCALTIME, %s, 'Abono parcial simulado') RETURNING id_pago""",
                    (cli, usuario_id, medio["id_medio_pago"], f3, abono))
        id_pago = cur.fetchone()["id_pago"]
        cur.execute("INSERT INTO detalle_pago (id_pago, id_letra, monto_aplicado) VALUES (%s, %s, %s)",
                    (id_pago, ids_letra[0], abono))
        _validar(cur)
        saldo1 = cuota1 - abono
        registrar("Abono parcial a la primera letra", f3,
                  f"El cliente abona {abono:,.2f} soles en efectivo. La letra sigue vigente con saldo de {saldo1:,.2f}.",
                  "No se puede pagar más que el saldo; el pago debe coincidir con la suma de sus detalles.", cli)

        # ---------------------------------------------------- 5. RENOVACIÓN
        nuevo_venc = f3 + timedelta(days=plazo_renovacion)
        num_nueva = f"SIM-{sufijo}-R1"
        cur.execute("SELECT set_config('app.motivo', 'Letra emitida por renovación de la primera letra', true)")
        cur.execute("""INSERT INTO letra (id_cliente, numero_letra, origen, monto, fecha_emision, fecha_vencimiento)
                       VALUES (%s, %s, 'renovacion', %s, %s, %s) RETURNING id_letra""",
                    (cli, num_nueva, saldo1, f3, nuevo_venc))
        id_nueva = cur.fetchone()["id_letra"]
        cur.execute("""INSERT INTO renovacion (id_usuario, fecha_renovacion, motivo)
                       VALUES (%s, %s::date + LOCALTIME, 'Cliente solicita prórroga (simulación)')
                       RETURNING id_renovacion""", (usuario_id, f3))
        id_ren = cur.fetchone()["id_renovacion"]
        cur.execute("""INSERT INTO detalle_renovacion (id_renovacion, id_letra_anterior, id_letra_nueva, monto_transferido)
                       VALUES (%s, %s, %s, %s)""", (id_ren, ids_letra[0], id_nueva, saldo1))
        cur.execute("SELECT set_config('app.motivo', 'Renovación: cliente solicita prórroga', true)")
        cur.execute("UPDATE letra SET estado = 'renovada' WHERE id_letra = %s", (ids_letra[0],))
        cur.execute("SELECT set_config('app.motivo', '', true)")
        _validar(cur)
        registrar("Renovación con nuevo vencimiento", f3,
                  f"El saldo de {saldo1:,.2f} pasa a una letra nueva ({num_nueva}) que vence el "
                  f"{nuevo_venc:%d/%m/%Y}. La letra original queda «renovada» (estado final) y ya no cuenta en la mora. "
                  "La cartera total no aumenta: la renovación no crea deuda nueva.",
                  "Orden: letra nueva → renovación → detalle → marcar la anterior. El nuevo vencimiento debe ser posterior "
                  "y lo transferido debe ser igual al saldo.", cli)

        # ---------------------------------------------------- 6. PROTESTO
        f6 = venc2 + timedelta(days=5)
        _fijar_fecha(cur, f6)
        cur.execute("""INSERT INTO protesto (id_letra, id_usuario, fecha_protesto, motivo)
                       VALUES (%s, %s, %s, 'Falta de pago (simulación)')""", (ids_letra[1], usuario_id, f6))
        registrar("Protesto de la segunda letra", f6,
                  f"La segunda letra venció el {venc2:%d/%m/%Y} sin pago. Se registra el protesto y la letra "
                  "pasa automáticamente a «protestada» (sigue en el aging).",
                  "Solo se protesta una letra vigente, vencida y con saldo.", cli)

        # ---------------------------------------------------- 7. PAGO FINAL
        f7 = f6 + timedelta(days=10)
        _fijar_fecha(cur, f7)
        for id_l, num_texto, monto_p, nombre_medio, op in (
                (id_nueva, num_nueva, saldo1, "Yape", f"OP-SIM-{sufijo}-1"),
                (ids_letra[1], f"SIM-{sufijo}-L2", cuota2, "Transferencia", f"OP-SIM-{sufijo}-2")):
            m = _medio(cur, nombre_medio)
            operacion = op if m["requiere_numero_operacion"] else None
            cur.execute("""INSERT INTO pago (id_cliente, id_usuario, id_medio_pago, fecha_pago,
                                             monto_total, numero_operacion, observacion)
                           VALUES (%s, %s, %s, %s::date + LOCALTIME, %s, %s, %s) RETURNING id_pago""",
                        (cli, usuario_id, m["id_medio_pago"], f7, monto_p, operacion, f"Pago {num_texto}"))
            idp = cur.fetchone()["id_pago"]
            cur.execute("INSERT INTO detalle_pago (id_pago, id_letra, monto_aplicado) VALUES (%s, %s, %s)",
                        (idp, id_l, monto_p))
        _validar(cur)
        registrar("Pago final: las letras se cancelan", f7,
                  "El cliente paga la letra renovada y la letra protestada. Ambas quedan «canceladas» y el aging "
                  "del cliente vuelve a cero.",
                  "Al pagarse el 100% del saldo, la letra se cancela sola y deja su registro en el historial.", cli)

        # ---------------------------------------------------- línea de tiempo y genealogía
        cur.execute("""SELECT letra_anterior, vencimiento_anterior, letra_nueva, vencimiento_nuevo,
                              monto_transferido, motivo
                       FROM vw_genealogia_renovaciones WHERE id_cliente = %s""", (cli,))
        genealogia = cur.fetchall()

    linea = []
    for p in pasos:
        for c in p["cambios"]:
            linea.append({"paso": p["n"], "fecha": p["fecha"], **c})
    return {"pasos": pasos, "linea": linea, "genealogia": genealogia, "inicio": d0,
            "monto": monto, "cuota1": cuota1, "cuota2": cuota2}
