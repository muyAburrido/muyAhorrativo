-- =====================================================================
-- Paso previo a usar la app: políticas de seguridad + categorías iniciales
-- Ejecutar UNA vez en el SQL Editor de Supabase.
-- =====================================================================

BEGIN;

-- 1) Políticas RLS: solo usuarios con sesión iniciada pueden leer y escribir.
--    (Sin sesión, la API pública sigue bloqueada.)
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['d_tipo_mov','d_estado_mov','d_descripcion_mov',
                           'd_categoria','f_tickets','f_tickets_detalle','f_movimientos']
  LOOP
    EXECUTE format('ALTER TABLE %I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('DROP POLICY IF EXISTS acceso_autenticado ON %I', t);
    EXECUTE format('CREATE POLICY acceso_autenticado ON %I FOR ALL TO authenticated USING (true) WITH CHECK (true)', t);
  END LOOP;
END $$;

-- 2) Categorías de productos (tomadas de tu hoja "Detalles", con "Gaseosa" unificada en "Gaseosas").
--    Opcional: podés borrar este bloque y crear las categorías desde la app.
INSERT INTO d_categoria (categoria_principal, categoria_secundaria) VALUES
    ('Aderezos', 'Ketchup'),
    ('Aderezos', 'Mayoliva'),
    ('Alimentos', 'Aceite'),
    ('Alimentos', 'Arroz'),
    ('Alimentos', 'Atun'),
    ('Alimentos', 'Cacao'),
    ('Alimentos', 'Carnes'),
    ('Alimentos', 'Crema'),
    ('Alimentos', 'DDL'),
    ('Alimentos', 'Enlatados'),
    ('Alimentos', 'Escencias'),
    ('Alimentos', 'Flan'),
    ('Alimentos', 'Galletas'),
    ('Alimentos', 'Hamburguesas'),
    ('Alimentos', 'Harina'),
    ('Alimentos', 'Leche'),
    ('Alimentos', 'Manteca'),
    ('Alimentos', 'Panificados'),
    ('Alimentos', 'Pascualina'),
    ('Alimentos', 'Pastas'),
    ('Alimentos', 'Pate'),
    ('Alimentos', 'Picadillo'),
    ('Alimentos', 'Polvo Hornear'),
    ('Alimentos', 'Pure de tomate'),
    ('Alimentos', 'Quesos'),
    ('Alimentos', 'Sal'),
    ('Alimentos', 'Salchichas'),
    ('Alimentos', 'Salsas'),
    ('Alimentos', 'Snacks'),
    ('Alimentos', 'Tapa Empanadas'),
    ('Alimentos', 'Vegetarianos'),
    ('Alimentos', 'Yerba'),
    ('Alimentos', 'Yogurt'),
    ('Bebidas', 'Cerveza'),
    ('Bebidas', 'Energetica'),
    ('Bebidas', 'Fernet'),
    ('Bebidas', 'Gaseosas'),
    ('Bebidas', 'Jugo'),
    ('Bebidas', 'Terma'),
    ('Higiene', 'Acondicionador'),
    ('Higiene', 'Afeitado'),
    ('Higiene', 'Desodorante'),
    ('Higiene', 'Jabon'),
    ('Higiene', 'Papel Higienico'),
    ('Higiene', 'Rollo Cocina'),
    ('Higiene', 'Shampu'),
    ('Libreria', 'Post-it'),
    ('Limpieza', 'Antigrasa'),
    ('Limpieza', 'Bolsas'),
    ('Limpieza', 'Canasta baño'),
    ('Limpieza', 'Detergente'),
    ('Limpieza', 'Esponja metalica'),
    ('Limpieza', 'Inodoro'),
    ('Limpieza', 'Lavandina'),
    ('Limpieza', 'Suavizante'),
    ('Limpieza', 'Trapos'),
    ('Snacks', '3D'),
    ('Snacks', 'Chocolates'),
    ('Snacks', 'Esponja metalica'),
    ('Snacks', 'Gomitas'),
    ('Snacks', 'Papas fritas'),
    ('Snacks', 'Takis'),
    ('Snacks', 'Twistos')
ON CONFLICT (categoria_principal, categoria_secundaria) DO NOTHING;

COMMIT;
