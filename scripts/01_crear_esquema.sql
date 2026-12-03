-- =====================================================================
-- Esquema: Movimientos 2026
-- Motor: PostgreSQL (compatible con Supabase / Neon)
-- Convención: nombres en minúsculas y snake_case (sin comillas ni tildes)
-- =====================================================================

BEGIN;

-- ---------------------------------------------------------------------
-- DIMENSIONES
-- ---------------------------------------------------------------------

CREATE TABLE d_tipo_mov (
    id_tipo_movimiento  INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    descripcion         VARCHAR(50) NOT NULL UNIQUE
);

CREATE TABLE d_estado_mov (
    id_estado_movimiento INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    descripcion          VARCHAR(50) NOT NULL UNIQUE
);

CREATE TABLE d_descripcion_mov (
    id_descripcion_movimiento INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    descripcion               VARCHAR(100) NOT NULL UNIQUE
);

CREATE TABLE d_categoria (
    id_categoria         INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    categoria_principal  VARCHAR(100) NOT NULL,
    categoria_secundaria VARCHAR(100) NOT NULL,
    CONSTRAINT uq_categoria UNIQUE (categoria_principal, categoria_secundaria)
);

-- ---------------------------------------------------------------------
-- HECHOS: TICKETS (cabecera + detalle)
-- ---------------------------------------------------------------------

-- Un registro por ticket / compra
CREATE TABLE f_tickets (
    id_ticket        INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    fecha            DATE         NOT NULL,
    establecimiento  VARCHAR(100) NOT NULL
);

-- Un registro por producto dentro del ticket
CREATE TABLE f_tickets_detalle (
    id_ticket_detalle INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_ticket         INT           NOT NULL
                      REFERENCES f_tickets (id_ticket) ON DELETE CASCADE,
    producto          VARCHAR(150)  NOT NULL,
    precio_unitario   NUMERIC(14,4) NOT NULL CHECK (precio_unitario >= 0),
    cantidad          INT           NOT NULL CHECK (cantidad > 0),
    precio_total      NUMERIC(18,4) GENERATED ALWAYS AS (precio_unitario * cantidad) STORED,
    id_categoria      INT           NOT NULL
                      REFERENCES d_categoria (id_categoria)
);

-- ---------------------------------------------------------------------
-- HECHOS: MOVIMIENTOS
-- ---------------------------------------------------------------------

CREATE TABLE f_movimientos (
    id_movimiento             INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    fecha                     DATE          NOT NULL,
    id_tipo_movimiento        INT           NOT NULL
                              REFERENCES d_tipo_mov (id_tipo_movimiento),
    id_descripcion_movimiento INT           NOT NULL
                              REFERENCES d_descripcion_mov (id_descripcion_movimiento),
    saldo_ars                 NUMERIC(14,2) NOT NULL DEFAULT 0,
    saldo_usd                 NUMERIC(14,2) NOT NULL DEFAULT 0,
    id_estado_movimiento      INT           NOT NULL
                              REFERENCES d_estado_mov (id_estado_movimiento),
    extra                     VARCHAR(255),
    id_ticket                 INT
                              REFERENCES f_tickets (id_ticket) ON DELETE SET NULL
);

-- ---------------------------------------------------------------------
-- ÍNDICES (las FK no se indexan solas en PostgreSQL)
-- ---------------------------------------------------------------------

CREATE INDEX ix_mov_fecha        ON f_movimientos (fecha);
CREATE INDEX ix_mov_tipo         ON f_movimientos (id_tipo_movimiento);
CREATE INDEX ix_mov_descripcion  ON f_movimientos (id_descripcion_movimiento);
CREATE INDEX ix_mov_estado       ON f_movimientos (id_estado_movimiento);
CREATE INDEX ix_mov_ticket       ON f_movimientos (id_ticket) WHERE id_ticket IS NOT NULL;

CREATE INDEX ix_tickets_fecha    ON f_tickets (fecha);
CREATE INDEX ix_det_ticket       ON f_tickets_detalle (id_ticket);
CREATE INDEX ix_det_categoria    ON f_tickets_detalle (id_categoria);

-- ---------------------------------------------------------------------
-- DATOS INICIALES DE LAS DIMENSIONES (tomados de la hoja "01 - ITEMS")
-- ---------------------------------------------------------------------

INSERT INTO d_tipo_mov (descripcion) VALUES
    ('Cambio Moneda'),
    ('Crédito'),
    ('Débito'),
    ('N/A');

INSERT INTO d_estado_mov (descripcion) VALUES
    ('Pagado'),
    ('Pendiente de pago'),
    ('N/A');

INSERT INTO d_descripcion_mov (descripcion) VALUES
    ('Alquiler'),
    ('Consumibles hogar'),
    ('Consumibles mascotas'),
    ('Garage'),
    ('Guitarra - FEDE'),
    ('Ingles - TOMI'),
    ('Mantenimiento auto'),
    ('Matenimiento hogar'),
    ('Mensualidad - FEDE'),
    ('Mensualidad - TOMI'),
    ('Mensualidad - VICKY'),
    ('Monotributo ARCA'),
    ('N/A'),
    ('Nafta'),
    ('Otros'),
    ('Recarga Celular - FEDE'),
    ('Recarga Celular - TOMI'),
    ('Recarga Celular - VICKY'),
    ('Recarga Celular - GERAL'),
    ('Regalos'),
    ('Reservas / Inversiones'),
    ('Salidas / Delivery'),
    ('Salud humana'),
    ('Salud mascotas'),
    ('Servicios - LUZ'),
    ('Servicios - LUZ MA'),
    ('Servicios - AGUA'),
    ('Servicios - AGUA MA'),
    ('Servicios - GAS'),
    ('Servicios - GAS MA'),
    ('Sueldo Helios'),
    ('Tarjeta Master'),
    ('Tarjeta Visa');

COMMIT;
