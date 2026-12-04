-- Datos de prueba parecidos a los reales (dic-2026): 1 ticket con 29 productos, 17 movimientos pagados y 6 pendientes.
INSERT INTO f_tickets (fecha, establecimiento) VALUES ('2026-12-02','Changomas');
INSERT INTO f_tickets_detalle (id_ticket, producto, precio_unitario, cantidad, id_categoria)
SELECT 1, 'Producto '||g, 1000+g, 1+(g%3), 1+(g%60) FROM generate_series(1,29) g;
INSERT INTO f_movimientos (fecha,id_tipo_movimiento,id_descripcion_movimiento,saldo_ars,saldo_usd,id_estado_movimiento,extra,id_ticket,fecha_vencimiento)
SELECT ('2026-12-01'::date + (g%4)), 3, 1+(g%30), -(1000*g), 0, 3, 'mov '||g, NULL, NULL FROM generate_series(1,15) g;
INSERT INTO f_movimientos (fecha,id_tipo_movimiento,id_descripcion_movimiento,saldo_ars,saldo_usd,id_estado_movimiento,extra,id_ticket,fecha_vencimiento)
VALUES ('2026-12-02',3,2,-45000,0,3,'Changomas',1,NULL), ('2026-12-01',2,31,900000,0,3,NULL,NULL,NULL);
INSERT INTO f_movimientos (fecha,id_tipo_movimiento,id_descripcion_movimiento,saldo_ars,saldo_usd,id_estado_movimiento,extra,id_ticket,fecha_vencimiento)
SELECT ('2026-12-10'::date + g), 3, 24+g, -(5000*g), 0, 2, NULL, NULL, ('2026-12-10'::date + g) FROM generate_series(1,6) g;
