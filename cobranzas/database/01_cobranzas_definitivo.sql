-- =====================================================================
-- SISTEMA ADMINISTRATIVO DE COBRANZAS: LETRAS Y CONTROL DE MOROSIDAD
-- PostgreSQL - Script DEFINITIVO (estructura + restricciones + validaciones)
--
-- COMO EJECUTARLO:
--   1. Crea la base de datos sistema_cobranzas en pgAdmin.
--   2. Abre el Query Tool sobre esa base (debe estar VACIA).
--   3. Ejecuta TODO este archivo de una sola vez (F5).
--
-- ORDEN INTERNO: tablas -> indices -> funciones -> triggers -> vistas -> datos
-- =====================================================================

-- 0. ZONA HORARIA (afecta CURRENT_DATE y por tanto el aging)
DO $$
BEGIN
    EXECUTE format('ALTER DATABASE %I SET timezone TO %L',
                   current_database(), 'America/Lima');
END $$;
SET timezone TO 'America/Lima';

-- =====================================================================
-- 1. TABLAS
-- =====================================================================

-- 1. ROLES
CREATE TABLE rol (
    id_rol INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    nombre VARCHAR(40) NOT NULL,
    descripcion VARCHAR(150),
    estado BOOLEAN NOT NULL DEFAULT TRUE,

    CONSTRAINT ck_rol_nombre
        CHECK (nombre = TRIM(nombre) AND nombre <> ''),
    CONSTRAINT ck_rol_descripcion
        CHECK (descripcion IS NULL OR LENGTH(TRIM(descripcion)) > 0)
);
CREATE UNIQUE INDEX uq_rol_nombre ON rol (LOWER(nombre));

-- 2. USUARIOS
CREATE TABLE usuario (
    id_usuario INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_rol INTEGER NOT NULL REFERENCES rol(id_rol),
    nombre_usuario VARCHAR(40) NOT NULL,
    contrasena_hash VARCHAR(255) NOT NULL,
    nombre_completo VARCHAR(100) NOT NULL,
    correo VARCHAR(100),
    estado BOOLEAN NOT NULL DEFAULT TRUE,
    fecha_registro TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT ck_usuario_nombre
        CHECK (nombre_usuario ~ '^[A-Za-z0-9_.-]{4,40}$'),
    -- bcrypt mide 60 caracteres y argon2 mas de 90: evita guardar texto plano
    CONSTRAINT ck_usuario_hash
        CHECK (LENGTH(contrasena_hash) >= 50),
    CONSTRAINT ck_usuario_completo
        CHECK (LENGTH(TRIM(nombre_completo)) > 0),
    CONSTRAINT ck_usuario_correo
        CHECK (correo IS NULL
               OR correo ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$')
);
CREATE UNIQUE INDEX uq_usuario_nombre ON usuario (LOWER(nombre_usuario));
CREATE UNIQUE INDEX uq_usuario_correo ON usuario (LOWER(correo));

-- 3. CLIENTES
CREATE TABLE cliente (
    id_cliente INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    tipo_documento VARCHAR(10) NOT NULL,
    numero_documento VARCHAR(15) NOT NULL,
    nombre_razon_social VARCHAR(120) NOT NULL,
    direccion VARCHAR(180),
    telefono VARCHAR(15),
    correo VARCHAR(100),
    fecha_registro TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    estado BOOLEAN NOT NULL DEFAULT TRUE,

    CONSTRAINT uq_cliente_documento
        UNIQUE (tipo_documento, numero_documento),
    CONSTRAINT ck_cliente_tipo_documento
        CHECK (tipo_documento IN ('DNI', 'RUC', 'CE')),
    CONSTRAINT ck_cliente_documento
        CHECK (
            (tipo_documento = 'DNI' AND numero_documento ~ '^[0-9]{8}$')
         OR (tipo_documento = 'RUC' AND numero_documento ~ '^[0-9]{11}$')
         OR (tipo_documento = 'CE'  AND numero_documento ~ '^[0-9]{9,12}$')
        ),
    CONSTRAINT ck_cliente_nombre
        CHECK (nombre_razon_social = TRIM(nombre_razon_social)
               AND nombre_razon_social <> ''),
    CONSTRAINT ck_cliente_direccion
        CHECK (direccion IS NULL OR LENGTH(TRIM(direccion)) > 0),
    CONSTRAINT ck_cliente_telefono
        CHECK (telefono IS NULL OR telefono ~ '^[0-9+() -]{6,15}$'),
    CONSTRAINT ck_cliente_correo
        CHECK (correo IS NULL
               OR correo ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$')
);

-- 4. DEUDAS (originadas en ventas al credito)
CREATE TABLE deuda (
    id_deuda INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_cliente INTEGER NOT NULL REFERENCES cliente(id_cliente),
    tipo_documento_origen VARCHAR(20) NOT NULL,
    numero_documento_origen VARCHAR(30) NOT NULL,
    concepto VARCHAR(150) NOT NULL,
    fecha_emision DATE NOT NULL,
    fecha_vencimiento DATE,
    monto_original NUMERIC(14,2) NOT NULL,
    estado VARCHAR(25) NOT NULL DEFAULT 'pendiente',

    CONSTRAINT ck_deuda_tipo_origen
        CHECK (tipo_documento_origen IN
               ('FACTURA', 'BOLETA', 'NOTA_DEBITO', 'OTRO')),
    CONSTRAINT ck_deuda_numero_origen
        CHECK (numero_documento_origen = TRIM(numero_documento_origen)
               AND numero_documento_origen <> ''),
    CONSTRAINT ck_deuda_concepto
        CHECK (LENGTH(TRIM(concepto)) > 0),
    CONSTRAINT ck_deuda_monto
        CHECK (monto_original > 0),
    CONSTRAINT ck_deuda_fechas
        CHECK (fecha_vencimiento IS NULL
               OR fecha_vencimiento >= fecha_emision),
    CONSTRAINT ck_deuda_estado
        CHECK (estado IN ('pendiente', 'parcialmente_canjeada',
                          'canjeada', 'cancelada')),
    CONSTRAINT uq_documento_origen
        UNIQUE (id_cliente, tipo_documento_origen, numero_documento_origen)
);

-- 5. CANJES
CREATE TABLE canje (
    id_canje INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_cliente INTEGER NOT NULL REFERENCES cliente(id_cliente),
    id_usuario INTEGER NOT NULL REFERENCES usuario(id_usuario),
    fecha_canje TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    monto_total NUMERIC(14,2) NOT NULL,
    observacion VARCHAR(200),
    estado VARCHAR(15) NOT NULL DEFAULT 'confirmado',

    CONSTRAINT ck_canje_monto
        CHECK (monto_total > 0),
    CONSTRAINT ck_canje_estado
        CHECK (estado IN ('borrador', 'confirmado', 'anulado')),
    CONSTRAINT ck_canje_observacion
        CHECK (observacion IS NULL OR LENGTH(TRIM(observacion)) > 0)
);

-- 6. DETALLE DE CANJES (que deudas entran en cada canje)
CREATE TABLE detalle_canje (
    id_detalle_canje INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_canje INTEGER NOT NULL REFERENCES canje(id_canje),
    id_deuda INTEGER NOT NULL REFERENCES deuda(id_deuda),
    monto_aplicado NUMERIC(14,2) NOT NULL,

    CONSTRAINT ck_detalle_canje_monto CHECK (monto_aplicado > 0),
    CONSTRAINT uq_detalle_canje UNIQUE (id_canje, id_deuda)
);

-- 7. RENOVACIONES
CREATE TABLE renovacion (
    id_renovacion INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_usuario INTEGER NOT NULL REFERENCES usuario(id_usuario),
    fecha_renovacion TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    motivo VARCHAR(200) NOT NULL,
    observacion TEXT,
    estado VARCHAR(15) NOT NULL DEFAULT 'confirmada',

    CONSTRAINT ck_renovacion_motivo
        CHECK (LENGTH(TRIM(motivo)) > 0),
    CONSTRAINT ck_renovacion_estado
        CHECK (estado IN ('borrador', 'confirmada', 'anulada'))
);

-- 8. LETRAS
--    origen = 'canje'      -> la letra nace de un canje de deudas
--    origen = 'renovacion' -> la letra nace de renovar otra letra
CREATE TABLE letra (
    id_letra INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_cliente INTEGER NOT NULL REFERENCES cliente(id_cliente),
    numero_letra VARCHAR(30) NOT NULL UNIQUE,
    origen VARCHAR(12) NOT NULL DEFAULT 'canje',
    monto NUMERIC(14,2) NOT NULL,
    fecha_emision DATE NOT NULL,
    fecha_vencimiento DATE NOT NULL,
    estado VARCHAR(15) NOT NULL DEFAULT 'vigente',

    CONSTRAINT ck_letra_numero
        CHECK (numero_letra = TRIM(numero_letra) AND numero_letra <> ''),
    CONSTRAINT ck_letra_origen
        CHECK (origen IN ('canje', 'renovacion')),
    CONSTRAINT ck_letra_monto
        CHECK (monto > 0),
    CONSTRAINT ck_letra_fechas
        CHECK (fecha_vencimiento > fecha_emision),
    CONSTRAINT ck_letra_estado
        CHECK (estado IN ('vigente', 'cancelada', 'renovada', 'protestada'))
);

-- 9. DISTRIBUCION DE CANJES (como se reparte cada deuda entre las letras)
CREATE TABLE distribucion_canje (
    id_distribucion INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_detalle_canje INTEGER NOT NULL REFERENCES detalle_canje(id_detalle_canje),
    id_letra INTEGER NOT NULL REFERENCES letra(id_letra),
    monto_asignado NUMERIC(14,2) NOT NULL,

    CONSTRAINT ck_distribucion_monto CHECK (monto_asignado > 0),
    CONSTRAINT uq_distribucion UNIQUE (id_detalle_canje, id_letra)
);

-- 10. DETALLE DE RENOVACIONES (letra anterior -> letra nueva)
CREATE TABLE detalle_renovacion (
    id_detalle_renovacion INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_renovacion INTEGER NOT NULL REFERENCES renovacion(id_renovacion),
    id_letra_anterior INTEGER NOT NULL REFERENCES letra(id_letra),
    id_letra_nueva INTEGER NOT NULL REFERENCES letra(id_letra),
    monto_transferido NUMERIC(14,2) NOT NULL,

    CONSTRAINT ck_detalle_renovacion_distintas
        CHECK (id_letra_anterior <> id_letra_nueva),
    CONSTRAINT ck_detalle_renovacion_monto
        CHECK (monto_transferido > 0),
    CONSTRAINT uq_detalle_renovacion
        UNIQUE (id_renovacion, id_letra_anterior, id_letra_nueva)
);

-- 11. PROTESTOS (una letra solo puede protestarse una vez)
CREATE TABLE protesto (
    id_protesto INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_letra INTEGER NOT NULL UNIQUE REFERENCES letra(id_letra),
    id_usuario INTEGER NOT NULL REFERENCES usuario(id_usuario),
    fecha_protesto DATE NOT NULL,
    motivo VARCHAR(200) NOT NULL,
    observacion TEXT,

    CONSTRAINT ck_protesto_motivo CHECK (LENGTH(TRIM(motivo)) > 0)
);

-- 12. HISTORIAL DE ESTADOS DE LA LETRA (solo se inserta, nunca se modifica)
CREATE TABLE historial_estado_letra (
    id_historial INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_letra INTEGER NOT NULL REFERENCES letra(id_letra),
    id_usuario INTEGER NOT NULL REFERENCES usuario(id_usuario),
    estado_anterior VARCHAR(15),
    estado_nuevo VARCHAR(15) NOT NULL,
    fecha_cambio TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    motivo VARCHAR(200),

    CONSTRAINT ck_historial_estado_nuevo
        CHECK (estado_nuevo IN ('vigente', 'cancelada', 'renovada', 'protestada')),
    CONSTRAINT ck_historial_estado_anterior
        CHECK (estado_anterior IS NULL
               OR estado_anterior IN ('vigente', 'cancelada', 'renovada', 'protestada')),
    CONSTRAINT ck_historial_distintos
        CHECK (estado_anterior IS DISTINCT FROM estado_nuevo)
);

-- 13. MEDIOS DE PAGO
CREATE TABLE medio_pago (
    id_medio_pago INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    nombre VARCHAR(40) NOT NULL,
    requiere_numero_operacion BOOLEAN NOT NULL DEFAULT TRUE,
    estado BOOLEAN NOT NULL DEFAULT TRUE,

    CONSTRAINT ck_medio_pago_nombre
        CHECK (nombre = TRIM(nombre) AND nombre <> '')
);
CREATE UNIQUE INDEX uq_medio_pago_nombre ON medio_pago (LOWER(nombre));

-- 14. PAGOS
CREATE TABLE pago (
    id_pago INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_cliente INTEGER NOT NULL REFERENCES cliente(id_cliente),
    id_usuario INTEGER NOT NULL REFERENCES usuario(id_usuario),
    id_medio_pago INTEGER NOT NULL REFERENCES medio_pago(id_medio_pago),
    fecha_pago TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    monto_total NUMERIC(14,2) NOT NULL,
    numero_operacion VARCHAR(50),
    observacion VARCHAR(200),
    estado VARCHAR(15) NOT NULL DEFAULT 'confirmado',

    CONSTRAINT ck_pago_monto
        CHECK (monto_total > 0),
    CONSTRAINT ck_pago_estado
        CHECK (estado IN ('borrador', 'confirmado', 'anulado')),
    CONSTRAINT ck_pago_operacion
        CHECK (numero_operacion IS NULL
               OR (numero_operacion = TRIM(numero_operacion)
                   AND numero_operacion <> '')),
    CONSTRAINT ck_pago_observacion
        CHECK (observacion IS NULL OR LENGTH(TRIM(observacion)) > 0)
);

-- 15. DETALLE DE PAGOS (a que letras se aplica cada pago)
CREATE TABLE detalle_pago (
    id_detalle_pago INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_pago INTEGER NOT NULL REFERENCES pago(id_pago),
    id_letra INTEGER NOT NULL REFERENCES letra(id_letra),
    monto_aplicado NUMERIC(14,2) NOT NULL,

    CONSTRAINT ck_detalle_pago_monto CHECK (monto_aplicado > 0),
    CONSTRAINT uq_detalle_pago UNIQUE (id_pago, id_letra)
);

-- 16. AUDITORIA (solo se inserta, nunca se modifica)
CREATE TABLE auditoria (
    id_auditoria BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_usuario INTEGER REFERENCES usuario(id_usuario),
    tabla_afectada VARCHAR(50) NOT NULL,
    id_registro INTEGER,
    accion VARCHAR(30) NOT NULL,
    fecha_accion TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    descripcion TEXT,

    CONSTRAINT ck_auditoria_tabla CHECK (LENGTH(TRIM(tabla_afectada)) > 0),
    CONSTRAINT ck_auditoria_accion
        CHECK (accion IN ('INSERT', 'UPDATE', 'DELETE', 'LOGIN', 'LOGOUT', 'OTRO'))
);

-- Pagos: no repetir el mismo numero de operacion en el mismo medio de pago
CREATE UNIQUE INDEX uq_pago_operacion
    ON pago (id_medio_pago, numero_operacion)
    WHERE numero_operacion IS NOT NULL AND estado <> 'anulado';

-- =====================================================================
-- 2. INDICES
-- =====================================================================
CREATE INDEX idx_usuario_rol               ON usuario(id_rol);
CREATE INDEX idx_cliente_nombre            ON cliente(nombre_razon_social);
CREATE INDEX idx_deuda_cliente             ON deuda(id_cliente);
CREATE INDEX idx_deuda_estado              ON deuda(estado);
CREATE INDEX idx_canje_cliente             ON canje(id_cliente);
CREATE INDEX idx_canje_usuario             ON canje(id_usuario);
CREATE INDEX idx_detalle_canje_deuda       ON detalle_canje(id_deuda);
CREATE INDEX idx_distribucion_letra        ON distribucion_canje(id_letra);
CREATE INDEX idx_letra_cliente             ON letra(id_cliente);
CREATE INDEX idx_letra_vencimiento         ON letra(fecha_vencimiento);
CREATE INDEX idx_letra_estado              ON letra(estado);
CREATE INDEX idx_letra_abiertas            ON letra(fecha_vencimiento)
                                           WHERE estado IN ('vigente', 'protestada');
CREATE INDEX idx_renovacion_fecha          ON renovacion(fecha_renovacion);
CREATE INDEX idx_renovacion_usuario        ON renovacion(id_usuario);
CREATE INDEX idx_detalle_renovacion_ant    ON detalle_renovacion(id_letra_anterior);
CREATE INDEX idx_detalle_renovacion_nueva  ON detalle_renovacion(id_letra_nueva);
CREATE INDEX idx_protesto_usuario          ON protesto(id_usuario);
CREATE INDEX idx_pago_cliente_fecha        ON pago(id_cliente, fecha_pago);
CREATE INDEX idx_pago_usuario              ON pago(id_usuario);
CREATE INDEX idx_pago_medio                ON pago(id_medio_pago);
CREATE INDEX idx_detalle_pago_letra        ON detalle_pago(id_letra);
CREATE INDEX idx_historial_letra_fecha     ON historial_estado_letra(id_letra, fecha_cambio);
CREATE INDEX idx_historial_usuario         ON historial_estado_letra(id_usuario);
CREATE INDEX idx_auditoria_fecha           ON auditoria(fecha_accion);
CREATE INDEX idx_auditoria_usuario         ON auditoria(id_usuario);
CREATE INDEX idx_auditoria_tabla_registro  ON auditoria(tabla_afectada, id_registro);

-- =====================================================================
-- 3. FUNCIONES AUXILIARES
-- =====================================================================

-- Fecha "de hoy" del sistema. Normalmente es CURRENT_DATE, pero Flask puede
-- simular otra fecha con:  SET LOCAL app.fecha_simulada = '2027-03-15';
-- (asi se simula el paso del tiempo sin esperar meses reales)
CREATE OR REPLACE FUNCTION fn_fecha_hoy()
RETURNS DATE AS $$
    SELECT COALESCE(NULLIF(current_setting('app.fecha_simulada', TRUE), '')::DATE,
                    CURRENT_DATE);
$$ LANGUAGE sql STABLE;

-- Usuario que realiza la operacion (Flask lo fija con SET LOCAL app.usuario_id)
CREATE OR REPLACE FUNCTION fn_usuario_actual()
RETURNS INTEGER AS $$
    SELECT NULLIF(current_setting('app.usuario_id', TRUE), '')::INTEGER;
$$ LANGUAGE sql STABLE;

-- Saldo pendiente de una letra = monto - pagos confirmados
CREATE OR REPLACE FUNCTION fn_saldo_letra(p_id_letra INTEGER)
RETURNS NUMERIC AS $$
    SELECT l.monto - COALESCE((
        SELECT SUM(dp.monto_aplicado)
        FROM detalle_pago dp
        JOIN pago p ON p.id_pago = dp.id_pago
        WHERE dp.id_letra = l.id_letra
          AND p.estado = 'confirmado'
    ), 0)
    FROM letra l
    WHERE l.id_letra = p_id_letra;
$$ LANGUAGE sql;

-- Si Flask no indico usuario, usa el de la operacion (para cambios automaticos)
CREATE OR REPLACE FUNCTION fn_usuario_por_defecto(p_usuario INTEGER)
RETURNS VOID AS $$
BEGIN
    IF fn_usuario_actual() IS NULL THEN
        PERFORM set_config('app.usuario_id', p_usuario::TEXT, TRUE);
    END IF;
END;
$$ LANGUAGE plpgsql;

-- =====================================================================
-- 4. FUNCIONES GENERICAS DE PROTECCION
-- =====================================================================

-- No se borran registros: se desactivan o se anulan
CREATE OR REPLACE FUNCTION fn_bloquear_delete()
RETURNS TRIGGER AS $$
BEGIN
    RAISE EXCEPTION
    'No se permite eliminar registros de %. Use el campo estado para desactivar o anular.',
    TG_TABLE_NAME;
END;
$$ LANGUAGE plpgsql;

-- Tablas de solo insercion (historial y auditoria)
CREATE OR REPLACE FUNCTION fn_solo_insercion()
RETURNS TRIGGER AS $$
BEGIN
    RAISE EXCEPTION
    'La tabla % es de solo lectura/insercion: no se modifica ni se elimina.',
    TG_TABLE_NAME;
END;
$$ LANGUAGE plpgsql;

-- Maquina de estados de canje, pago y renovacion.
-- Argumentos: estado_final, estado_confirmado, estado_borrador, permite_anular_confirmado
CREATE OR REPLACE FUNCTION fn_validar_transicion_estado()
RETURNS TRIGGER AS $$
DECLARE
    v_final     TEXT    := TG_ARGV[0];
    v_conf      TEXT    := TG_ARGV[1];
    v_borr      TEXT    := TG_ARGV[2];
    v_anula_conf BOOLEAN := TG_ARGV[3]::BOOLEAN;
BEGIN
    IF NEW.estado = OLD.estado THEN
        RETURN NEW;
    END IF;

    IF OLD.estado = v_final THEN
        RAISE EXCEPTION 'Una operacion % no puede cambiar de estado', v_final;
    END IF;

    IF OLD.estado = v_conf AND NEW.estado = v_borr THEN
        RAISE EXCEPTION 'Una operacion % no puede volver a borrador', v_conf;
    END IF;

    IF OLD.estado = v_conf AND NEW.estado = v_final AND NOT v_anula_conf THEN
        RAISE EXCEPTION 'Una operacion % no puede anularse', v_conf;
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Una operacion confirmada o anulada no se edita (solo observacion y estado)
CREATE OR REPLACE FUNCTION fn_cabecera_inmutable()
RETURNS TRIGGER AS $$
BEGIN
    IF OLD.estado <> 'borrador'
       AND (to_jsonb(NEW) - 'estado' - 'observacion')
           IS DISTINCT FROM
           (to_jsonb(OLD) - 'estado' - 'observacion') THEN
        RAISE EXCEPTION
        'Una operacion confirmada o anulada no se puede modificar (tabla %)',
        TG_TABLE_NAME;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Los detalles de una operacion confirmada/anulada no se editan ni se borran
CREATE OR REPLACE FUNCTION fn_proteger_detalle()
RETURNS TRIGGER AS $$
DECLARE
    v_estado VARCHAR(15);
BEGIN
    IF TG_TABLE_NAME = 'detalle_pago' THEN
        SELECT estado INTO v_estado FROM pago WHERE id_pago = OLD.id_pago;
    ELSIF TG_TABLE_NAME = 'detalle_canje' THEN
        SELECT estado INTO v_estado FROM canje WHERE id_canje = OLD.id_canje;
    ELSIF TG_TABLE_NAME = 'distribucion_canje' THEN
        SELECT c.estado INTO v_estado
        FROM detalle_canje dc
        JOIN canje c ON c.id_canje = dc.id_canje
        WHERE dc.id_detalle_canje = OLD.id_detalle_canje;
    ELSIF TG_TABLE_NAME = 'detalle_renovacion' THEN
        SELECT estado INTO v_estado FROM renovacion
        WHERE id_renovacion = OLD.id_renovacion;
    END IF;

    IF v_estado IN ('confirmado', 'confirmada', 'anulado', 'anulada') THEN
        RAISE EXCEPTION
        'No se puede modificar ni eliminar el detalle de una operacion %',
        v_estado;
    END IF;

    IF TG_OP = 'DELETE' THEN
        RETURN OLD;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- La fecha de emision no puede ser futura (respecto a la fecha del sistema)
CREATE OR REPLACE FUNCTION fn_validar_fecha_emision()
RETURNS TRIGGER AS $$
BEGIN
    IF NEW.fecha_emision > fn_fecha_hoy() THEN
        RAISE EXCEPTION 'La fecha de emision no puede ser futura';
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- El usuario que registra una operacion debe estar activo
CREATE OR REPLACE FUNCTION fn_validar_usuario_activo()
RETURNS TRIGGER AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM usuario
                   WHERE id_usuario = NEW.id_usuario AND estado) THEN
        RAISE EXCEPTION 'El usuario esta inactivo y no puede registrar operaciones';
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- El cliente debe estar activo para recibir nuevas operaciones
CREATE OR REPLACE FUNCTION fn_validar_cliente_activo()
RETURNS TRIGGER AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM cliente
                   WHERE id_cliente = NEW.id_cliente AND estado) THEN
        RAISE EXCEPTION 'El cliente esta inactivo y no admite nuevas operaciones';
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- =====================================================================
-- 5. SEGURIDAD: ROLES, USUARIOS Y CLIENTES
-- =====================================================================

CREATE OR REPLACE FUNCTION fn_validar_rol_update()
RETURNS TRIGGER AS $$
BEGIN
    IF OLD.nombre = 'Administrador'
       AND (NEW.nombre <> OLD.nombre OR NOT NEW.estado) THEN
        RAISE EXCEPTION 'El rol Administrador no se puede renombrar ni desactivar';
    END IF;

    IF OLD.estado AND NOT NEW.estado
       AND EXISTS (SELECT 1 FROM usuario
                   WHERE id_rol = OLD.id_rol AND estado) THEN
        RAISE EXCEPTION 'No se puede desactivar un rol que tiene usuarios activos';
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_validar_rol_activo_usuario()
RETURNS TRIGGER AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM rol WHERE id_rol = NEW.id_rol AND estado) THEN
        RAISE EXCEPTION 'No se puede asignar un rol inactivo';
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Siempre debe quedar al menos un Administrador activo
CREATE OR REPLACE FUNCTION fn_proteger_ultimo_admin()
RETURNS TRIGGER AS $$
DECLARE
    v_admin_rol INTEGER;
BEGIN
    SELECT id_rol INTO v_admin_rol FROM rol WHERE nombre = 'Administrador';

    IF OLD.estado AND OLD.id_rol = v_admin_rol
       AND (NOT NEW.estado OR NEW.id_rol <> OLD.id_rol) THEN
        IF NOT EXISTS (SELECT 1 FROM usuario
                       WHERE id_rol = v_admin_rol AND estado
                         AND id_usuario <> OLD.id_usuario) THEN
            RAISE EXCEPTION 'Debe existir al menos un Administrador activo';
        END IF;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Un cliente solo se desactiva si no tiene obligaciones abiertas
CREATE OR REPLACE FUNCTION fn_validar_baja_cliente()
RETURNS TRIGGER AS $$
BEGIN
    IF OLD.estado AND NOT NEW.estado THEN
        IF EXISTS (SELECT 1 FROM letra
                   WHERE id_cliente = NEW.id_cliente
                     AND estado IN ('vigente', 'protestada'))
           OR EXISTS (SELECT 1 FROM deuda
                      WHERE id_cliente = NEW.id_cliente
                        AND estado IN ('pendiente', 'parcialmente_canjeada')) THEN
            RAISE EXCEPTION
            'No se puede desactivar un cliente con deudas o letras abiertas';
        END IF;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- =====================================================================
-- 6. DEUDAS Y CANJES
-- =====================================================================

-- Recalcula el estado de una deuda segun lo canjeado y valida el saldo.
-- Bloquea la fila de la deuda para evitar canjes simultaneos que la sobrepasen.
CREATE OR REPLACE FUNCTION fn_recalcular_estado_deuda(p_id_deuda INTEGER)
RETURNS VOID AS $$
DECLARE
    v_monto     NUMERIC(14,2);
    v_estado    VARCHAR(25);
    v_canjeado  NUMERIC(14,2);
    v_nuevo     VARCHAR(25);
BEGIN
    SELECT monto_original, estado
    INTO v_monto, v_estado
    FROM deuda
    WHERE id_deuda = p_id_deuda
    FOR UPDATE;

    SELECT COALESCE(SUM(dc.monto_aplicado), 0)
    INTO v_canjeado
    FROM detalle_canje dc
    JOIN canje c ON c.id_canje = dc.id_canje
    WHERE dc.id_deuda = p_id_deuda
      AND c.estado = 'confirmado';

    IF v_canjeado > v_monto THEN
        RAISE EXCEPTION
        'El canje supera el saldo por canjear de la deuda % (original %, canjeado %)',
        p_id_deuda, v_monto, v_canjeado;
    END IF;

    IF v_estado = 'cancelada' THEN
        IF v_canjeado > 0 THEN
            RAISE EXCEPTION 'Una deuda cancelada no puede tener canjes';
        END IF;
        RETURN;
    END IF;

    v_nuevo := CASE
        WHEN v_canjeado = 0       THEN 'pendiente'
        WHEN v_canjeado < v_monto THEN 'parcialmente_canjeada'
        ELSE 'canjeada'
    END;

    IF v_nuevo <> v_estado THEN
        UPDATE deuda SET estado = v_nuevo WHERE id_deuda = p_id_deuda;
    END IF;
END;
$$ LANGUAGE plpgsql;

-- El estado de la deuda es automatico; solo se permite cancelarla a mano
CREATE OR REPLACE FUNCTION fn_validar_update_deuda()
RETURNS TRIGGER AS $$
DECLARE
    v_canjeado NUMERIC(14,2);
    v_esperado VARCHAR(25);
BEGIN
    IF (NEW.monto_original <> OLD.monto_original
        OR NEW.id_cliente <> OLD.id_cliente)
       AND EXISTS (SELECT 1 FROM detalle_canje WHERE id_deuda = OLD.id_deuda) THEN
        RAISE EXCEPTION
        'No se puede cambiar el monto ni el cliente de una deuda que ya tiene canjes';
    END IF;

    IF NEW.estado IS DISTINCT FROM OLD.estado THEN
        SELECT COALESCE(SUM(dc.monto_aplicado), 0)
        INTO v_canjeado
        FROM detalle_canje dc
        JOIN canje c ON c.id_canje = dc.id_canje
        WHERE dc.id_deuda = OLD.id_deuda
          AND c.estado = 'confirmado';

        IF NEW.estado = 'cancelada' THEN
            IF v_canjeado > 0 THEN
                RAISE EXCEPTION 'No se puede cancelar una deuda que ya tiene canjes';
            END IF;
        ELSE
            v_esperado := CASE
                WHEN v_canjeado = 0              THEN 'pendiente'
                WHEN v_canjeado < NEW.monto_original THEN 'parcialmente_canjeada'
                ELSE 'canjeada'
            END;
            IF NEW.estado <> v_esperado THEN
                RAISE EXCEPTION
                'El estado de la deuda se calcula automaticamente (le corresponde: %)',
                v_esperado;
            END IF;
        END IF;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Detalle del canje: mismo cliente, deuda canjeable, fechas coherentes
CREATE OR REPLACE FUNCTION fn_validar_detalle_canje()
RETURNS TRIGGER AS $$
DECLARE
    v_cli_canje     INTEGER;
    v_est_canje     VARCHAR(15);
    v_fecha_canje   TIMESTAMP;
    v_cli_deuda     INTEGER;
    v_est_deuda     VARCHAR(25);
    v_fecha_emision DATE;
BEGIN
    SELECT id_cliente, estado, fecha_canje
    INTO v_cli_canje, v_est_canje, v_fecha_canje
    FROM canje WHERE id_canje = NEW.id_canje;

    SELECT id_cliente, estado, fecha_emision
    INTO v_cli_deuda, v_est_deuda, v_fecha_emision
    FROM deuda WHERE id_deuda = NEW.id_deuda;

    IF v_est_canje = 'anulado' THEN
        RAISE EXCEPTION 'No se pueden agregar deudas a un canje anulado';
    END IF;

    IF v_cli_canje <> v_cli_deuda THEN
        RAISE EXCEPTION 'La deuda y el canje pertenecen a clientes diferentes';
    END IF;

    IF v_est_deuda IN ('cancelada', 'canjeada') THEN
        RAISE EXCEPTION 'La deuda esta % y no admite canje', v_est_deuda;
    END IF;

    IF v_fecha_canje::DATE < v_fecha_emision THEN
        RAISE EXCEPTION 'El canje no puede ser anterior a la emision de la deuda';
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Despues de tocar un detalle de canje, recalcula la(s) deuda(s) afectada(s)
CREATE OR REPLACE FUNCTION fn_trg_recalcular_deuda()
RETURNS TRIGGER AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        PERFORM fn_recalcular_estado_deuda(OLD.id_deuda);
        RETURN OLD;
    END IF;

    PERFORM fn_recalcular_estado_deuda(NEW.id_deuda);
    IF TG_OP = 'UPDATE' AND OLD.id_deuda <> NEW.id_deuda THEN
        PERFORM fn_recalcular_estado_deuda(OLD.id_deuda);
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Cuando un canje cambia de estado (confirmar/anular) se recalculan sus deudas
CREATE OR REPLACE FUNCTION fn_trg_canje_recalcular_deudas()
RETURNS TRIGGER AS $$
DECLARE
    r RECORD;
BEGIN
    FOR r IN SELECT DISTINCT id_deuda FROM detalle_canje
             WHERE id_canje = NEW.id_canje LOOP
        PERFORM fn_recalcular_estado_deuda(r.id_deuda);
    END LOOP;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Anular un canje solo si ninguna de sus letras tiene pagos, protesto o renovacion
CREATE OR REPLACE FUNCTION fn_validar_anulacion_canje()
RETURNS TRIGGER AS $$
BEGIN
    IF NEW.estado = 'anulado' AND OLD.estado <> 'anulado' THEN
        IF EXISTS (
            SELECT 1
            FROM distribucion_canje dcj
            JOIN detalle_canje dc ON dc.id_detalle_canje = dcj.id_detalle_canje
            JOIN letra l ON l.id_letra = dcj.id_letra
            WHERE dc.id_canje = NEW.id_canje
              AND (l.estado <> 'vigente'
                   OR EXISTS (SELECT 1
                              FROM detalle_pago dp
                              JOIN pago p ON p.id_pago = dp.id_pago
                              WHERE dp.id_letra = l.id_letra
                                AND p.estado = 'confirmado'))
        ) THEN
            RAISE EXCEPTION
            'No se puede anular el canje: alguna de sus letras ya tiene pagos, protesto o renovacion';
        END IF;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Distribucion: el reparto debe ir a letras vigentes del mismo cliente y del mismo canje
CREATE OR REPLACE FUNCTION fn_validar_distribucion()
RETURNS TRIGGER AS $$
DECLARE
    v_id_canje    INTEGER;
    v_cli_canje   INTEGER;
    v_est_canje   VARCHAR(15);
    v_cli_letra   INTEGER;
    v_origen      VARCHAR(12);
    v_est_letra   VARCHAR(15);
BEGIN
    SELECT c.id_canje, c.id_cliente, c.estado
    INTO v_id_canje, v_cli_canje, v_est_canje
    FROM detalle_canje dc
    JOIN canje c ON c.id_canje = dc.id_canje
    WHERE dc.id_detalle_canje = NEW.id_detalle_canje;

    SELECT id_cliente, origen, estado
    INTO v_cli_letra, v_origen, v_est_letra
    FROM letra WHERE id_letra = NEW.id_letra;

    IF v_est_canje = 'anulado' THEN
        RAISE EXCEPTION 'No se puede distribuir en un canje anulado';
    END IF;

    IF v_cli_canje <> v_cli_letra THEN
        RAISE EXCEPTION 'La letra y el canje pertenecen a clientes diferentes';
    END IF;

    IF v_origen <> 'canje' THEN
        RAISE EXCEPTION 'Solo las letras con origen canje reciben distribucion de canjes';
    END IF;

    IF v_est_letra <> 'vigente' THEN
        RAISE EXCEPTION 'La letra debe estar vigente para recibir la distribucion';
    END IF;

    IF EXISTS (SELECT 1
               FROM distribucion_canje d
               JOIN detalle_canje dc ON dc.id_detalle_canje = d.id_detalle_canje
               WHERE d.id_letra = NEW.id_letra
                 AND dc.id_canje <> v_id_canje) THEN
        RAISE EXCEPTION 'La letra ya pertenece a otro canje';
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- VALIDACION DIFERIDA (se comprueba al hacer COMMIT):
--   * monto_total del canje = suma de sus detalles
--   * cada detalle = suma de su distribucion en letras
--   * canje anulado => sus letras quedan canceladas
CREATE OR REPLACE FUNCTION fn_validar_canje(p_id_canje INTEGER)
RETURNS VOID AS $$
DECLARE
    v_estado VARCHAR(15);
    v_total  NUMERIC(14,2);
    v_suma   NUMERIC(14,2);
    r        RECORD;
BEGIN
    SELECT estado, monto_total INTO v_estado, v_total
    FROM canje WHERE id_canje = p_id_canje;

    IF v_estado = 'anulado' THEN
        IF EXISTS (SELECT 1
                   FROM distribucion_canje dcj
                   JOIN detalle_canje dc ON dc.id_detalle_canje = dcj.id_detalle_canje
                   JOIN letra l ON l.id_letra = dcj.id_letra
                   WHERE dc.id_canje = p_id_canje
                     AND l.estado <> 'cancelada') THEN
            RAISE EXCEPTION
            'Al anular el canje %, todas sus letras deben quedar canceladas', p_id_canje;
        END IF;
        RETURN;
    END IF;

    IF v_estado <> 'confirmado' THEN
        RETURN;
    END IF;

    SELECT COALESCE(SUM(monto_aplicado), 0) INTO v_suma
    FROM detalle_canje WHERE id_canje = p_id_canje;

    IF v_suma <> v_total THEN
        RAISE EXCEPTION
        'El monto total del canje % (%) no coincide con la suma de sus detalles (%)',
        p_id_canje, v_total, v_suma;
    END IF;

    FOR r IN
        SELECT dc.id_detalle_canje, dc.monto_aplicado,
               COALESCE(SUM(d.monto_asignado), 0) AS distribuido
        FROM detalle_canje dc
        LEFT JOIN distribucion_canje d ON d.id_detalle_canje = dc.id_detalle_canje
        WHERE dc.id_canje = p_id_canje
        GROUP BY dc.id_detalle_canje, dc.monto_aplicado
    LOOP
        IF r.distribuido <> r.monto_aplicado THEN
            RAISE EXCEPTION
            'El detalle de canje % aplica % pero solo distribuye % en letras',
            r.id_detalle_canje, r.monto_aplicado, r.distribuido;
        END IF;
    END LOOP;
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_trg_validar_canje()
RETURNS TRIGGER AS $$
DECLARE
    v_id INTEGER;
BEGIN
    IF TG_TABLE_NAME = 'canje' OR TG_TABLE_NAME = 'detalle_canje' THEN
        v_id := NEW.id_canje;
    ELSE  -- distribucion_canje
        SELECT id_canje INTO v_id FROM detalle_canje
        WHERE id_detalle_canje = NEW.id_detalle_canje;
    END IF;
    PERFORM fn_validar_canje(v_id);
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

-- =====================================================================
-- 7. LETRAS: ESTADOS, HISTORIAL Y ORIGEN
-- =====================================================================

-- Toda letra nueva nace vigente
CREATE OR REPLACE FUNCTION fn_validar_letra_insert()
RETURNS TRIGGER AS $$
BEGIN
    IF NEW.estado <> 'vigente' THEN
        RAISE EXCEPTION 'Toda letra nueva debe registrarse como vigente';
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Los datos de una letra no cambian: solo su estado (una renovacion crea otra letra)
CREATE OR REPLACE FUNCTION fn_letra_inmutable()
RETURNS TRIGGER AS $$
BEGIN
    IF (to_jsonb(NEW) - 'estado') IS DISTINCT FROM (to_jsonb(OLD) - 'estado') THEN
        RAISE EXCEPTION
        'Los datos de una letra no se pueden modificar; solo su estado. Para cambiar el vencimiento registre una renovacion.';
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Maquina de estados de la letra
--   vigente   -> cancelada | renovada | protestada
--   protestada-> cancelada | renovada
--   cancelada -> vigente | protestada   (solo al anular un pago)
--   renovada  -> (estado final)
CREATE OR REPLACE FUNCTION fn_letra_transicion()
RETURNS TRIGGER AS $$
BEGIN
    IF NEW.estado = OLD.estado THEN
        RETURN NEW;
    END IF;

    IF OLD.estado = 'renovada' THEN
        RAISE EXCEPTION 'Una letra renovada es un estado final y no puede cambiar';
    END IF;

    IF OLD.estado = 'cancelada' AND NEW.estado NOT IN ('vigente', 'protestada') THEN
        RAISE EXCEPTION 'Una letra cancelada solo puede reabrirse (vigente o protestada)';
    END IF;

    IF OLD.estado = 'protestada' AND NEW.estado = 'vigente' THEN
        RAISE EXCEPTION 'Una letra protestada no puede volver a vigente';
    END IF;

    IF NEW.estado = 'protestada'
       AND NOT EXISTS (SELECT 1 FROM protesto WHERE id_letra = NEW.id_letra) THEN
        RAISE EXCEPTION 'Para pasar a protestada primero registre el protesto';
    END IF;

    IF NEW.estado = 'renovada'
       AND NOT EXISTS (SELECT 1
                       FROM detalle_renovacion dr
                       JOIN renovacion r ON r.id_renovacion = dr.id_renovacion
                       WHERE dr.id_letra_anterior = NEW.id_letra
                         AND r.estado <> 'anulada') THEN
        RAISE EXCEPTION 'Para pasar a renovada primero registre la renovacion';
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Historial automatico (alta de la letra y cada cambio de estado)
CREATE OR REPLACE FUNCTION fn_historial_estado_letra()
RETURNS TRIGGER AS $$
DECLARE
    v_usuario  INTEGER;
    v_anterior VARCHAR(15);
    v_motivo   TEXT;
BEGIN
    IF TG_OP = 'UPDATE' THEN
        IF NEW.estado IS NOT DISTINCT FROM OLD.estado THEN
            RETURN NEW;
        END IF;
        v_anterior := OLD.estado;
    END IF;

    v_usuario := fn_usuario_actual();
    IF v_usuario IS NULL THEN
        RAISE EXCEPTION 'No se identifico al usuario que modifica la letra (falta SET LOCAL app.usuario_id)';
    END IF;

    v_motivo := NULLIF(current_setting('app.motivo', TRUE), '');
    IF v_motivo IS NULL THEN
        v_motivo := CASE TG_OP
            WHEN 'INSERT' THEN 'Letra emitida'
            ELSE 'Cambio de estado registrado en el sistema'
        END;
    END IF;

    INSERT INTO historial_estado_letra
        (id_letra, id_usuario, estado_anterior, estado_nuevo, motivo)
    VALUES
        (NEW.id_letra, v_usuario, v_anterior, NEW.estado, LEFT(v_motivo, 200));

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- VALIDACION DIFERIDA: toda letra debe estar totalmente respaldada por su origen
--   origen canje      -> suma de distribucion_canje = monto de la letra
--   origen renovacion -> suma de monto_transferido recibido = monto de la letra
CREATE OR REPLACE FUNCTION fn_validar_origen_letra(p_id_letra INTEGER)
RETURNS VOID AS $$
DECLARE
    v_origen VARCHAR(12);
    v_monto  NUMERIC(14,2);
    v_suma   NUMERIC(14,2);
BEGIN
    SELECT origen, monto INTO v_origen, v_monto
    FROM letra WHERE id_letra = p_id_letra;

    IF v_origen = 'canje' THEN
        SELECT COALESCE(SUM(monto_asignado), 0) INTO v_suma
        FROM distribucion_canje WHERE id_letra = p_id_letra;

        IF v_suma <> v_monto THEN
            RAISE EXCEPTION
            'La letra % (origen canje) vale % pero el canje solo le distribuye %',
            p_id_letra, v_monto, v_suma;
        END IF;

        IF EXISTS (SELECT 1 FROM detalle_renovacion WHERE id_letra_nueva = p_id_letra) THEN
            RAISE EXCEPTION 'Una letra con origen canje no puede recibir renovaciones';
        END IF;
    ELSE
        SELECT COALESCE(SUM(monto_transferido), 0) INTO v_suma
        FROM detalle_renovacion WHERE id_letra_nueva = p_id_letra;

        IF v_suma <> v_monto THEN
            RAISE EXCEPTION
            'La letra % (origen renovacion) vale % pero solo recibe % de la renovacion',
            p_id_letra, v_monto, v_suma;
        END IF;

        IF EXISTS (SELECT 1 FROM distribucion_canje WHERE id_letra = p_id_letra) THEN
            RAISE EXCEPTION 'Una letra con origen renovacion no puede recibir distribucion de canjes';
        END IF;
    END IF;
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_trg_validar_origen_letra()
RETURNS TRIGGER AS $$
BEGIN
    IF TG_TABLE_NAME = 'detalle_renovacion' THEN
        PERFORM fn_validar_origen_letra(NEW.id_letra_nueva);
    ELSE  -- letra, distribucion_canje
        PERFORM fn_validar_origen_letra(NEW.id_letra);
    END IF;
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

-- =====================================================================
-- 8. RENOVACIONES Y PROTESTOS
-- =====================================================================

-- Detalle de renovacion: mismo cliente, letra anterior abierta, nueva con vencimiento posterior,
-- y monto transferido dentro del saldo de la letra anterior
CREATE OR REPLACE FUNCTION fn_validar_detalle_renovacion()
RETURNS TRIGGER AS $$
DECLARE
    v_est_renov   VARCHAR(15);
    v_cli_ant     INTEGER;
    v_est_ant     VARCHAR(15);
    v_venc_ant    DATE;
    v_emi_ant     DATE;
    v_cli_nueva   INTEGER;
    v_est_nueva   VARCHAR(15);
    v_origen      VARCHAR(12);
    v_venc_nueva  DATE;
    v_emi_nueva   DATE;
    v_saldo       NUMERIC(14,2);
    v_ya          NUMERIC(14,2);
BEGIN
    SELECT estado INTO v_est_renov FROM renovacion
    WHERE id_renovacion = NEW.id_renovacion;

    -- se bloquea la letra anterior mientras se valida
    SELECT id_cliente, estado, fecha_vencimiento, fecha_emision
    INTO v_cli_ant, v_est_ant, v_venc_ant, v_emi_ant
    FROM letra WHERE id_letra = NEW.id_letra_anterior
    FOR UPDATE;

    SELECT id_cliente, estado, origen, fecha_vencimiento, fecha_emision
    INTO v_cli_nueva, v_est_nueva, v_origen, v_venc_nueva, v_emi_nueva
    FROM letra WHERE id_letra = NEW.id_letra_nueva;

    IF v_est_renov = 'anulada' THEN
        RAISE EXCEPTION 'No se pueden agregar letras a una renovacion anulada';
    END IF;

    IF v_cli_ant <> v_cli_nueva THEN
        RAISE EXCEPTION 'La letra anterior y la nueva pertenecen a clientes diferentes';
    END IF;

    IF v_est_ant NOT IN ('vigente', 'protestada') THEN
        RAISE EXCEPTION 'Solo se renueva una letra vigente o protestada (estado actual: %)',
        v_est_ant;
    END IF;

    IF v_origen <> 'renovacion' THEN
        RAISE EXCEPTION 'La letra nueva debe tener origen renovacion';
    END IF;

    IF v_est_nueva <> 'vigente' THEN
        RAISE EXCEPTION 'La letra nueva debe estar vigente';
    END IF;

    IF v_venc_nueva <= v_venc_ant THEN
        RAISE EXCEPTION 'La letra nueva debe vencer despues de la letra anterior';
    END IF;

    IF v_emi_nueva < v_emi_ant THEN
        RAISE EXCEPTION 'La letra nueva no puede emitirse antes que la anterior';
    END IF;

    IF EXISTS (SELECT 1 FROM detalle_renovacion
               WHERE id_letra_nueva = NEW.id_letra_nueva
                 AND id_renovacion <> NEW.id_renovacion) THEN
        RAISE EXCEPTION 'La letra nueva ya pertenece a otra renovacion';
    END IF;

    v_saldo := fn_saldo_letra(NEW.id_letra_anterior);

    SELECT COALESCE(SUM(dr.monto_transferido), 0) INTO v_ya
    FROM detalle_renovacion dr
    JOIN renovacion r ON r.id_renovacion = dr.id_renovacion
    WHERE dr.id_letra_anterior = NEW.id_letra_anterior
      AND r.estado <> 'anulada'
      AND dr.id_detalle_renovacion <> COALESCE(NEW.id_detalle_renovacion, -1);

    IF v_ya + NEW.monto_transferido > v_saldo THEN
        RAISE EXCEPTION
        'Se transfiere % pero la letra anterior solo tiene saldo pendiente de %',
        v_ya + NEW.monto_transferido, v_saldo;
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- VALIDACION DIFERIDA de la renovacion confirmada:
--   * tiene detalle
--   * cada letra anterior quedo 'renovada'
--   * lo transferido = saldo pendiente de la letra anterior (no se crea deuda nueva)
--   * renovacion anulada => sus letras nuevas quedan canceladas
CREATE OR REPLACE FUNCTION fn_validar_renovacion(p_id_renovacion INTEGER)
RETURNS VOID AS $$
DECLARE
    v_estado VARCHAR(15);
    r        RECORD;
BEGIN
    SELECT estado INTO v_estado FROM renovacion
    WHERE id_renovacion = p_id_renovacion;

    IF v_estado = 'borrador' THEN
        RETURN;
    END IF;

    IF v_estado = 'anulada' THEN
        IF EXISTS (SELECT 1
                   FROM detalle_renovacion dr
                   JOIN letra l ON l.id_letra = dr.id_letra_nueva
                   WHERE dr.id_renovacion = p_id_renovacion
                     AND l.estado <> 'cancelada') THEN
            RAISE EXCEPTION
            'Al anular la renovacion %, sus letras nuevas deben quedar canceladas',
            p_id_renovacion;
        END IF;
        RETURN;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM detalle_renovacion
                   WHERE id_renovacion = p_id_renovacion) THEN
        RAISE EXCEPTION 'Una renovacion confirmada debe tener al menos un detalle';
    END IF;

    FOR r IN
        SELECT id_letra_anterior, SUM(monto_transferido) AS transferido
        FROM detalle_renovacion
        WHERE id_renovacion = p_id_renovacion
        GROUP BY id_letra_anterior
    LOOP
        IF (SELECT estado FROM letra WHERE id_letra = r.id_letra_anterior) <> 'renovada' THEN
            RAISE EXCEPTION
            'La letra anterior % debe quedar en estado renovada', r.id_letra_anterior;
        END IF;

        IF r.transferido <> fn_saldo_letra(r.id_letra_anterior) THEN
            RAISE EXCEPTION
            'Lo transferido (%) no coincide con el saldo pendiente (%) de la letra anterior %',
            r.transferido, fn_saldo_letra(r.id_letra_anterior), r.id_letra_anterior;
        END IF;
    END LOOP;
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_trg_validar_renovacion()
RETURNS TRIGGER AS $$
BEGIN
    PERFORM fn_validar_renovacion(NEW.id_renovacion);
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

-- Protesto: la letra debe estar vigente, vencida y con saldo
CREATE OR REPLACE FUNCTION fn_validar_protesto()
RETURNS TRIGGER AS $$
DECLARE
    v_estado VARCHAR(15);
    v_venc   DATE;
BEGIN
    SELECT estado, fecha_vencimiento INTO v_estado, v_venc
    FROM letra WHERE id_letra = NEW.id_letra
    FOR UPDATE;

    IF v_estado <> 'vigente' THEN
        RAISE EXCEPTION 'Solo se puede protestar una letra vigente (estado actual: %)',
        v_estado;
    END IF;

    IF NEW.fecha_protesto <= v_venc THEN
        RAISE EXCEPTION 'El protesto debe ser posterior al vencimiento de la letra';
    END IF;

    IF NEW.fecha_protesto > fn_fecha_hoy() THEN
        RAISE EXCEPTION 'La fecha de protesto no puede ser futura';
    END IF;

    IF fn_saldo_letra(NEW.id_letra) <= 0 THEN
        RAISE EXCEPTION 'No se puede protestar una letra sin saldo pendiente';
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Al registrar el protesto, la letra pasa automaticamente a protestada
CREATE OR REPLACE FUNCTION fn_protesto_actualiza_letra()
RETURNS TRIGGER AS $$
BEGIN
    PERFORM fn_usuario_por_defecto(NEW.id_usuario);
    PERFORM set_config('app.motivo', 'Protesto: ' || NEW.motivo, TRUE);
    UPDATE letra SET estado = 'protestada' WHERE id_letra = NEW.id_letra;
    PERFORM set_config('app.motivo', '', TRUE);
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Un protesto registrado solo admite corregir la observacion
CREATE OR REPLACE FUNCTION fn_protesto_inmutable()
RETURNS TRIGGER AS $$
BEGIN
    IF (to_jsonb(NEW) - 'observacion') IS DISTINCT FROM (to_jsonb(OLD) - 'observacion') THEN
        RAISE EXCEPTION 'Un protesto registrado no se puede modificar (solo su observacion)';
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- =====================================================================
-- 9. PAGOS
-- =====================================================================

-- Pago: medio activo, numero de operacion si el medio lo exige, fecha no futura
CREATE OR REPLACE FUNCTION fn_validar_pago()
RETURNS TRIGGER AS $$
DECLARE
    v_requiere BOOLEAN;
    v_activo   BOOLEAN;
BEGIN
    SELECT requiere_numero_operacion, estado
    INTO v_requiere, v_activo
    FROM medio_pago WHERE id_medio_pago = NEW.id_medio_pago;

    IF NOT v_activo THEN
        RAISE EXCEPTION 'El medio de pago esta inactivo';
    END IF;

    IF v_requiere AND NEW.numero_operacion IS NULL THEN
        RAISE EXCEPTION 'Este medio de pago exige numero de operacion';
    END IF;

    IF NEW.fecha_pago::DATE > fn_fecha_hoy() THEN
        RAISE EXCEPTION 'La fecha del pago no puede ser futura';
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Detalle de pago: no pagar de mas, ni letras de otro cliente, ni letras que no admiten pagos
CREATE OR REPLACE FUNCTION fn_validar_detalle_pago()
RETURNS TRIGGER AS $$
DECLARE
    v_cliente_pago   INTEGER;
    v_cliente_letra  INTEGER;
    v_monto_letra    NUMERIC(14,2);
    v_pagado         NUMERIC(14,2);
    v_estado_letra   VARCHAR(15);
    v_estado_pago    VARCHAR(15);
    v_fecha_pago     TIMESTAMP;
    v_fecha_emision  DATE;
BEGIN
    -- Bloquear la letra mientras se valida el pago
    SELECT id_cliente, monto, estado, fecha_emision
    INTO v_cliente_letra, v_monto_letra, v_estado_letra, v_fecha_emision
    FROM letra
    WHERE id_letra = NEW.id_letra
    FOR UPDATE;

    SELECT id_cliente, estado, fecha_pago
    INTO v_cliente_pago, v_estado_pago, v_fecha_pago
    FROM pago
    WHERE id_pago = NEW.id_pago;

    IF v_estado_pago <> 'confirmado' THEN
        RAISE EXCEPTION 'No se pueden aplicar detalles a un pago no confirmado';
    END IF;

    IF v_cliente_pago <> v_cliente_letra THEN
        RAISE EXCEPTION 'El pago y la letra pertenecen a clientes diferentes';
    END IF;

    IF v_estado_letra NOT IN ('vigente', 'protestada') THEN
        RAISE EXCEPTION 'La letra no admite pagos en su estado actual (%)', v_estado_letra;
    END IF;

    IF v_fecha_pago::DATE < v_fecha_emision THEN
        RAISE EXCEPTION 'El pago no puede ser anterior a la emision de la letra';
    END IF;

    SELECT COALESCE(SUM(dp.monto_aplicado), 0)
    INTO v_pagado
    FROM detalle_pago dp
    JOIN pago p ON p.id_pago = dp.id_pago
    WHERE dp.id_letra = NEW.id_letra
      AND p.estado = 'confirmado'
      AND dp.id_detalle_pago <> COALESCE(NEW.id_detalle_pago, -1);

    IF v_pagado + NEW.monto_aplicado > v_monto_letra THEN
        RAISE EXCEPTION 'El pago supera el saldo pendiente de la letra';
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Cancela la letra cuando se paga completa (y la reabre si se anula el pago)
CREATE OR REPLACE FUNCTION fn_sincronizar_estado_letra(p_id_letra INTEGER, p_usuario INTEGER)
RETURNS VOID AS $$
DECLARE
    v_estado VARCHAR(15);
    v_monto  NUMERIC(14,2);
    v_pagado NUMERIC(14,2);
    v_nuevo  VARCHAR(15);
    v_motivo TEXT;
BEGIN
    SELECT estado, monto INTO v_estado, v_monto
    FROM letra WHERE id_letra = p_id_letra
    FOR UPDATE;

    v_pagado := v_monto - fn_saldo_letra(p_id_letra);

    IF v_estado IN ('vigente', 'protestada') AND v_pagado >= v_monto THEN
        v_nuevo := 'cancelada';
        v_motivo := 'Cancelacion automatica: letra pagada en su totalidad';
    ELSIF v_estado = 'cancelada' AND v_pagado < v_monto
          AND EXISTS (SELECT 1 FROM detalle_pago WHERE id_letra = p_id_letra) THEN
        v_nuevo := CASE
            WHEN EXISTS (SELECT 1 FROM protesto WHERE id_letra = p_id_letra)
                THEN 'protestada'
            ELSE 'vigente'
        END;
        v_motivo := 'Reapertura automatica: se anulo un pago de la letra';
    END IF;

    IF v_nuevo IS NOT NULL THEN
        PERFORM fn_usuario_por_defecto(p_usuario);
        PERFORM set_config('app.motivo', v_motivo, TRUE);
        UPDATE letra SET estado = v_nuevo WHERE id_letra = p_id_letra;
        PERFORM set_config('app.motivo', '', TRUE);
    END IF;
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_trg_detalle_pago_sincroniza()
RETURNS TRIGGER AS $$
DECLARE
    v_usuario INTEGER;
BEGIN
    SELECT id_usuario INTO v_usuario FROM pago WHERE id_pago = NEW.id_pago;
    PERFORM fn_sincronizar_estado_letra(NEW.id_letra, v_usuario);
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Al anular un pago, sus letras se reabren; no se anula si alguna ya fue renovada
CREATE OR REPLACE FUNCTION fn_trg_pago_anulado_sincroniza()
RETURNS TRIGGER AS $$
DECLARE
    r RECORD;
BEGIN
    IF NEW.estado = 'anulado' AND OLD.estado <> 'anulado' THEN
        FOR r IN SELECT id_letra FROM detalle_pago WHERE id_pago = NEW.id_pago LOOP
            IF EXISTS (SELECT 1 FROM letra
                       WHERE id_letra = r.id_letra AND estado = 'renovada') THEN
                RAISE EXCEPTION
                'No se puede anular el pago: la letra % ya fue renovada', r.id_letra;
            END IF;
            PERFORM fn_sincronizar_estado_letra(r.id_letra, NEW.id_usuario);
        END LOOP;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- VALIDACION DIFERIDA: pago confirmado => monto_total = suma de sus detalles
CREATE OR REPLACE FUNCTION fn_validar_pago_total(p_id_pago INTEGER)
RETURNS VOID AS $$
DECLARE
    v_estado VARCHAR(15);
    v_total  NUMERIC(14,2);
    v_suma   NUMERIC(14,2);
BEGIN
    SELECT estado, monto_total INTO v_estado, v_total
    FROM pago WHERE id_pago = p_id_pago;

    IF v_estado <> 'confirmado' THEN
        RETURN;
    END IF;

    SELECT COALESCE(SUM(monto_aplicado), 0) INTO v_suma
    FROM detalle_pago WHERE id_pago = p_id_pago;

    IF v_suma <> v_total THEN
        RAISE EXCEPTION
        'El monto del pago % (%) no coincide con la suma aplicada a letras (%)',
        p_id_pago, v_total, v_suma;
    END IF;
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_trg_validar_pago_total()
RETURNS TRIGGER AS $$
BEGIN
    PERFORM fn_validar_pago_total(NEW.id_pago);
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

-- =====================================================================
-- 10. AUDITORIA AUTOMATICA
-- =====================================================================
-- Argumento del trigger: nombre de la columna clave primaria de la tabla
CREATE OR REPLACE FUNCTION fn_auditar()
RETURNS TRIGGER AS $$
DECLARE
    v_pk    TEXT  := TG_ARGV[0];
    v_new   JSONB := to_jsonb(NEW);
    v_old   JSONB;
    v_desc  TEXT;
    v_extra TEXT;
BEGIN
    IF TG_OP = 'INSERT' THEN
        v_desc := 'Registro creado';
    ELSE
        v_old := to_jsonb(OLD);

        -- nunca se registra el contenido de la contrasena, solo que cambio
        IF TG_TABLE_NAME = 'usuario' THEN
            IF v_new ->> 'contrasena_hash' IS DISTINCT FROM v_old ->> 'contrasena_hash' THEN
                v_extra := 'contrasena_hash modificada';
            END IF;
            v_new := v_new - 'contrasena_hash';
            v_old := v_old - 'contrasena_hash';
        END IF;

        SELECT string_agg(
                   n.key || ': ' || COALESCE(o.value, 'NULL')
                         || ' -> ' || COALESCE(n.value, 'NULL'),
                   '; ' ORDER BY n.key)
        INTO v_desc
        FROM jsonb_each_text(v_new) n
        JOIN jsonb_each_text(v_old) o ON o.key = n.key
        WHERE n.value IS DISTINCT FROM o.value;

        v_desc := concat_ws('; ', v_desc, v_extra);

        IF v_desc IS NULL OR v_desc = '' THEN
            RETURN NEW;  -- no hubo cambios reales
        END IF;
    END IF;

    INSERT INTO auditoria
        (id_usuario, tabla_afectada, id_registro, accion, descripcion)
    VALUES
        (fn_usuario_actual(), TG_TABLE_NAME, (v_new ->> v_pk)::INTEGER, TG_OP, v_desc);

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- =====================================================================
-- 11. TRIGGERS
-- =====================================================================

-- 11.1 Nunca se borra: se desactiva o se anula
DO $$
DECLARE
    t TEXT;
BEGIN
    FOREACH t IN ARRAY ARRAY['rol', 'usuario', 'cliente', 'deuda', 'canje',
                             'letra', 'renovacion', 'protesto', 'medio_pago', 'pago']
    LOOP
        EXECUTE format(
            'CREATE TRIGGER trg_no_delete_%1$s BEFORE DELETE ON %1$s
             FOR EACH ROW EXECUTE FUNCTION fn_bloquear_delete()', t);
    END LOOP;
END $$;

-- 11.2 Historial y auditoria: solo se insertan
CREATE TRIGGER trg_historial_solo_insercion
BEFORE UPDATE OR DELETE ON historial_estado_letra
FOR EACH ROW EXECUTE FUNCTION fn_solo_insercion();

CREATE TRIGGER trg_auditoria_solo_insercion
BEFORE UPDATE OR DELETE ON auditoria
FOR EACH ROW EXECUTE FUNCTION fn_solo_insercion();

-- 11.3 Seguridad
CREATE TRIGGER trg_rol_update
BEFORE UPDATE ON rol
FOR EACH ROW EXECUTE FUNCTION fn_validar_rol_update();

CREATE TRIGGER trg_usuario_rol_activo
BEFORE INSERT OR UPDATE OF id_rol ON usuario
FOR EACH ROW EXECUTE FUNCTION fn_validar_rol_activo_usuario();

CREATE TRIGGER trg_usuario_ultimo_admin
BEFORE UPDATE ON usuario
FOR EACH ROW EXECUTE FUNCTION fn_proteger_ultimo_admin();

CREATE TRIGGER trg_cliente_baja
BEFORE UPDATE OF estado ON cliente
FOR EACH ROW EXECUTE FUNCTION fn_validar_baja_cliente();

-- 11.4 Deudas
CREATE TRIGGER trg_deuda_cliente_activo
BEFORE INSERT ON deuda
FOR EACH ROW EXECUTE FUNCTION fn_validar_cliente_activo();

CREATE TRIGGER trg_deuda_fecha_emision
BEFORE INSERT ON deuda
FOR EACH ROW EXECUTE FUNCTION fn_validar_fecha_emision();

CREATE TRIGGER trg_deuda_update
BEFORE UPDATE ON deuda
FOR EACH ROW EXECUTE FUNCTION fn_validar_update_deuda();

-- 11.5 Canjes
CREATE TRIGGER trg_canje_usuario_activo
BEFORE INSERT ON canje
FOR EACH ROW EXECUTE FUNCTION fn_validar_usuario_activo();

CREATE TRIGGER trg_canje_cliente_activo
BEFORE INSERT ON canje
FOR EACH ROW EXECUTE FUNCTION fn_validar_cliente_activo();

CREATE TRIGGER trg_canje_transicion
BEFORE UPDATE OF estado ON canje
FOR EACH ROW EXECUTE FUNCTION
    fn_validar_transicion_estado('anulado', 'confirmado', 'borrador', 'true');

CREATE TRIGGER trg_canje_anulacion
BEFORE UPDATE OF estado ON canje
FOR EACH ROW EXECUTE FUNCTION fn_validar_anulacion_canje();

CREATE TRIGGER trg_canje_inmutable
BEFORE UPDATE ON canje
FOR EACH ROW EXECUTE FUNCTION fn_cabecera_inmutable();

CREATE TRIGGER trg_canje_recalcula_deudas
AFTER UPDATE OF estado ON canje
FOR EACH ROW EXECUTE FUNCTION fn_trg_canje_recalcular_deudas();

CREATE CONSTRAINT TRIGGER ctrg_canje_validar
AFTER INSERT OR UPDATE ON canje
DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION fn_trg_validar_canje();

-- Detalle de canje
CREATE TRIGGER trg_detalle_canje_validar
BEFORE INSERT OR UPDATE ON detalle_canje
FOR EACH ROW EXECUTE FUNCTION fn_validar_detalle_canje();

CREATE TRIGGER trg_detalle_canje_proteger
BEFORE UPDATE OR DELETE ON detalle_canje
FOR EACH ROW EXECUTE FUNCTION fn_proteger_detalle();

CREATE TRIGGER trg_detalle_canje_recalcula
AFTER INSERT OR UPDATE OR DELETE ON detalle_canje
FOR EACH ROW EXECUTE FUNCTION fn_trg_recalcular_deuda();

CREATE CONSTRAINT TRIGGER ctrg_detalle_canje_validar
AFTER INSERT OR UPDATE ON detalle_canje
DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION fn_trg_validar_canje();

-- Distribucion del canje
CREATE TRIGGER trg_distribucion_validar
BEFORE INSERT OR UPDATE ON distribucion_canje
FOR EACH ROW EXECUTE FUNCTION fn_validar_distribucion();

CREATE TRIGGER trg_distribucion_proteger
BEFORE UPDATE OR DELETE ON distribucion_canje
FOR EACH ROW EXECUTE FUNCTION fn_proteger_detalle();

CREATE CONSTRAINT TRIGGER ctrg_distribucion_canje
AFTER INSERT OR UPDATE ON distribucion_canje
DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION fn_trg_validar_canje();

CREATE CONSTRAINT TRIGGER ctrg_distribucion_origen
AFTER INSERT OR UPDATE ON distribucion_canje
DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION fn_trg_validar_origen_letra();

-- 11.6 Letras
CREATE TRIGGER trg_letra_insert
BEFORE INSERT ON letra
FOR EACH ROW EXECUTE FUNCTION fn_validar_letra_insert();

CREATE TRIGGER trg_letra_cliente_activo
BEFORE INSERT ON letra
FOR EACH ROW EXECUTE FUNCTION fn_validar_cliente_activo();

CREATE TRIGGER trg_letra_fecha_emision
BEFORE INSERT ON letra
FOR EACH ROW EXECUTE FUNCTION fn_validar_fecha_emision();

CREATE TRIGGER trg_letra_inmutable
BEFORE UPDATE ON letra
FOR EACH ROW EXECUTE FUNCTION fn_letra_inmutable();

CREATE TRIGGER trg_letra_transicion
BEFORE UPDATE OF estado ON letra
FOR EACH ROW EXECUTE FUNCTION fn_letra_transicion();

CREATE TRIGGER trg_historial_estado_letra
AFTER INSERT OR UPDATE OF estado ON letra
FOR EACH ROW EXECUTE FUNCTION fn_historial_estado_letra();

CREATE CONSTRAINT TRIGGER ctrg_letra_origen
AFTER INSERT ON letra
DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION fn_trg_validar_origen_letra();

-- 11.7 Renovaciones
CREATE TRIGGER trg_renovacion_usuario_activo
BEFORE INSERT ON renovacion
FOR EACH ROW EXECUTE FUNCTION fn_validar_usuario_activo();

CREATE TRIGGER trg_renovacion_transicion
BEFORE UPDATE OF estado ON renovacion
FOR EACH ROW EXECUTE FUNCTION
    fn_validar_transicion_estado('anulada', 'confirmada', 'borrador', 'false');

CREATE TRIGGER trg_renovacion_inmutable
BEFORE UPDATE ON renovacion
FOR EACH ROW EXECUTE FUNCTION fn_cabecera_inmutable();

CREATE CONSTRAINT TRIGGER ctrg_renovacion_validar
AFTER INSERT OR UPDATE ON renovacion
DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION fn_trg_validar_renovacion();

CREATE TRIGGER trg_detalle_renovacion_validar
BEFORE INSERT OR UPDATE ON detalle_renovacion
FOR EACH ROW EXECUTE FUNCTION fn_validar_detalle_renovacion();

CREATE TRIGGER trg_detalle_renovacion_proteger
BEFORE UPDATE OR DELETE ON detalle_renovacion
FOR EACH ROW EXECUTE FUNCTION fn_proteger_detalle();

CREATE CONSTRAINT TRIGGER ctrg_detalle_renovacion_validar
AFTER INSERT OR UPDATE ON detalle_renovacion
DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION fn_trg_validar_renovacion();

CREATE CONSTRAINT TRIGGER ctrg_detalle_renovacion_origen
AFTER INSERT OR UPDATE ON detalle_renovacion
DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION fn_trg_validar_origen_letra();

-- 11.8 Protestos
CREATE TRIGGER trg_protesto_usuario_activo
BEFORE INSERT ON protesto
FOR EACH ROW EXECUTE FUNCTION fn_validar_usuario_activo();

CREATE TRIGGER trg_protesto_validar
BEFORE INSERT ON protesto
FOR EACH ROW EXECUTE FUNCTION fn_validar_protesto();

CREATE TRIGGER trg_protesto_actualiza_letra
AFTER INSERT ON protesto
FOR EACH ROW EXECUTE FUNCTION fn_protesto_actualiza_letra();

CREATE TRIGGER trg_protesto_inmutable
BEFORE UPDATE ON protesto
FOR EACH ROW EXECUTE FUNCTION fn_protesto_inmutable();

-- 11.9 Pagos
CREATE TRIGGER trg_pago_usuario_activo
BEFORE INSERT ON pago
FOR EACH ROW EXECUTE FUNCTION fn_validar_usuario_activo();

CREATE TRIGGER trg_pago_cliente_activo
BEFORE INSERT ON pago
FOR EACH ROW EXECUTE FUNCTION fn_validar_cliente_activo();

CREATE TRIGGER trg_pago_validar
BEFORE INSERT ON pago
FOR EACH ROW EXECUTE FUNCTION fn_validar_pago();

CREATE TRIGGER trg_pago_transicion
BEFORE UPDATE OF estado ON pago
FOR EACH ROW EXECUTE FUNCTION
    fn_validar_transicion_estado('anulado', 'confirmado', 'borrador', 'true');

CREATE TRIGGER trg_pago_inmutable
BEFORE UPDATE ON pago
FOR EACH ROW EXECUTE FUNCTION fn_cabecera_inmutable();

CREATE TRIGGER trg_pago_anulado_sincroniza
AFTER UPDATE OF estado ON pago
FOR EACH ROW EXECUTE FUNCTION fn_trg_pago_anulado_sincroniza();

CREATE CONSTRAINT TRIGGER ctrg_pago_total
AFTER INSERT OR UPDATE ON pago
DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION fn_trg_validar_pago_total();

CREATE TRIGGER trg_validar_detalle_pago
BEFORE INSERT OR UPDATE ON detalle_pago
FOR EACH ROW EXECUTE FUNCTION fn_validar_detalle_pago();

CREATE TRIGGER trg_detalle_pago_proteger
BEFORE UPDATE OR DELETE ON detalle_pago
FOR EACH ROW EXECUTE FUNCTION fn_proteger_detalle();

CREATE TRIGGER trg_detalle_pago_sincroniza
AFTER INSERT ON detalle_pago
FOR EACH ROW EXECUTE FUNCTION fn_trg_detalle_pago_sincroniza();

CREATE CONSTRAINT TRIGGER ctrg_detalle_pago_total
AFTER INSERT OR UPDATE ON detalle_pago
DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION fn_trg_validar_pago_total();

-- 11.10 Auditoria automatica (el argumento es la clave primaria de cada tabla)
CREATE TRIGGER trg_aud_rol        AFTER INSERT OR UPDATE ON rol        FOR EACH ROW EXECUTE FUNCTION fn_auditar('id_rol');
CREATE TRIGGER trg_aud_usuario    AFTER INSERT OR UPDATE ON usuario    FOR EACH ROW EXECUTE FUNCTION fn_auditar('id_usuario');
CREATE TRIGGER trg_aud_cliente    AFTER INSERT OR UPDATE ON cliente    FOR EACH ROW EXECUTE FUNCTION fn_auditar('id_cliente');
CREATE TRIGGER trg_aud_deuda      AFTER INSERT OR UPDATE ON deuda      FOR EACH ROW EXECUTE FUNCTION fn_auditar('id_deuda');
CREATE TRIGGER trg_aud_canje      AFTER INSERT OR UPDATE ON canje      FOR EACH ROW EXECUTE FUNCTION fn_auditar('id_canje');
CREATE TRIGGER trg_aud_letra      AFTER INSERT OR UPDATE ON letra      FOR EACH ROW EXECUTE FUNCTION fn_auditar('id_letra');
CREATE TRIGGER trg_aud_renovacion AFTER INSERT OR UPDATE ON renovacion FOR EACH ROW EXECUTE FUNCTION fn_auditar('id_renovacion');
CREATE TRIGGER trg_aud_protesto   AFTER INSERT OR UPDATE ON protesto   FOR EACH ROW EXECUTE FUNCTION fn_auditar('id_protesto');
CREATE TRIGGER trg_aud_pago       AFTER INSERT OR UPDATE ON pago       FOR EACH ROW EXECUTE FUNCTION fn_auditar('id_pago');
CREATE TRIGGER trg_aud_medio_pago AFTER INSERT OR UPDATE ON medio_pago FOR EACH ROW EXECUTE FUNCTION fn_auditar('id_medio_pago');

-- =====================================================================
-- 12. VISTAS PARA LOS REPORTES
--     Todas usan fn_fecha_hoy(), asi funcionan igual con la fecha real
--     o con una fecha simulada (SET LOCAL app.fecha_simulada = 'AAAA-MM-DD')
-- =====================================================================

-- Vista 1. Saldo pendiente por letra
CREATE VIEW vw_saldo_letras AS
SELECT
    l.id_letra,
    l.numero_letra,
    l.id_cliente,
    c.nombre_razon_social AS cliente,
    l.origen,
    l.monto AS monto_original,
    COALESCE(pg.total_pagado, 0) AS total_pagado,
    l.monto - COALESCE(pg.total_pagado, 0) AS saldo_pendiente,
    l.fecha_emision,
    l.fecha_vencimiento,
    l.estado
FROM letra l
JOIN cliente c ON c.id_cliente = l.id_cliente
LEFT JOIN (
    SELECT dp.id_letra, SUM(dp.monto_aplicado) AS total_pagado
    FROM detalle_pago dp
    JOIN pago p ON p.id_pago = dp.id_pago
    WHERE p.estado = 'confirmado'
    GROUP BY dp.id_letra
) pg ON pg.id_letra = l.id_letra;

-- Vista 2. Saldo por canjear de cada deuda
CREATE VIEW vw_saldo_deudas AS
SELECT
    d.id_deuda,
    d.id_cliente,
    c.nombre_razon_social AS cliente,
    d.tipo_documento_origen,
    d.numero_documento_origen,
    d.concepto,
    d.fecha_emision,
    d.fecha_vencimiento,
    d.monto_original,
    COALESCE(k.canjeado, 0) AS monto_canjeado,
    d.monto_original - COALESCE(k.canjeado, 0) AS saldo_por_canjear,
    d.estado
FROM deuda d
JOIN cliente c ON c.id_cliente = d.id_cliente
LEFT JOIN (
    SELECT dc.id_deuda, SUM(dc.monto_aplicado) AS canjeado
    FROM detalle_canje dc
    JOIN canje ca ON ca.id_canje = dc.id_canje
    WHERE ca.estado = 'confirmado'
    GROUP BY dc.id_deuda
) k ON k.id_deuda = d.id_deuda;

-- Vista 3. Aging de cartera (antiguedad de saldos 30/60/90)
CREATE VIEW vw_aging_cartera AS
SELECT
    id_cliente,
    cliente,
    SUM(saldo_pendiente) AS total_moroso,
    SUM(CASE WHEN fn_fecha_hoy() - fecha_vencimiento BETWEEN 1 AND 30
             THEN saldo_pendiente ELSE 0 END) AS dias_1_30,
    SUM(CASE WHEN fn_fecha_hoy() - fecha_vencimiento BETWEEN 31 AND 60
             THEN saldo_pendiente ELSE 0 END) AS dias_31_60,
    SUM(CASE WHEN fn_fecha_hoy() - fecha_vencimiento BETWEEN 61 AND 90
             THEN saldo_pendiente ELSE 0 END) AS dias_61_90,
    SUM(CASE WHEN fn_fecha_hoy() - fecha_vencimiento > 90
             THEN saldo_pendiente ELSE 0 END) AS mas_90_dias
FROM vw_saldo_letras
WHERE estado IN ('vigente', 'protestada')
  AND saldo_pendiente > 0
  AND fecha_vencimiento < fn_fecha_hoy()
GROUP BY id_cliente, cliente;

-- Vista 4. Ranking de morosidad
CREATE VIEW vw_ranking_morosidad AS
SELECT
    id_cliente,
    cliente,
    total_moroso,
    DENSE_RANK() OVER (ORDER BY total_moroso DESC) AS posicion
FROM vw_aging_cartera
WHERE total_moroso > 0;

-- Vista 5. Cronograma de letras pendientes
CREATE VIEW vw_cronograma_letras AS
SELECT
    id_letra,
    numero_letra,
    id_cliente,
    cliente,
    monto_original,
    total_pagado,
    saldo_pendiente,
    fecha_vencimiento,
    CASE
        WHEN fecha_vencimiento < fn_fecha_hoy() THEN 'VENCIDA'
        WHEN fecha_vencimiento = fn_fecha_hoy() THEN 'VENCE HOY'
        ELSE 'PENDIENTE'
    END AS situacion,
    fecha_vencimiento - fn_fecha_hoy() AS dias_hasta_vencimiento,
    estado
FROM vw_saldo_letras
WHERE estado IN ('vigente', 'protestada')
  AND saldo_pendiente > 0;

-- Vista 6. Cronograma de vencimientos de cada canje (letra 1, 2, 3...)
CREATE VIEW vw_cronograma_canje AS
SELECT
    ca.id_canje,
    ca.id_cliente,
    c.nombre_razon_social AS cliente,
    ROW_NUMBER() OVER (PARTITION BY ca.id_canje
                       ORDER BY l.fecha_vencimiento, l.id_letra) AS nro_letra,
    l.id_letra,
    l.numero_letra,
    l.monto,
    l.fecha_emision,
    l.fecha_vencimiento,
    l.estado
FROM canje ca
JOIN cliente c ON c.id_cliente = ca.id_cliente
JOIN (
    SELECT DISTINCT dc.id_canje, d.id_letra
    FROM distribucion_canje d
    JOIN detalle_canje dc ON dc.id_detalle_canje = d.id_detalle_canje
) x ON x.id_canje = ca.id_canje
JOIN letra l ON l.id_letra = x.id_letra
WHERE ca.estado = 'confirmado';

-- Vista 7. Cobranza del periodo
CREATE VIEW vw_cobranza_periodo AS
SELECT
    p.id_pago,
    p.fecha_pago,
    p.id_cliente,
    c.nombre_razon_social AS cliente,
    mp.nombre AS medio_pago,
    p.monto_total,
    p.numero_operacion
FROM pago p
JOIN cliente c ON c.id_cliente = p.id_cliente
JOIN medio_pago mp ON mp.id_medio_pago = p.id_medio_pago
WHERE p.estado = 'confirmado';

-- Vista 8. Historial de estados de cada letra (linea de tiempo del ciclo)
CREATE VIEW vw_historial_letra AS
SELECT
    h.id_historial,
    h.id_letra,
    l.numero_letra,
    h.fecha_cambio,
    h.estado_anterior,
    h.estado_nuevo,
    u.nombre_usuario AS usuario,
    h.motivo
FROM historial_estado_letra h
JOIN letra l ON l.id_letra = h.id_letra
JOIN usuario u ON u.id_usuario = h.id_usuario;

-- Vista 9. Genealogia de renovaciones (letra anterior -> letra nueva)
CREATE VIEW vw_genealogia_renovaciones AS
SELECT
    r.id_renovacion,
    r.fecha_renovacion,
    r.motivo,
    la.id_cliente,
    c.nombre_razon_social AS cliente,
    la.id_letra AS id_letra_anterior,
    la.numero_letra AS letra_anterior,
    la.fecha_vencimiento AS vencimiento_anterior,
    ln.id_letra AS id_letra_nueva,
    ln.numero_letra AS letra_nueva,
    ln.fecha_vencimiento AS vencimiento_nuevo,
    dr.monto_transferido
FROM detalle_renovacion dr
JOIN renovacion r ON r.id_renovacion = dr.id_renovacion
JOIN letra la ON la.id_letra = dr.id_letra_anterior
JOIN letra ln ON ln.id_letra = dr.id_letra_nueva
JOIN cliente c ON c.id_cliente = la.id_cliente
WHERE r.estado = 'confirmada';

-- =====================================================================
-- 13. DATOS INICIALES
-- =====================================================================
INSERT INTO rol (nombre, descripcion)
VALUES
('Administrador', 'Acceso completo al sistema'),
('Cobrador',      'Registro de pagos y seguimiento de cobranzas'),
('Supervisor',    'Supervision de operaciones y reportes');

INSERT INTO medio_pago (nombre, requiere_numero_operacion)
VALUES
('Efectivo',      FALSE),
('Transferencia', TRUE),
('Deposito',      TRUE),
('Yape',          TRUE),
('Plin',          TRUE),
('Tarjeta',       TRUE);

-- El primer administrador se crea desde Flask con hash Argon2 o bcrypt.
-- No se insertan contrasenas en este script.
