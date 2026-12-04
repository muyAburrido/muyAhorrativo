-- =====================================================================
-- Cierre de mes (ejecutar UNA vez en el SQL Editor de Supabase)
--
-- Cada fila de f_periodos es un mes cerrado (siempre el día 1 del mes).
-- Cerrar un mes = insertar su fila. Reabrirlo = borrarla.
-- =====================================================================

CREATE TABLE IF NOT EXISTS f_periodos (
    periodo     DATE PRIMARY KEY
                CHECK (periodo = date_trunc('month', periodo)::date),
    cerrado_el  TIMESTAMPTZ NOT NULL DEFAULT now()
);

ALTER TABLE f_periodos ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS acceso_autenticado ON f_periodos;
CREATE POLICY acceso_autenticado ON f_periodos
    FOR ALL TO authenticated USING (true) WITH CHECK (true);
