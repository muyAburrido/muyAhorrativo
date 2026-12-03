-- =====================================================================
-- Fecha de vencimiento en los movimientos (ejecutar UNA vez en el SQL Editor)
--
-- fecha              -> fecha en que el movimiento cuenta en el Diario
--                       (para un pago realizado: la fecha de pago)
-- fecha_vencimiento  -> fecha límite de pago, que se conserva aparte
-- =====================================================================

ALTER TABLE f_movimientos
    ADD COLUMN IF NOT EXISTS fecha_vencimiento DATE;

-- Los pendientes que ya cargaste: su fecha actual pasa a ser el vencimiento
UPDATE f_movimientos
   SET fecha_vencimiento = fecha
 WHERE fecha_vencimiento IS NULL
   AND id_estado_movimiento = (SELECT id_estado_movimiento
                                 FROM d_estado_mov
                                WHERE descripcion = 'Pendiente de pago');
