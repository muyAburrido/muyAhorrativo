-- =====================================================================
-- 07: Cierre de mes reforzado en la base + guardado atómico de tickets
-- Ejecutar UNA vez en el SQL Editor de Supabase, ANTES de usar la
-- versión nueva de index.html. No borra ni modifica movimientos.
--
-- 1) f_periodos pasa a registrar los meses INICIADOS:
--      cerrado_el NULL     -> mes abierto
--      cerrado_el con dato -> mes cerrado (las filas que ya tenías)
-- 2) Triggers que hacen cumplir las reglas aunque se use la API directo:
--      - no hay más de 2 meses abiertos;
--      - los meses se inician de a uno y en orden;
--      - solo se cierra el mes en curso (el abierto más viejo);
--      - solo se reabre el último cerrado, y si queda lugar (máx. 2 abiertos);
--      - un movimiento que no es "Pendiente de pago" solo se puede cargar
--        en un mes abierto, y no se puede tocar si su mes está cerrado.
-- 3) Funciones (RPC) que usa la app:
--      cerrar_mes(p_periodo)    cierra y, si no queda ningún mes abierto,
--                               inicia el siguiente, en una sola transacción.
--      guardar_ticket(...)      guarda ticket + productos + movimiento de una
--                               sola vez: si algo falla, no se guarda nada.
-- =====================================================================

BEGIN;

-- ---------------------------------------------------------------------
-- 1) f_periodos: meses iniciados
-- ---------------------------------------------------------------------
ALTER TABLE f_periodos ADD COLUMN IF NOT EXISTS iniciado_el TIMESTAMPTZ NOT NULL DEFAULT now();
ALTER TABLE f_periodos ALTER COLUMN cerrado_el DROP NOT NULL;
ALTER TABLE f_periodos ALTER COLUMN cerrado_el DROP DEFAULT;

-- Inicia (abiertos) los meses que ya tienen movimientos y no están cerrados:
-- desde el mes siguiente al último cerrado (o el primer mes con datos, o el
-- mes de hoy si no hay nada) hasta el último mes con movimientos.
-- Los pendientes no cuentan: su fecha es el vencimiento.
DO $$
DECLARE
  v_pend int := (SELECT id_estado_movimiento FROM d_estado_mov WHERE descripcion = 'Pendiente de pago');
  v_hoy  date := date_trunc('month', (now() AT TIME ZONE 'America/Argentina/Buenos_Aires'))::date;
  v_ult  date := (SELECT max(periodo) FROM f_periodos WHERE cerrado_el IS NOT NULL);
  v_ini  date;
  v_fin  date;
BEGIN
  IF EXISTS (SELECT 1 FROM f_periodos WHERE cerrado_el IS NULL) THEN
    RETURN;  -- el script ya se ejecutó antes
  END IF;
  v_ini := COALESCE((v_ult + interval '1 month')::date,
                    (SELECT date_trunc('month', min(fecha))::date FROM f_movimientos
                      WHERE id_estado_movimiento IS DISTINCT FROM v_pend),
                    v_hoy);
  v_fin := GREATEST(v_ini, (SELECT date_trunc('month', max(fecha))::date FROM f_movimientos
                             WHERE id_estado_movimiento IS DISTINCT FROM v_pend));
  INSERT INTO f_periodos (periodo, cerrado_el)
  SELECT g::date, NULL FROM generate_series(v_ini, v_fin, interval '1 month') g
  ON CONFLICT (periodo) DO NOTHING;
END $$;

-- ---------------------------------------------------------------------
-- 2a) Reglas de f_periodos
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_periodos_reglas() RETURNS trigger
LANGUAGE plpgsql SET search_path = public AS $$
DECLARE
  v_abiertos     int;
  v_max          date;
  v_min_abierto  date;
  v_max_cerrado  date;
  v_pend         int := (SELECT id_estado_movimiento FROM d_estado_mov WHERE descripcion = 'Pendiente de pago');
BEGIN
  SELECT count(*) FILTER (WHERE cerrado_el IS NULL),
         max(periodo),
         min(periodo) FILTER (WHERE cerrado_el IS NULL),
         max(periodo) FILTER (WHERE cerrado_el IS NOT NULL)
    INTO v_abiertos, v_max, v_min_abierto, v_max_cerrado
    FROM f_periodos;

  IF TG_OP = 'INSERT' THEN
    IF NEW.cerrado_el IS NOT NULL THEN
      RAISE EXCEPTION 'Un mes se inicia abierto. Para cerrarlo usá "Cerrar mes".';
    END IF;
    IF v_max IS NOT NULL AND NEW.periodo <> (v_max + interval '1 month')::date THEN
      RAISE EXCEPTION 'El próximo mes que se puede iniciar es %.', to_char(v_max + interval '1 month', 'YYYY-MM');
    END IF;
    IF v_abiertos >= 2 THEN
      RAISE EXCEPTION 'No puede haber más de 2 meses abiertos. Cerrá % primero.', to_char(v_min_abierto, 'YYYY-MM');
    END IF;
    RETURN NEW;

  ELSIF TG_OP = 'UPDATE' THEN
    IF NEW.periodo <> OLD.periodo THEN
      RAISE EXCEPTION 'No se puede cambiar el mes de un período.';
    END IF;
    IF OLD.cerrado_el IS NULL AND NEW.cerrado_el IS NOT NULL THEN          -- cerrar
      IF OLD.periodo <> v_min_abierto THEN
        RAISE EXCEPTION 'Solo se puede cerrar el mes en curso (%).', to_char(v_min_abierto, 'YYYY-MM');
      END IF;
    ELSIF OLD.cerrado_el IS NOT NULL AND NEW.cerrado_el IS NULL THEN       -- reabrir
      IF OLD.periodo <> v_max_cerrado THEN
        RAISE EXCEPTION 'Solo se puede reabrir el último mes cerrado (%).', to_char(v_max_cerrado, 'YYYY-MM');
      END IF;
      IF v_abiertos >= 2 THEN
        RAISE EXCEPTION 'No se puede reabrir %: ya hay 2 meses abiertos.', to_char(OLD.periodo, 'YYYY-MM');
      END IF;
    END IF;
    RETURN NEW;

  ELSE                                                                     -- DELETE = descartar
    IF OLD.cerrado_el IS NOT NULL THEN
      RAISE EXCEPTION 'Un mes cerrado no se puede borrar. Reabrilo desde el Resumen.';
    END IF;
    IF OLD.periodo <> v_max THEN
      RAISE EXCEPTION 'Solo se puede descartar el último mes iniciado (%).', to_char(v_max, 'YYYY-MM');
    END IF;
    IF EXISTS (SELECT 1 FROM f_movimientos
                WHERE fecha >= OLD.periodo AND fecha < (OLD.periodo + interval '1 month')::date
                  AND id_estado_movimiento IS DISTINCT FROM v_pend) THEN
      RAISE EXCEPTION 'No se puede descartar %: ya tiene movimientos.', to_char(OLD.periodo, 'YYYY-MM');
    END IF;
    RETURN OLD;
  END IF;
END $$;

DROP TRIGGER IF EXISTS tr_periodos_reglas ON f_periodos;
CREATE TRIGGER tr_periodos_reglas
  BEFORE INSERT OR UPDATE OR DELETE ON f_periodos
  FOR EACH ROW EXECUTE FUNCTION fn_periodos_reglas();

-- ---------------------------------------------------------------------
-- 2b) Reglas de f_movimientos según el período
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_movimientos_periodo() RETURNS trigger
LANGUAGE plpgsql SET search_path = public AS $$
DECLARE
  v_pend int := (SELECT id_estado_movimiento FROM d_estado_mov WHERE descripcion = 'Pendiente de pago');
BEGIN
  -- Vincular o desvincular un ticket (incluye borrar el ticket) siempre se permite.
  IF TG_OP = 'UPDATE' AND (to_jsonb(NEW) - 'id_ticket') = (to_jsonb(OLD) - 'id_ticket') THEN
    RETURN NEW;
  END IF;

  -- Lo que ya estaba en un mes cerrado no se toca (salvo pendientes).
  IF TG_OP IN ('UPDATE', 'DELETE')
     AND OLD.id_estado_movimiento IS DISTINCT FROM v_pend
     AND EXISTS (SELECT 1 FROM f_periodos
                  WHERE periodo = date_trunc('month', OLD.fecha)::date AND cerrado_el IS NOT NULL) THEN
    RAISE EXCEPTION 'El período % está cerrado: sus movimientos no se pueden modificar ni borrar.', to_char(OLD.fecha, 'YYYY-MM');
  END IF;

  -- Lo que queda guardado (salvo pendientes) tiene que caer en un mes abierto.
  -- Excepción: editar sin cambiar de mes un movimiento viejo de un mes que
  -- nunca se inició (datos anteriores a este script).
  IF TG_OP IN ('INSERT', 'UPDATE')
     AND NEW.id_estado_movimiento IS DISTINCT FROM v_pend
     AND NOT EXISTS (SELECT 1 FROM f_periodos
                      WHERE periodo = date_trunc('month', NEW.fecha)::date AND cerrado_el IS NULL)
     AND NOT (TG_OP = 'UPDATE'
              AND OLD.id_estado_movimiento IS DISTINCT FROM v_pend
              AND date_trunc('month', OLD.fecha) = date_trunc('month', NEW.fecha)
              AND NOT EXISTS (SELECT 1 FROM f_periodos WHERE periodo = date_trunc('month', NEW.fecha)::date))
  THEN
    IF EXISTS (SELECT 1 FROM f_periodos
                WHERE periodo = date_trunc('month', NEW.fecha)::date AND cerrado_el IS NOT NULL) THEN
      RAISE EXCEPTION 'El período % está cerrado: no se pueden cargar movimientos en él.', to_char(NEW.fecha, 'YYYY-MM');
    END IF;
    RAISE EXCEPTION 'El período % no está iniciado. Inicialo desde el selector de meses (máximo 2 meses abiertos).', to_char(NEW.fecha, 'YYYY-MM');
  END IF;

  RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END $$;

DROP TRIGGER IF EXISTS tr_movimientos_periodo ON f_movimientos;
CREATE TRIGGER tr_movimientos_periodo
  BEFORE INSERT OR UPDATE OR DELETE ON f_movimientos
  FOR EACH ROW EXECUTE FUNCTION fn_movimientos_periodo();

-- ---------------------------------------------------------------------
-- 3a) cerrar_mes: cierra y, si no queda ningún mes abierto, inicia el siguiente
--     Devuelve el mes en curso después del cierre.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION cerrar_mes(p_periodo date) RETURNS date
LANGUAGE plpgsql SET search_path = public AS $$
BEGIN
  UPDATE f_periodos SET cerrado_el = now() WHERE periodo = p_periodo AND cerrado_el IS NULL;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'El período % no está abierto.', to_char(p_periodo, 'YYYY-MM');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM f_periodos WHERE cerrado_el IS NULL) THEN
    INSERT INTO f_periodos (periodo) VALUES ((p_periodo + interval '1 month')::date);
  END IF;
  RETURN (SELECT min(periodo) FROM f_periodos WHERE cerrado_el IS NULL);
END $$;

-- ---------------------------------------------------------------------
-- 3b) guardar_ticket: ticket + productos + movimiento en una sola transacción
--   p_ticket  {"id_ticket": null|n, "fecha": "AAAA-MM-DD", "establecimiento": "..."}
--             sin id_ticket = ticket nuevo; con id_ticket = se actualiza.
--   p_lineas  [{"producto","precio_unitario","cantidad","id_categoria"}, ...]
--             NULL = no tocar los productos; un array reemplaza los que había.
--   p_mov     NULL = sin movimiento. Si trae id_movimiento se actualiza ese
--             movimiento; si no, se crea. En ambos casos queda vinculado al ticket.
--   Devuelve el id_ticket.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION guardar_ticket(p_ticket jsonb, p_lineas jsonb DEFAULT NULL, p_mov jsonb DEFAULT NULL)
RETURNS int
LANGUAGE plpgsql SET search_path = public AS $$
DECLARE
  v_id  int := NULLIF(p_ticket->>'id_ticket', '')::int;
  v_est text := btrim(p_ticket->>'establecimiento');
BEGIN
  IF COALESCE(v_est, '') = '' THEN
    RAISE EXCEPTION 'Falta el establecimiento del ticket.';
  END IF;
  IF p_lineas IS NOT NULL AND (jsonb_typeof(p_lineas) <> 'array' OR jsonb_array_length(p_lineas) = 0) THEN
    RAISE EXCEPTION 'El ticket tiene que tener al menos un producto.';
  END IF;

  IF v_id IS NULL THEN
    INSERT INTO f_tickets (fecha, establecimiento)
    VALUES ((p_ticket->>'fecha')::date, v_est)
    RETURNING id_ticket INTO v_id;
  ELSE
    UPDATE f_tickets SET fecha = (p_ticket->>'fecha')::date, establecimiento = v_est WHERE id_ticket = v_id;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'El ticket % no existe.', v_id;
    END IF;
  END IF;

  IF p_lineas IS NOT NULL THEN
    DELETE FROM f_tickets_detalle WHERE id_ticket = v_id;
    INSERT INTO f_tickets_detalle (id_ticket, producto, precio_unitario, cantidad, id_categoria)
    SELECT v_id, btrim(l.producto), l.precio_unitario, l.cantidad, l.id_categoria
      FROM jsonb_to_recordset(p_lineas)
           AS l(producto text, precio_unitario numeric, cantidad int, id_categoria int);
  END IF;

  IF p_mov IS NOT NULL THEN
    IF NULLIF(p_mov->>'id_movimiento', '') IS NULL THEN
      INSERT INTO f_movimientos (fecha, id_tipo_movimiento, id_descripcion_movimiento, saldo_ars, saldo_usd,
                                 id_estado_movimiento, extra, fecha_vencimiento, id_ticket)
      VALUES ((p_mov->>'fecha')::date, (p_mov->>'id_tipo_movimiento')::int, (p_mov->>'id_descripcion_movimiento')::int,
              COALESCE((p_mov->>'saldo_ars')::numeric, 0), COALESCE((p_mov->>'saldo_usd')::numeric, 0),
              (p_mov->>'id_estado_movimiento')::int, NULLIF(p_mov->>'extra', ''),
              (p_mov->>'fecha_vencimiento')::date, v_id);
    ELSE
      UPDATE f_movimientos
         SET fecha = (p_mov->>'fecha')::date,
             id_tipo_movimiento = (p_mov->>'id_tipo_movimiento')::int,
             id_descripcion_movimiento = (p_mov->>'id_descripcion_movimiento')::int,
             saldo_ars = COALESCE((p_mov->>'saldo_ars')::numeric, 0),
             saldo_usd = COALESCE((p_mov->>'saldo_usd')::numeric, 0),
             id_estado_movimiento = (p_mov->>'id_estado_movimiento')::int,
             extra = NULLIF(p_mov->>'extra', ''),
             fecha_vencimiento = (p_mov->>'fecha_vencimiento')::date,
             id_ticket = v_id
       WHERE id_movimiento = (p_mov->>'id_movimiento')::int;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'El movimiento % no existe.', p_mov->>'id_movimiento';
      END IF;
    END IF;
  END IF;

  RETURN v_id;
END $$;

-- Las funciones solo las puede llamar un usuario con sesión iniciada.
REVOKE EXECUTE ON FUNCTION cerrar_mes(date) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION guardar_ticket(jsonb, jsonb, jsonb) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION cerrar_mes(date) TO authenticated;
GRANT  EXECUTE ON FUNCTION guardar_ticket(jsonb, jsonb, jsonb) TO authenticated;

COMMIT;

-- Que la API de Supabase vea las funciones nuevas enseguida.
NOTIFY pgrst, 'reload schema';

-- Resultado: así quedaron tus períodos.
SELECT to_char(periodo, 'YYYY-MM') AS periodo,
       CASE WHEN cerrado_el IS NULL THEN 'Abierto' ELSE 'Cerrado' END AS estado
  FROM f_periodos ORDER BY periodo;
