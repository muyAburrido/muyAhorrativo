# Muy Ahorrativo: contexto del proyecto

Aplicación web personal para llevar los gastos e ingresos diarios, que reemplaza a la planilla `Movimientos 2026.xlsx`. La usa una sola persona (el dueño), desde celular y PC, en Argentina (pesos ARS y dólares USD, idioma español rioplatense).

Este archivo es el contexto para trabajar en el proyecto con Claude Code. Conviene guardarlo como `CLAUDE.md` en la raíz de la carpeta del proyecto.

## Cómo conviene trabajar con el usuario

- Responder en español rioplatense (voseo: "elegí", "tocá", "ejecutá").
- No dar por probado algo que no se probó contra Supabase real. Todas las pruebas hechas hasta ahora usaron una base simulada en memoria, así que la primera prueba real del usuario es la verificación definitiva.
- Cada vez que se cambia el esquema de la base, entregar un archivo `.sql` numerado y decirle al usuario que lo ejecute en el SQL Editor de Supabase antes de usar la versión nueva de `index.html`.
- Explicar los cambios con lenguaje simple y avisar de efectos colaterales (por ejemplo, qué pasa con los datos ya cargados).
- El usuario pide cambios de a poco y los prueba cargando datos reales. Si un pedido es ambiguo, tomar la lectura más razonable y decir cuál se tomó.

## Stack y arquitectura

- **Un solo archivo**: `index.html` (HTML, CSS y JS juntos, unas 960 líneas). No hay bundler, framework ni backend propio.
- **Base de datos**: PostgreSQL en Supabase, plan gratuito. Proyecto `muyAhorrativo`.
- **Cliente**: `@supabase/supabase-js` 2.45.4 desde jsDelivr. Al inicio del script hay dos constantes que el usuario completa a mano: `SUPABASE_URL` y `SUPABASE_KEY` (clave `anon` o `publishable`, nunca `service_role`).
- **Seguridad**: Row Level Security activado en todas las tablas, con una política `acceso_autenticado` (`FOR ALL TO authenticated`). La app tiene pantalla de login con email y contraseña de Supabase Auth. El registro de usuarios nuevos debe estar desactivado en Supabase.
- **Publicación**: hosting estático gratuito (Netlify Drop, Cloudflare Pages o GitHub Pages). No hay modo sin conexión todavía.
- Los datos se leen y escriben con `db.from(tabla)...` directamente desde el navegador.

## Archivos del proyecto

| Archivo | Para qué sirve |
|---|---|
| `index.html` | La aplicación completa |
| `manifest.webmanifest` | Nombre e íconos para agregarla a la pantalla de inicio |
| `icon-192.png`, `icon-512.png`, `icon-maskable-512.png`, `apple-touch-icon.png`, `favicon-64.png` | Íconos "MA" con el estilo del logo |
| `01_crear_esquema.sql` | Crea las 7 tablas, índices y los datos iniciales de las dimensiones |
| `02_migrar_excel.py` | Migra el histórico del Excel (`py 02_migrar_excel.py --dry-run` para probar sin tocar la base). Hoy el usuario **no** quiere cargar el histórico |
| `03_politicas_y_categorias.sql` | Políticas RLS y 63 categorías de productos iniciales |
| `04_cambios_version2.sql` | Agrega `es_fijo` a `d_descripcion_mov` |
| `05_fecha_vencimiento.sql` | Agrega `fecha_vencimiento` a `f_movimientos` |
| `06_cierre_de_mes.sql` | Crea la tabla `f_periodos` para los meses cerrados |

Los scripts deben ejecutarse en orden 01 a 06. Si se agregan cambios de esquema, seguir la numeración (07, 08...).

## Modelo de datos

Convención: nombres en minúsculas y `snake_case`, sin tildes. Prefijo `d_` para dimensiones y `f_` para hechos. Las claves son `INT GENERATED ALWAYS AS IDENTITY`.

**Dimensiones** (todas con `descripcion` única):
- `d_tipo_mov(id_tipo_movimiento, descripcion)`: Cambio Moneda, Crédito, Débito, N/A.
- `d_estado_mov(id_estado_movimiento, descripcion)`: Pagado, Pendiente de pago, N/A.
- `d_descripcion_mov(id_descripcion_movimiento, descripcion, es_fijo BOOLEAN)`: 33 valores iniciales (Alquiler, Garage, Nafta, Servicios - LUZ, Tarjeta Visa, Sueldo Helios, etc.). `es_fijo` marca las que se repiten todos los meses.
- `d_categoria(id_categoria, categoria_principal, categoria_secundaria)`: categorías de productos de tickets. Única por el par.

**Hechos**:
- `f_movimientos(id_movimiento, fecha, id_tipo_movimiento, id_descripcion_movimiento, saldo_ars NUMERIC(14,2), saldo_usd NUMERIC(14,2), id_estado_movimiento, extra VARCHAR(255), id_ticket, fecha_vencimiento DATE)`.
  - Los débitos se guardan en negativo y los créditos en positivo. En Cambio Moneda el usuario ingresa los signos a mano.
  - `id_ticket` es opcional y apunta a `f_tickets` (`ON DELETE SET NULL`).
- `f_tickets(id_ticket, fecha, establecimiento)`: una fila por compra.
- `f_tickets_detalle(id_ticket_detalle, id_ticket, producto, precio_unitario NUMERIC(14,4), cantidad INT, precio_total GENERATED ... STORED, id_categoria)`: una fila por producto. `ON DELETE CASCADE` desde el ticket. `precio_total` es columna calculada, no se escribe.
- `f_periodos(periodo DATE PRIMARY KEY, cerrado_el)`: cada fila es un mes cerrado (siempre día 1). Cerrar es insertar la fila, reabrir es borrarla.

## Reglas de negocio (importantes)

### Flujo de tickets
1. El usuario compra en el supermercado y carga en el Diario un movimiento tipo "Compra" (descripción Consumibles hogar) con el monto pagado.
2. Al cargarlo elige "+ Nuevo ticket", y la app crea el ticket con el siguiente número consecutivo y lo vincula al movimiento.
3. Más tarde, en la pestaña Tickets, entra al ticket y carga los productos (los que figuran sin detalle aparecen como "detalle pendiente").
4. El total de los productos suele ser mayor a lo pagado (~30% en Changomas, por descuentos). Se muestran ambos valores y no se intenta forzar que coincidan.

### Pendientes y fechas
- Un movimiento con estado "Pendiente de pago" **no aparece en el Diario ni en el Resumen**. Vive solo en la pestaña Pendientes.
- Su `fecha` es en realidad el **vencimiento**, y se copia también en `fecha_vencimiento`.
- Al marcarlo "Pagado" se pide la **fecha de pago**: `fecha` pasa a ser la fecha de pago, `fecha_vencimiento` conserva el vencimiento original y el movimiento pasa al Diario.
- Pendientes muestra solo los del período elegido (por mes de vencimiento) y avisa si hay en otros períodos.
- Los vencidos se resaltan en rojo.

### Períodos y cierre de mes
- Hay un selector único `AAAA-MM` (con buscador) arriba a la izquierda en PC y en el encabezado en celular, más flechas ‹ ›. Solo ofrece meses con datos más el período en curso.
- `actual()` es el mes siguiente al último cerrado (o el mes de hoy si no hay ninguno cerrado). Solo ese mes se puede cerrar y solo en él aparece el botón "Cerrar mes".
- **No puede haber más de 2 meses sin cerrar**: `limite() = actual() + 1`. Pasar más allá (con la flecha ›, o cargando un movimiento que no sea pendiente con fecha fuera del límite, o pagando con fecha fuera del límite) abre el aviso "Cerrá X primero" con el botón para cerrarlo.
- Un pendiente con vencimiento fuera del límite sí se puede cargar.
- Un mes cerrado es de solo lectura (no se crean, editan ni borran movimientos con fecha en él). Se puede reabrir solo el último cerrado.
- **La protección es solo de la app**: la base no la impone. Podría reforzarse con un trigger.
- Al cerrar, la app pasa al mes siguiente, que arranca sin datos. Se eliminó la función "Copiar del mes anterior".

### Fijos
- En Listas, cada descripción tiene una casilla "Fija".
- En Pendientes, el botón "Cargar fijos" abre una lista de las descripciones fijas de tipo débito con día de vencimiento e importes tomados del último movimiento de cada una (editables). Al confirmar crea pendientes en el período elegido.
- Los fijos que son ingresos (por ejemplo Sueldo Helios) se omiten.

### Resumen (pantalla inicial)
- Tarjeta "Pendientes de pago" (monto, cantidad y vencidos del período) y tarjeta "Vencen hoy" (solo en el mes actual).
- Gastado del mes, ingresos, balance, gastos en USD y desglose por descripción con porcentajes. Solo cuentan los débitos.
- Botón de cierre/reapertura según corresponda.

### Otras funciones
- **Diario**: lista agrupada por día, alta, edición, borrado, "Guardar y cargar otro" y "Duplicar".
- **Tickets**: alta y edición con autocompletado de producto (último precio y categoría), nueva categoría al vuelo, totales con cantidad de productos y unidades.
- **Listas**: alta, renombrado y borrado de descripciones y categorías, renombrado de grupos de categorías, casilla "Fija" y descargas de respaldo (JSON completo y dos CSV). Lo ya usado no se puede borrar (error 23503), solo renombrar.
- **Respaldo**: aviso en el Diario si pasaron más de 30 días del último respaldo (se guarda la fecha en `localStorage`).
- **Selectores con búsqueda**: los `<select>` se reemplazan por un botón y un diálogo con buscador (sin distinguir mayúsculas ni tildes) mediante `enhance()`.

## Estructura de `index.html`

Secciones del script, por orden:
1. Configuración de Supabase y helpers (`$`, `esc`, `fmt`, `ars`, `usd`, `hoy`, `dd`, `dsem`, `mesTxt`, `shiftMes`, `rangoDe`).
2. Estado global `S` (tipos, estados, descs, cats, tickets, movs, tab, mes, cerrados, meses, pends, pendAll...).
3. Sesión y arranque (`arrancar`, carga de dimensiones y de períodos cerrados).
4. `render()` despacha según la pestaña: `res` (Resumen), `mov` (Diario), `pend`, `tk`, `cfg`. Cada una tiene su `vXxx()`.
5. Movimientos (`abrirMov`, `guardarMov`, `ajustarFecha`).
6. Períodos y cierre (`mesesDisp`, `cargarMeses`, `sincPeriodo`, `abrirCierre`, `pedirCierrePrevio`, `fueraLimite`, `reabrir`).
7. Fijos (`abrirFijos`).
8. Tickets (`abrirTk`, `addLn`, `autoProd`, `verTk`).
9. Listas (`vCfg`, `cfgClick`).
10. Selector con búsqueda (`enhance`, `abrirPick`).
11. Respaldo (`respaldo`) y eventos generales (delegación de clics en `#vista`).

Las vistas se arman concatenando strings con template literals y `innerHTML`: **siempre escapar con `esc()` cualquier texto que venga de la base**.

## Diseño

- **Tema único oscuro** tomado del logo: fondo `#121010`, rojo `#c5281d`, amarillo `#f7c343`. Gastos en rojo claro (`--neg`) e ingresos en verde (`--pos`) para no confundirse con el rojo de marca.
- Títulos y montos grandes con tipografía condensada (`Impact` y alternativas).
- El logo (apilado en el login, horizontal en el encabezado) va incrustado como WebP en base64 dentro del HTML. Se obtuvo de la imagen original `muyahorrativo.jfif`.
- **Responsive**: en celular y tablet la navegación va abajo; desde 900 px pasa a barra lateral izquierda. Los formularios son paneles desde abajo en celular. Resumen y Listas se parten en dos columnas en PC. Se verificó sin desborde horizontal a 360, 390, 820 y 1366 px.
- Montos con formato `es-AR` (punto de miles, coma decimal).

## Cómo probar sin Supabase real

Hasta ahora las pruebas se hicieron con Playwright (Chromium) interceptando la librería de Supabase y reemplazándola por un mock en memoria que soporta `select`, `eq`, `neq`, `gte`, `lt`, `in`, `order`, `insert`, `update`, `delete`, `single` y `count`. Para fijar la fecha se sobreescribe `Date` con un `addInitScript`. Conviene mantener ese enfoque para verificar flujos, y recordar que no reemplaza la prueba contra la base real.

Comprobación mínima de sintaxis tras cada cambio: extraer el `<script>` y correr `node --check`.

## Datos de origen (Excel)

`Movimientos 2026.xlsx` tiene: `Anual 26` (~682 movimientos), `Detalles` (255 líneas de ticket en 14 tickets), `Reservas` (52 filas), `Nafta` (5 cargas), `01 - ITEMS` (listas) y `Analítica` (fórmulas y gráficos). El usuario no quiere migrar el histórico por ahora. Si lo hace, `02_migrar_excel.py` ya normaliza "Servicio - LUZ" a "Servicios - LUZ" y "Gaseosa" a "Gaseosas", y verifica cantidades y sumas al final dentro de una transacción.

## Pendientes y posibles mejoras

1. **Modo sin conexión (PWA)**: service worker y cola de movimientos para cargar sin señal (por ejemplo en el supermercado).
2. **Hojas Reservas y Nafta**: sin tabla ni pestaña todavía.
3. **Reforzar el cierre de mes en la base** con un trigger o política RLS, para que no dependa de la app.
4. **Cierre de mes con transacción única** y función en la base para guardar ticket + productos + movimiento de forma atómica (hoy son pasos separados con deshacer manual).
5. Filtros y búsqueda en el Diario, gráfico de evolución mensual y presupuestos por categoría.
6. Posible reorganización del archivo en módulos si sigue creciendo.

## Cuidados al modificar

- No reintroducir el botón "Copiar del mes anterior" ni el modo "Todos los períodos" de Pendientes: se eliminaron a pedido.
- El Diario y el Resumen excluyen los pendientes con `.neq('id_estado_movimiento', idPend())`; mantenerlo.
- No cambiar los nombres de los tipos ("Débito", "Crédito") ni de los estados ("Pagado", "Pendiente de pago", "N/A"): la lógica de signos y de pendientes depende del texto exacto.
- Los números pasan por `parseFloat` y `NUMERIC` en la base; evitar sumas de decimales en el cliente cuando se pueda hacer en SQL.
- El usuario usa Windows. Los comandos para él van en PowerShell con `py`.
