-- =====================================================================
-- PRUEBAS DEL SISTEMA DE COBRANZAS
-- Ejecutar DESPUES de 01_cobranzas_definitivo.sql, en la misma base.
--
-- No deja ningun dato: todo corre dentro de una transaccion que termina
-- en ROLLBACK. Los resultados salen en la pestaña "Messages" de pgAdmin.
--
-- Parte A: simula el ciclo completo de una letra renovada.
-- Parte B: intenta 18 operaciones invalidas; TODAS deben ser rechazadas.
-- =====================================================================
BEGIN;

CREATE TEMP TABLE resultados (
    orden INTEGER GENERATED ALWAYS AS IDENTITY,
    descripcion TEXT,
    ok BOOLEAN,
    detalle TEXT
);

-- Atajos para no escribir ids a mano
CREATE FUNCTION pg_temp.cli(p TEXT) RETURNS INTEGER AS $$
    SELECT id_cliente FROM cliente WHERE numero_documento = p $$ LANGUAGE sql;
CREATE FUNCTION pg_temp.let(p TEXT) RETURNS INTEGER AS $$
    SELECT id_letra FROM letra WHERE numero_letra = p $$ LANGUAGE sql;
CREATE FUNCTION pg_temp.usr() RETURNS INTEGER AS $$
    SELECT id_usuario FROM usuario WHERE nombre_usuario = 'admin_test' $$ LANGUAGE sql;
CREATE FUNCTION pg_temp.med(p TEXT) RETURNS INTEGER AS $$
    SELECT id_medio_pago FROM medio_pago WHERE nombre = p $$ LANGUAGE sql;
CREATE FUNCTION pg_temp.deu(p TEXT) RETURNS INTEGER AS $$
    SELECT id_deuda FROM deuda WHERE numero_documento_origen = p $$ LANGUAGE sql;

-- Ejecuta una operacion que DEBE fallar y anota si fue rechazada
CREATE FUNCTION pg_temp.debe_fallar(p_desc TEXT, p_sql TEXT) RETURNS VOID AS $$
DECLARE
    v_ok  BOOLEAN;
    v_msg TEXT;
BEGIN
    BEGIN
        EXECUTE p_sql;
        SET CONSTRAINTS ALL IMMEDIATE;   -- fuerza las validaciones de COMMIT
        RAISE EXCEPTION '__NO_FALLO__';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM = '__NO_FALLO__' THEN
            v_ok := FALSE;
            v_msg := 'NO fue rechazada (deberia haberlo sido)';
        ELSE
            v_ok := TRUE;
            v_msg := SQLERRM;
        END IF;
    END;
    SET CONSTRAINTS ALL DEFERRED;
    INSERT INTO resultados (descripcion, ok, detalle) VALUES (p_desc, v_ok, v_msg);
END;
$$ LANGUAGE plpgsql;

-- ---------------------------------------------------------------------
-- PARTE A. CICLO COMPLETO DE UNA LETRA RENOVADA
-- ---------------------------------------------------------------------

-- Usuario de prueba y "fecha de hoy" simulada
INSERT INTO usuario (id_rol, nombre_usuario, contrasena_hash, nombre_completo, correo)
VALUES ((SELECT id_rol FROM rol WHERE nombre = 'Administrador'),
        'admin_test', repeat('x', 60), 'Administrador de Prueba', 'admin@prueba.pe');

SELECT set_config('app.usuario_id', pg_temp.usr()::TEXT, TRUE);
SELECT set_config('app.fecha_simulada', '2026-11-01', TRUE);

-- Dos clientes
INSERT INTO cliente (tipo_documento, numero_documento, nombre_razon_social, correo)
VALUES ('RUC', '20123456789', 'Comercial Andina SAC', 'compras@andina.pe'),
       ('DNI', '12345678',    'Maria Quispe Huaman', NULL);

-- Paso 1. Ventas al credito (deudas)
INSERT INTO deuda (id_cliente, tipo_documento_origen, numero_documento_origen,
                   concepto, fecha_emision, fecha_vencimiento, monto_original)
VALUES (pg_temp.cli('20123456789'), 'FACTURA', 'F001-100',
        'Venta al credito de mercaderia', '2026-11-01', '2026-11-30', 3000.00),
       (pg_temp.cli('12345678'),    'FACTURA', 'F001-200',
        'Venta al credito de abarrotes',   '2026-11-01', '2026-11-30', 1000.00);

-- Paso 2. Canje de la factura F001-100 (3000) por 2 letras de 1500
INSERT INTO canje (id_cliente, id_usuario, fecha_canje, monto_total, observacion)
VALUES (pg_temp.cli('20123456789'), pg_temp.usr(), '2026-11-01 10:00', 3000.00,
        'Canje de F001-100 en 2 letras');

INSERT INTO letra (id_cliente, numero_letra, origen, monto, fecha_emision, fecha_vencimiento)
VALUES (pg_temp.cli('20123456789'), 'L-0001', 'canje', 1500.00, '2026-11-01', '2026-12-01'),
       (pg_temp.cli('20123456789'), 'L-0002', 'canje', 1500.00, '2026-11-01', '2027-01-01');

INSERT INTO detalle_canje (id_canje, id_deuda, monto_aplicado)
VALUES ((SELECT id_canje FROM canje WHERE observacion = 'Canje de F001-100 en 2 letras'),
        pg_temp.deu('F001-100'), 3000.00);

INSERT INTO distribucion_canje (id_detalle_canje, id_letra, monto_asignado)
SELECT dc.id_detalle_canje, pg_temp.let('L-0001'), 1500.00
FROM detalle_canje dc WHERE dc.id_deuda = pg_temp.deu('F001-100')
UNION ALL
SELECT dc.id_detalle_canje, pg_temp.let('L-0002'), 1500.00
FROM detalle_canje dc WHERE dc.id_deuda = pg_temp.deu('F001-100');

-- Cliente B: una deuda canjeada en una letra (se usa en la Parte B)
INSERT INTO canje (id_cliente, id_usuario, fecha_canje, monto_total, observacion)
VALUES (pg_temp.cli('12345678'), pg_temp.usr(), '2026-11-01 11:00', 1000.00,
        'Canje de F001-200 en 1 letra');

INSERT INTO letra (id_cliente, numero_letra, origen, monto, fecha_emision, fecha_vencimiento)
VALUES (pg_temp.cli('12345678'), 'L-0101', 'canje', 1000.00, '2026-11-01', '2026-12-15');

INSERT INTO detalle_canje (id_canje, id_deuda, monto_aplicado)
VALUES ((SELECT id_canje FROM canje WHERE observacion = 'Canje de F001-200 en 1 letra'),
        pg_temp.deu('F001-200'), 1000.00);

INSERT INTO distribucion_canje (id_detalle_canje, id_letra, monto_asignado)
SELECT dc.id_detalle_canje, pg_temp.let('L-0101'), 1000.00
FROM detalle_canje dc WHERE dc.id_deuda = pg_temp.deu('F001-200');

-- "COMMIT simulado": se disparan las validaciones diferidas
SET CONSTRAINTS ALL IMMEDIATE;
SET CONSTRAINTS ALL DEFERRED;

DO $$ BEGIN
    ASSERT (SELECT estado FROM deuda WHERE numero_documento_origen = 'F001-100') = 'canjeada',
        'La deuda F001-100 debia quedar canjeada';
    ASSERT (SELECT COUNT(*) FROM letra WHERE estado = 'vigente') = 3,
        'Debian existir 3 letras vigentes';
END $$;

-- Paso 3. Pasan 49 dias: L-0001 vence el 01/12 y no se paga
SELECT set_config('app.fecha_simulada', '2026-12-20', TRUE);

DO $$ BEGIN
    ASSERT (SELECT dias_1_30 FROM vw_aging_cartera
            WHERE id_cliente = pg_temp.cli('20123456789')) = 1500.00,
        'El aging debia mostrar 1500 en el tramo 1-30 dias';
END $$;

-- Paso 4. El cliente abona 500 a L-0001 (queda saldo de 1000)
INSERT INTO pago (id_cliente, id_usuario, id_medio_pago, fecha_pago, monto_total, observacion)
VALUES (pg_temp.cli('20123456789'), pg_temp.usr(), pg_temp.med('Efectivo'),
        '2026-12-20 09:00', 500.00, 'Abono parcial');

INSERT INTO detalle_pago (id_pago, id_letra, monto_aplicado)
VALUES ((SELECT id_pago FROM pago WHERE observacion = 'Abono parcial'),
        pg_temp.let('L-0001'), 500.00);

-- Paso 5. RENOVACION: el saldo de 1000 pasa a una letra nueva (L-0003) con nuevo vencimiento
SELECT set_config('app.motivo', 'Renovacion por solicitud del cliente', TRUE);

INSERT INTO letra (id_cliente, numero_letra, origen, monto, fecha_emision, fecha_vencimiento)
VALUES (pg_temp.cli('20123456789'), 'L-0003', 'renovacion', 1000.00, '2026-12-20', '2027-02-20');

INSERT INTO renovacion (id_usuario, fecha_renovacion, motivo)
VALUES (pg_temp.usr(), '2026-12-20 11:00', 'Cliente solicita prorroga de 60 dias');

INSERT INTO detalle_renovacion (id_renovacion, id_letra_anterior, id_letra_nueva, monto_transferido)
VALUES ((SELECT id_renovacion FROM renovacion WHERE motivo LIKE 'Cliente solicita%'),
        pg_temp.let('L-0001'), pg_temp.let('L-0003'), 1000.00);

UPDATE letra SET estado = 'renovada' WHERE id_letra = pg_temp.let('L-0001');
SELECT set_config('app.motivo', '', TRUE);

SET CONSTRAINTS ALL IMMEDIATE;
SET CONSTRAINTS ALL DEFERRED;

DO $$ BEGIN
    ASSERT (SELECT estado FROM letra WHERE numero_letra = 'L-0001') = 'renovada',
        'L-0001 debia quedar renovada';
    ASSERT (SELECT estado FROM letra WHERE numero_letra = 'L-0003') = 'vigente',
        'L-0003 debia quedar vigente';
    -- la letra renovada ya no cuenta en la cartera: el cliente solo debe L-0002 + L-0003
    ASSERT (SELECT SUM(saldo_pendiente) FROM vw_saldo_letras
            WHERE id_cliente = pg_temp.cli('20123456789')
              AND estado IN ('vigente', 'protestada')) = 2500.00,
        'La cartera del cliente debia ser 2500 (la renovacion no crea deuda nueva)';
END $$;

-- Paso 6. L-0002 vencio el 01/01 y sigue sin pagar: se protesta
SELECT set_config('app.fecha_simulada', '2027-02-05', TRUE);

INSERT INTO protesto (id_letra, id_usuario, fecha_protesto, motivo)
VALUES (pg_temp.let('L-0002'), pg_temp.usr(), '2027-02-05', 'Falta de pago');

DO $$ BEGIN
    ASSERT (SELECT estado FROM letra WHERE numero_letra = 'L-0002') = 'protestada',
        'L-0002 debia quedar protestada automaticamente';
END $$;

-- Paso 7. El cliente paga L-0003 (renovada) y L-0002 (protestada)
SELECT set_config('app.fecha_simulada', '2027-02-10', TRUE);

INSERT INTO pago (id_cliente, id_usuario, id_medio_pago, fecha_pago, monto_total,
                  numero_operacion, observacion)
VALUES (pg_temp.cli('20123456789'), pg_temp.usr(), pg_temp.med('Yape'),
        '2027-02-10 10:00', 1000.00, 'OP-0001', 'Pago L-0003'),
       (pg_temp.cli('20123456789'), pg_temp.usr(), pg_temp.med('Transferencia'),
        '2027-02-10 10:30', 1500.00, 'OP-0002', 'Pago L-0002');

INSERT INTO detalle_pago (id_pago, id_letra, monto_aplicado)
VALUES ((SELECT id_pago FROM pago WHERE observacion = 'Pago L-0003'),
        pg_temp.let('L-0003'), 1000.00),
       ((SELECT id_pago FROM pago WHERE observacion = 'Pago L-0002'),
        pg_temp.let('L-0002'), 1500.00);

SET CONSTRAINTS ALL IMMEDIATE;
SET CONSTRAINTS ALL DEFERRED;

DO $$ BEGIN
    ASSERT (SELECT estado FROM letra WHERE numero_letra = 'L-0003') = 'cancelada',
        'L-0003 debia quedar cancelada al pagarse completa';
    ASSERT (SELECT estado FROM letra WHERE numero_letra = 'L-0002') = 'cancelada',
        'L-0002 debia quedar cancelada al pagarse completa';
END $$;

-- Linea de tiempo del ciclo (se imprime en Messages)
DO $$
DECLARE
    r RECORD;
BEGIN
    RAISE NOTICE '=== CICLO COMPLETO: HISTORIAL DE ESTADOS DE LAS LETRAS DEL CLIENTE A ===';
    FOR r IN SELECT numero_letra, estado_anterior, estado_nuevo, motivo
             FROM vw_historial_letra
             WHERE numero_letra IN ('L-0001', 'L-0002', 'L-0003')
             ORDER BY id_historial LOOP
        RAISE NOTICE '% : % -> % | %', r.numero_letra,
                     COALESCE(r.estado_anterior, '(nueva)'), r.estado_nuevo, r.motivo;
    END LOOP;
    FOR r IN SELECT letra_anterior, vencimiento_anterior, letra_nueva,
                    vencimiento_nuevo, monto_transferido
             FROM vw_genealogia_renovaciones LOOP
        RAISE NOTICE 'RENOVACION: % (vencia %) -> % (vence %) por S/ %',
                     r.letra_anterior, r.vencimiento_anterior, r.letra_nueva,
                     r.vencimiento_nuevo, r.monto_transferido;
    END LOOP;
END $$;

-- ---------------------------------------------------------------------
-- PARTE B. OPERACIONES INVALIDAS (todas deben ser rechazadas)
-- La letra L-0101 (cliente B) sigue vigente con saldo de 1000.
-- ---------------------------------------------------------------------

SELECT pg_temp.debe_fallar('01 Pago mayor al saldo de la letra', $q$
    INSERT INTO pago (id_cliente, id_usuario, id_medio_pago, fecha_pago, monto_total, observacion)
    VALUES (pg_temp.cli('12345678'), pg_temp.usr(), pg_temp.med('Efectivo'), '2027-02-10 10:00', 1500, 'T01');
    INSERT INTO detalle_pago (id_pago, id_letra, monto_aplicado)
    VALUES ((SELECT id_pago FROM pago WHERE observacion = 'T01'), pg_temp.let('L-0101'), 1500);
$q$);

SELECT pg_temp.debe_fallar('02 Pago cuyo total no coincide con sus detalles', $q$
    INSERT INTO pago (id_cliente, id_usuario, id_medio_pago, fecha_pago, monto_total, observacion)
    VALUES (pg_temp.cli('12345678'), pg_temp.usr(), pg_temp.med('Efectivo'), '2027-02-10 10:00', 800, 'T02');
    INSERT INTO detalle_pago (id_pago, id_letra, monto_aplicado)
    VALUES ((SELECT id_pago FROM pago WHERE observacion = 'T02'), pg_temp.let('L-0101'), 700);
$q$);

SELECT pg_temp.debe_fallar('03 Pagar una letra de otro cliente', $q$
    INSERT INTO pago (id_cliente, id_usuario, id_medio_pago, fecha_pago, monto_total, observacion)
    VALUES (pg_temp.cli('20123456789'), pg_temp.usr(), pg_temp.med('Efectivo'), '2027-02-10 10:00', 100, 'T03');
    INSERT INTO detalle_pago (id_pago, id_letra, monto_aplicado)
    VALUES ((SELECT id_pago FROM pago WHERE observacion = 'T03'), pg_temp.let('L-0101'), 100);
$q$);

SELECT pg_temp.debe_fallar('04 Pagar una letra ya cancelada', $q$
    INSERT INTO pago (id_cliente, id_usuario, id_medio_pago, fecha_pago, monto_total, observacion)
    VALUES (pg_temp.cli('20123456789'), pg_temp.usr(), pg_temp.med('Efectivo'), '2027-02-10 10:00', 100, 'T04');
    INSERT INTO detalle_pago (id_pago, id_letra, monto_aplicado)
    VALUES ((SELECT id_pago FROM pago WHERE observacion = 'T04'), pg_temp.let('L-0002'), 100);
$q$);

SELECT pg_temp.debe_fallar('05 Pago por Yape sin numero de operacion', $q$
    INSERT INTO pago (id_cliente, id_usuario, id_medio_pago, fecha_pago, monto_total, observacion)
    VALUES (pg_temp.cli('12345678'), pg_temp.usr(), pg_temp.med('Yape'), '2027-02-10 10:00', 100, 'T05');
$q$);

SELECT pg_temp.debe_fallar('06 Canje mayor al saldo de la deuda', $q$
    INSERT INTO deuda (id_cliente, tipo_documento_origen, numero_documento_origen, concepto, fecha_emision, monto_original)
    VALUES (pg_temp.cli('12345678'), 'FACTURA', 'F001-202', 'Venta de prueba', '2027-02-10', 500);
    INSERT INTO canje (id_cliente, id_usuario, fecha_canje, monto_total, observacion)
    VALUES (pg_temp.cli('12345678'), pg_temp.usr(), '2027-02-10 10:00', 800, 'T06');
    INSERT INTO detalle_canje (id_canje, id_deuda, monto_aplicado)
    VALUES ((SELECT id_canje FROM canje WHERE observacion = 'T06'), pg_temp.deu('F001-202'), 800);
$q$);

SELECT pg_temp.debe_fallar('07 Canje cuyas letras no cubren la deuda aplicada', $q$
    INSERT INTO deuda (id_cliente, tipo_documento_origen, numero_documento_origen, concepto, fecha_emision, monto_original)
    VALUES (pg_temp.cli('12345678'), 'FACTURA', 'F001-201', 'Venta de prueba', '2027-02-10', 400);
    INSERT INTO canje (id_cliente, id_usuario, fecha_canje, monto_total, observacion)
    VALUES (pg_temp.cli('12345678'), pg_temp.usr(), '2027-02-10 10:00', 400, 'T07');
    INSERT INTO letra (id_cliente, numero_letra, origen, monto, fecha_emision, fecha_vencimiento)
    VALUES (pg_temp.cli('12345678'), 'L-0201', 'canje', 300, '2027-02-10', '2027-03-10');
    INSERT INTO detalle_canje (id_canje, id_deuda, monto_aplicado)
    VALUES ((SELECT id_canje FROM canje WHERE observacion = 'T07'), pg_temp.deu('F001-201'), 400);
    INSERT INTO distribucion_canje (id_detalle_canje, id_letra, monto_asignado)
    SELECT id_detalle_canje, pg_temp.let('L-0201'), 300 FROM detalle_canje
    WHERE id_deuda = pg_temp.deu('F001-201');
$q$);

SELECT pg_temp.debe_fallar('08 Cliente con DNI de 3 digitos', $q$
    INSERT INTO cliente (tipo_documento, numero_documento, nombre_razon_social)
    VALUES ('DNI', '123', 'Cliente Invalido');
$q$);

SELECT pg_temp.debe_fallar('09 Modificar el monto de una letra emitida', $q$
    UPDATE letra SET monto = 1 WHERE numero_letra = 'L-0101';
$q$);

SELECT pg_temp.debe_fallar('10 Eliminar un cliente', $q$
    DELETE FROM cliente WHERE numero_documento = '12345678';
$q$);

SELECT pg_temp.debe_fallar('11 Renovar sin dejar la letra anterior como renovada', $q$
    INSERT INTO letra (id_cliente, numero_letra, origen, monto, fecha_emision, fecha_vencimiento)
    VALUES (pg_temp.cli('12345678'), 'L-0102', 'renovacion', 1000, '2027-02-10', '2027-04-01');
    INSERT INTO renovacion (id_usuario, motivo) VALUES (pg_temp.usr(), 'T11');
    INSERT INTO detalle_renovacion (id_renovacion, id_letra_anterior, id_letra_nueva, monto_transferido)
    VALUES ((SELECT id_renovacion FROM renovacion WHERE motivo = 'T11'),
            pg_temp.let('L-0101'), pg_temp.let('L-0102'), 1000);
$q$);

SELECT pg_temp.debe_fallar('12 Renovar con vencimiento anterior al de la letra original', $q$
    INSERT INTO letra (id_cliente, numero_letra, origen, monto, fecha_emision, fecha_vencimiento)
    VALUES (pg_temp.cli('12345678'), 'L-0103', 'renovacion', 1000, '2026-12-01', '2026-12-10');
    INSERT INTO renovacion (id_usuario, motivo) VALUES (pg_temp.usr(), 'T12');
    INSERT INTO detalle_renovacion (id_renovacion, id_letra_anterior, id_letra_nueva, monto_transferido)
    VALUES ((SELECT id_renovacion FROM renovacion WHERE motivo = 'T12'),
            pg_temp.let('L-0101'), pg_temp.let('L-0103'), 1000);
$q$);

SELECT pg_temp.debe_fallar('13 Protestar una letra antes de su vencimiento', $q$
    INSERT INTO protesto (id_letra, id_usuario, fecha_protesto, motivo)
    VALUES (pg_temp.let('L-0101'), pg_temp.usr(), '2026-12-10', 'T13');
$q$);

SELECT pg_temp.debe_fallar('14 Modificar el historial de estados', $q$
    UPDATE historial_estado_letra SET motivo = 'manipulado';
$q$);

SELECT pg_temp.debe_fallar('15 Reabrir una letra renovada', $q$
    UPDATE letra SET estado = 'vigente' WHERE numero_letra = 'L-0001';
$q$);

SELECT pg_temp.debe_fallar('16 Cambiar estado sin identificar al usuario', $q$
    SELECT set_config('app.usuario_id', '', TRUE);
    UPDATE letra SET estado = 'cancelada' WHERE numero_letra = 'L-0101';
$q$);

SELECT pg_temp.debe_fallar('17 Desactivar al unico Administrador', $q$
    UPDATE usuario SET estado = FALSE WHERE nombre_usuario = 'admin_test';
$q$);

SELECT pg_temp.debe_fallar('18 Desactivar un cliente con letras abiertas', $q$
    UPDATE cliente SET estado = FALSE WHERE numero_documento = '12345678';
$q$);

-- ---------------------------------------------------------------------
-- RESUMEN
-- ---------------------------------------------------------------------
DO $$
DECLARE
    r RECORD;
    v_fallos INTEGER := 0;
BEGIN
    RAISE NOTICE '=== RESULTADO DE LAS PRUEBAS DE RECHAZO ===';
    FOR r IN SELECT * FROM resultados ORDER BY orden LOOP
        IF NOT r.ok THEN v_fallos := v_fallos + 1; END IF;
        RAISE NOTICE '% | % | %', CASE WHEN r.ok THEN 'OK   ' ELSE 'FALLO' END,
                     r.descripcion, r.detalle;
    END LOOP;
    IF v_fallos = 0 THEN
        RAISE NOTICE '>>> TODAS LAS PRUEBAS PASARON <<<';
    ELSE
        RAISE NOTICE '>>> HAY % PRUEBA(S) QUE NO FUERON RECHAZADAS <<<', v_fallos;
    END IF;
END $$;

ROLLBACK;
