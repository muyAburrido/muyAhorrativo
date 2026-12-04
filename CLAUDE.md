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
- **Seguridad**: Row Level Security activado en todas las tablas, con una política `acceso_autenticado` (`FOR ALL TO authenticated`). La app tiene pantalla de login con email y contraseña de Supabase Auth. El registro de usuarios nuevos debe estar desactivado en Supabase (el repositorio de GitHub es público y contiene la URL y la clave publishable).
- **Publicación**: hosting estático gratuito (Netlify Drop, Cloudflare Pages o GitHub Pages). No hay modo sin conexión todavía.
- Los datos se leen y escriben con `db.from(tabla)...` directamente desde el navegador. Lo que tiene que ser atómico va por funciones de la base llamadas con `db.rpc(...)`: `cerrar_mes` y `guardar_ticket` (script 07).

## Archivos del proyecto

| Archivo | Para qué sirve |
|---|---|
| `index.html` | La aplicación completa |
| `manifest.webmanifest` | Nombre e íconos para agregarla a la pantalla de inicio |
| `icon-192.png`, `icon-512.png`, `icon-maskable-512.png`, `apple-touch-icon.png`, `favicon-64.png` | Íconos "MA" con el estilo del logo |
| `scripts/01_crear_esquema.sql` | Crea las 7 tablas, índices y los datos iniciales de las dimensiones |
| `scripts/02_migrar_excel.py` | Migra el histórico del Excel (`py 02_migrar_excel.py --dry-run` para probar sin tocar la base). Hoy el usuario **no** quiere cargar el histórico |
| `scripts/03_politicas_y_categorias.sql` | Políticas RLS y 63 categorías de productos iniciales |
| `scripts/04_cambios_version2.sql` | Agrega `es_fijo` a `d_descripcion_mov` |
| `scripts/05_fecha_vencimiento.sql` | Agrega `fecha_vencimiento` a `f_movimientos` |
| `scripts/06_cierre_de_mes.sql` | Crea la tabla `f_periodos` para los meses cerrados |
| `scripts/07_periodos_y_ticket_atomico.sql` | `f_periodos` pasa a registrar meses iniciados (abiertos/cerrados), triggers que imponen el cierre en la base y funciones `cerrar_mes` y `guardar_ticket` |
| `pruebas/` | Banco de pruebas de punta a punta contra PostgreSQL local (ver "Cómo probar") |

Los scripts deben ejecutarse en orden 01 a 07. Si se agregan cambios de esquema, seguir la numeración (08, 09...). En la base real del usuario ya están aplicados del 01 al 06 (verificado el 2026-12-04, con 23 movimientos de diciembre 2026, 1 ticket y 29 productos); el 07 se entregó ese día.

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
- `f_periodos(periodo DATE PRIMARY KEY, iniciado_el TIMESTAMPTZ, cerrado_el TIMESTAMPTZ NULL)`: cada fila es un mes **iniciado** (siempre día 1). `cerrado_el` vacío = abierto, con dato = cerrado. Iniciar es insertar, cerrar es `cerrar_mes()`, reabrir es poner `cerrado_el` en NULL y descartar un mes vacío es borrar la fila. (Hasta el script 06 cada fila era un mes cerrado.)

**Lógica en la base (script 07)**:
- Trigger `tr_periodos_reglas` en `f_periodos`: máximo 2 meses abiertos; se inicia solo el mes siguiente al último; se cierra solo el abierto más viejo; se reabre solo el último cerrado y si hay menos de 2 abiertos; solo se descarta (DELETE) el último mes, abierto y sin movimientos no pendientes; un mes cerrado no se borra.
- Trigger `tr_movimientos_periodo` en `f_movimientos`: un movimiento que no es "Pendiente de pago" solo puede quedar en un mes abierto, y los de un mes cerrado no se modifican ni borran. Los pendientes no tienen restricción. Cambiar solo `id_ticket` siempre se permite (para que borrar un ticket no falle). Excepción: editar sin cambiar de mes un movimiento de un mes que nunca se inició.
- `cerrar_mes(p_periodo date)`: cierra y, si no queda ningún mes abierto, inicia el siguiente. Devuelve el mes en curso.
- `guardar_ticket(p_ticket jsonb, p_lineas jsonb, p_mov jsonb)`: ticket + productos + movimiento en una sola transacción. Sin `id_ticket` crea, con `id_ticket` actualiza; `p_lineas` NULL no toca productos y un array los reemplaza; `p_mov` con `id_movimiento` actualiza ese movimiento, sin él lo crea, y siempre queda vinculado. Devuelve el `id_ticket`.
- Las funciones solo las ejecuta `authenticated` (se revocó a `PUBLIC` y `anon`). Los errores de los triggers llegan a la app como `error.message` en español.

## Reglas de negocio (importantes)

### Flujo de tickets
1. El usuario compra en el supermercado y carga en el Diario un movimiento tipo "Compra" (descripción Consumibles hogar) con el monto pagado.
2. Al cargarlo elige "+ Nuevo ticket", y la app crea el ticket con el siguiente número consecutivo y lo vincula al movimiento, todo con `guardar_ticket` (si falla, no queda ticket huérfano). Desde la pestaña Tickets, ticket + productos + "monto pagado" también se guardan de una sola vez. Si una transacción falla, el número de ticket puede saltearse (las identidades de PostgreSQL no retroceden).
3. Más tarde, en la pestaña Tickets, entra al ticket y carga los productos (los que figuran sin detalle aparecen como "detalle pendiente").
4. El total de los productos suele ser mayor a lo pagado (~30% en Changomas, por descuentos). Se muestran ambos valores y no se intenta forzar que coincidan.

### Pendientes y fechas
- Un movimiento con estado "Pendiente de pago" **no aparece en el Diario ni en el Resumen**. Vive solo en la pestaña Pendientes.
- Su `fecha` es en realidad el **vencimiento**, y se copia también en `fecha_vencimiento`.
- Al marcarlo "Pagado" se pide la **fecha de pago**: `fecha` pasa a ser la fecha de pago, `fecha_vencimiento` conserva el vencimiento original y el movimiento pasa al Diario.
- Pendientes muestra solo los del período elegido (por mes de vencimiento) y avisa si hay en otros períodos.
- Los vencidos se resaltan en rojo.

### Períodos y cierre de mes
- Hay un selector único `AAAA-MM` (con buscador) arriba a la izquierda en PC y en el encabezado en celular, más flechas ‹ ›. Ofrece los meses iniciados (los cerrados dicen "(cerrado)") y los meses con datos hasta el último iniciado. **La última opción siempre es "+ Iniciar mes nuevo (AAAA-MM)"** (valor `__nuevo`); el usuario llama "pestañas" a los meses, como las hojas del Excel.
- Estado en la app: `S.abiertos` (array ordenado) y `S.cerrados` (Set), cargados por `cargarPeriodos()`. `actual()` es el abierto más viejo; `proximo()` el mes siguiente al último iniciado. Si no queda ningún mes abierto, al arrancar se inicia `proximo()` (o el mes de hoy si la tabla está vacía).
- **No puede haber más de 2 meses abiertos.** `iniciarMes()` (opción del selector o flecha › en el último mes) muestra un diálogo de confirmación; con 2 abiertos abre "Cerrá X primero" (`pedirCierrePrevio`).
- `asegurarPeriodo(fecha)` se llama antes de guardar un movimiento no pendiente, al pagar un pendiente y al guardar un ticket con monto pagado: si el mes es el próximo y hay lugar, ofrece iniciarlo y sigue; si está cerrado, avisa; si queda fuera, pide cerrar el mes en curso.
- Un pendiente con vencimiento en cualquier mes (incluso no iniciado o cerrado) sí se puede cargar.
- Solo el mes en curso (`actual()`) se puede cerrar ("Cerrar mes" en el Resumen, vía `cerrar_mes`). Al cerrar, la app pasa al otro mes abierto o al que se inicia automáticamente. Se eliminó la función "Copiar del mes anterior".
- Un mes cerrado es de solo lectura. Se reabre solo el último cerrado y solo si hay menos de 2 abiertos; si no, el Resumen explica que hay que descartar el mes más nuevo si está vacío.
- "Descartar mes" aparece en el Resumen del último mes iniciado cuando hay 2 abiertos y no tiene movimientos (no pendientes).
- **La base impone las mismas reglas** (script 07), así que no se pueden saltear usando la API directamente.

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
- **Listas**: alta, renombrado y borrado de descripciones y categorías, renombrado de grupos de categorías, casilla "Fija" y descargas de respaldo (JSON completo, que incluye `f_periodos`, y dos CSV). Lo ya usado no se puede borrar (error 23503), solo renombrar.
- **Respaldo**: aviso en el Diario si pasaron más de 30 días del último respaldo (se guarda la fecha en `localStorage`).
- **Selectores con búsqueda**: los `<select>` se reemplazan por un botón y un diálogo con buscador (sin distinguir mayúsculas ni tildes) mediante `enhance()`.

## Estructura de `index.html`

Secciones del script, por orden:
1. Configuración de Supabase y helpers (`$`, `esc`, `fmt`, `ars`, `usd`, `hoy`, `dd`, `dsem`, `mesTxt`, `shiftMes`, `rangoDe`).
2. Estado global `S` (tipos, estados, descs, cats, tickets, movs, tab, mes, cerrados, meses, pends, pendAll...).
3. Sesión y arranque (`arrancar`, carga de dimensiones y de períodos cerrados).
4. `render()` despacha según la pestaña: `res` (Resumen), `mov` (Diario), `pend`, `tk`, `cfg`. Cada una tiene su `vXxx()`.
5. Movimientos (`abrirMov`, `guardarMov`, `ajustarFecha`).
6. Períodos y cierre (`cargarPeriodos`, `mesesDisp`, `cargarMeses`, `sincPeriodo`, `dlgPeriodo`, `iniciarMes`, `asegurarPeriodo`, `pedirCierrePrevio`, `abrirCierre`, `reabrir`, `descartarMes`).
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

Desde el script 07 las pruebas corren contra un **PostgreSQL local real** (en el entorno de Claude, Linux con PostgreSQL 16 instalado), así que los triggers y funciones se ejercitan de verdad:

- `bash pruebas/preparar_base.sh`: levanta PostgreSQL en `/var/tmp/ma-pg` (puerto 54329; no usar `/tmp/claude-*`, que el entorno deja sin permisos para el usuario `postgres`), crea los roles `anon` y `authenticated` y la base plantilla `ma_base` con los scripts 01 a 06 más `pruebas/datos_prueba.sql`.
- `cd pruebas && npm i && node e2e.js`: abre la app en Chromium (Playwright ya instalado) y responde los pedidos de supabase-js con `pruebas/fakerest.js`, un mini PostgREST que traduce `select` (con recursos embebidos), filtros, `order`, `range`, `insert`, `update`, `delete`, `count`, `single` y `rpc` a SQL, ejecutando como rol `authenticated` (RLS y permisos reales). La prueba copia `ma_base`, ejecuta el 07 y recorre los flujos de períodos, tickets y pagos (unas 40 verificaciones). Las capturas quedan en el directorio temporal del sistema (`SHOTS` para cambiarlo).
- Las fechas de prueba están fijas en dic-2026 a mar-2027; si se corre mucho más adelante, puede hacer falta fijar `Date` con `addInitScript`.

Esto no reemplaza la prueba del usuario contra Supabase real (Auth, PostgREST y el SQL Editor pueden diferir en detalles).

Comprobación mínima de sintaxis tras cada cambio: extraer el `<script>` y correr `node --check`.

## Datos de origen (Excel)

`Movimientos 2026.xlsx` tiene: `Anual 26` (~682 movimientos), `Detalles` (255 líneas de ticket en 14 tickets), `Reservas` (52 filas), `Nafta` (5 cargas), `01 - ITEMS` (listas) y `Analítica` (fórmulas y gráficos). El usuario no quiere migrar el histórico por ahora. Si lo hace, `02_migrar_excel.py` ya normaliza "Servicio - LUZ" a "Servicios - LUZ" y "Gaseosa" a "Gaseosas", y verifica cantidades y sumas al final dentro de una transacción.

## Pendientes y posibles mejoras

1. **Modo sin conexión (PWA)**: service worker y cola de movimientos para cargar sin señal (por ejemplo en el supermercado).
2. **Hojas Reservas y Nafta**: sin tabla ni pestaña todavía.
3. ~~Reforzar el cierre de mes en la base~~ y ~~guardar ticket + productos + movimiento de forma atómica~~: hechos en el script 07.
4. El formulario de movimiento solo lista los últimos 60 tickets: al editar un movimiento vinculado a un ticket más viejo, el selector queda en "Sin ticket" y al guardar se pierde el vínculo.
5. Filtros y búsqueda en el Diario, gráfico de evolución mensual y presupuestos por categoría.
6. Posible reorganización del archivo en módulos si sigue creciendo.

## Cuidados al modificar

- No reintroducir el botón "Copiar del mes anterior" ni el modo "Todos los períodos" de Pendientes: se eliminaron a pedido.
- El Diario y el Resumen excluyen los pendientes con `.neq('id_estado_movimiento', idPend())`; mantenerlo.
- No cambiar los nombres de los tipos ("Débito", "Crédito") ni de los estados ("Pagado", "Pendiente de pago", "N/A"): la lógica de signos y de pendientes depende del texto exacto.
- Los números pasan por `parseFloat` y `NUMERIC` en la base; evitar sumas de decimales en el cliente cuando se pueda hacer en SQL.
- Las reglas de períodos viven en dos lugares: la app (`asegurarPeriodo`, `iniciarMes`, etc.) y los triggers del script 07. Si se cambian, cambiar ambos (los triggers con un script nuevo numerado).
- Si falta el script 07, `cargarPeriodos` deja la app bloqueada (`S.bloqueo`): con el esquema viejo, insertar en `f_periodos` crearía un mes cerrado.
- El usuario usa Windows. Los comandos para él van en PowerShell con `py`.
