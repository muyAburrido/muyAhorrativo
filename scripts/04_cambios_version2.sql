-- =====================================================================
-- Cambios para la versión 2 de la app (ejecutar UNA vez en el SQL Editor)
-- Agrega a las descripciones la marca "fija" (se repiten todos los meses),
-- que usa el botón "Copiar del mes anterior".
-- =====================================================================

ALTER TABLE d_descripcion_mov
    ADD COLUMN IF NOT EXISTS es_fijo BOOLEAN NOT NULL DEFAULT false;

-- Marcas iniciales sugeridas (podés cambiarlas desde la pestaña Listas)
UPDATE d_descripcion_mov
   SET es_fijo = true
 WHERE descripcion IN ('Alquiler', 'Garage', 'Guitarra - FEDE', 'Ingles - TOMI',
                       'Monotributo ARCA', 'Sueldo Helios', 'Tarjeta Master', 'Tarjeta Visa')
    OR descripcion LIKE 'Mensualidad - %'
    OR descripcion LIKE 'Servicios - %'
    OR descripcion LIKE 'Recarga Celular - %';
