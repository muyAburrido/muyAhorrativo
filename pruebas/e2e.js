const {chromium} = require('playwright');
const {execSync} = require('child_process');
const fs = require('fs'), path = require('path');
const fakeRest = require('./fakerest');
const APP = path.resolve(__dirname, '..'), PGDIR = process.env.PGDIR || '/var/tmp/ma-pg', S = process.env.SHOTS || require('os').tmpdir();
const PSQL = `psql -h ${PGDIR} -p 54329 -U postgres -v ON_ERROR_STOP=1 -q`;
const CONN = `postgresql://postgres@localhost/e2e?host=${encodeURIComponent(PGDIR)}&port=54329`;
const sql = (s, db = 'e2e') => execSync(`${PSQL} -d ${db} -Atc ${JSON.stringify(s)}`).toString().trim();
function resetDB(con07) {
  sql('DROP DATABASE IF EXISTS e2e WITH (FORCE)', 'postgres'); sql('CREATE DATABASE e2e TEMPLATE ma_base', 'postgres');
  if (con07) execSync(`${PSQL} -d e2e -f ${APP}/scripts/07_periodos_y_ticket_atomico.sql`);
}
let fallas = 0;
const ok = (cond, msg) => { console.log((cond ? '  ✔ ' : '  ✘ ') + msg); if (!cond) fallas++; };

async function abrirApp(browser, rest, viewport = {width: 390, height: 844}) {
  const ctx = await browser.newContext({viewport, deviceScaleFactor: 1});
  await ctx.route('https://cdn.jsdelivr.net/**', r => r.fulfill({contentType: 'application/javascript', body: fs.readFileSync(path.join(__dirname, 'node_modules/@supabase/supabase-js/dist/umd/supabase.js'))}));
  await ctx.route('https://cbopsuvcnivyntyxtpfh.supabase.co/**', rest.handle);
  await ctx.route('http://app.test/**', r => { const f = path.join(APP, new URL(r.request().url()).pathname); fs.existsSync(f) && fs.statSync(f).isFile() ? r.fulfill({path: f}) : r.fulfill({status: 404}); });
  const page = await ctx.newPage();
  page.on('dialog', d => d.accept());
  page.on('pageerror', e => { console.log('  ✘ error JS:', e.message); fallas++; });
  await page.goto('http://app.test/index.html');
  await page.fill('#fLogin [name=email]', 'prueba@example.com'); await page.fill('#fLogin [name=pass]', 'x');
  await page.click('#fLogin button');
  return page;
}
const listo = async page => {
  await page.waitForTimeout(80); await page.waitForLoadState('networkidle');
  await page.waitForFunction(() => { const v = document.querySelector('#vista').textContent; return v && !v.includes('Cargando'); });
  await page.waitForLoadState('networkidle');
};
const toastTxt = async (page, re = /./) => { try { await page.waitForFunction(r => !document.querySelector('#toast').hidden && new RegExp(r).test(document.querySelector('#toast').textContent), re.source, {timeout: 8000}); } catch {} return page.textContent('#toast'); };
async function elegirPeriodo(page, texto) {
  await page.click('.per .pk'); await page.click(`#pkl .po:has-text("${texto}")`);
}
const dlg = page => page.textContent('#dCierre[open] .cu');
const periodos = () => sql("select string_agg(to_char(periodo,'YYYY-MM')||(case when cerrado_el is null then ':A' else ':C' end), ' ' order by periodo) from f_periodos");

(async () => {
  const browser = await chromium.launch();
  const rest = fakeRest(CONN);

  console.log('1) Sin ejecutar el 07');
  resetDB(false);
  let page = await abrirApp(browser, rest);
  await page.waitForFunction(() => document.querySelector('#vista').textContent.includes('07_periodos'));
  ok(true, 'la app avisa que falta ejecutar el script 07');
  await page.click('nav [data-t=mov]');
  ok((await page.textContent('#vista')).includes('07_periodos') && await page.isHidden('#fab'), 'y queda bloqueada aunque se cambie de pestaña');
  await page.context().close(); await rest.pool.end();

  console.log('2) Con el 07: iniciar mes, límite de 2 meses, descartar');
  resetDB(true);
  const rest2 = fakeRest(CONN);
  page = await abrirApp(browser, rest2);
  await listo(page);
  ok(periodos() === '2026-12:A', 'el 07 inició diciembre como abierto: ' + periodos());
  ok(await page.isVisible('#bCerrar'), 'Resumen de diciembre muestra "Cerrar diciembre"');
  const opciones = await page.$$eval('#selP option', os => os.map(o => o.textContent));
  ok(opciones[opciones.length - 1] === '+ Iniciar mes nuevo (2027-01)', 'la última opción del selector es "+ Iniciar mes nuevo": ' + JSON.stringify(opciones));
  await elegirPeriodo(page, 'Iniciar mes nuevo');
  ok((await dlg(page)).includes('Vas a tener 2 meses abiertos'), 'el diálogo avisa que quedan 2 meses abiertos');
  await page.screenshot({path: S + '/shot_iniciar.png'});
  await page.click('#bOkPer'); await listo(page);
  ok(periodos() === '2026-12:A 2027-01:A', 'enero iniciado en la base: ' + periodos());
  ok((await page.textContent('.per .pk')).includes('2027-01'), 'la app pasó a 2027-01');
  ok(await page.isVisible('#bDescartar'), 'enero vacío ofrece "Descartar"');
  await elegirPeriodo(page, 'Iniciar mes nuevo');
  ok((await dlg(page)).includes('Cerrá diciembre de 2026 primero'), 'con 2 abiertos pide cerrar diciembre primero');
  await page.click('#dCierre [data-cerrar]');
  await page.click('[data-m="1"]');
  ok((await dlg(page)).includes('Cerrá diciembre de 2026 primero'), 'la flecha › también valida el límite');
  await page.click('#dCierre [data-cerrar]');
  // La base también lo impide aunque se saltee la app
  const r = await page.evaluate(async () => (await db.from('f_periodos').insert({periodo: '2027-02-01'})).error?.message);
  ok(/más de 2 meses abiertos/.test(r || ''), 'la base rechaza un 3er mes por la API: ' + r);
  await page.click('#bDescartar'); await listo(page);
  ok(periodos() === '2026-12:A', 'enero descartado: ' + periodos());

  console.log('3) Movimiento con fecha en mes no iniciado ofrece iniciarlo');
  await page.click('nav [data-t=mov]'); await listo(page);
  await page.click('#fab'); await page.waitForSelector('#dMov[open]');
  await page.evaluate(() => { const e = $('#fMov').elements; e.fecha.value = '2027-01-10'; e.desc.value = '14'; e.ars.value = '25000'; });
  await page.click('#fMov button.bt:not(.s):not(.d)');
  ok((await dlg(page)).includes('todavía no está iniciado'), 'pide iniciar enero antes de guardar');
  await page.click('#bOkPer');
  await page.waitForFunction(() => !document.querySelector('#dMov').open); await listo(page);
  ok(sql("select count(*) from f_movimientos where fecha='2027-01-10' and saldo_ars=-25000") === '1', 'el movimiento se guardó en enero');
  ok(periodos() === '2026-12:A 2027-01:A', 'y enero quedó iniciado: ' + periodos());
  await page.click('#fab'); await page.waitForSelector('#dMov[open]');
  await page.evaluate(() => { const e = $('#fMov').elements; e.fecha.value = '2027-02-10'; e.desc.value = '14'; e.ars.value = '1'; });
  await page.click('#fMov button.bt:not(.s):not(.d)');
  ok((await dlg(page)).includes('Cerrá diciembre de 2026 primero'), 'fecha en febrero con 2 abiertos: pide cerrar');
  await page.click('#dCierre [data-cerrar]'); await page.click('#dMov [data-cerrar]');
  ok(sql("select count(*) from f_movimientos where fecha='2027-02-10'") === '0', 'no se guardó nada en febrero');

  console.log('4) Diario + "Nuevo ticket" en una sola transacción');
  await elegirPeriodo(page, '2026-12'); await listo(page);
  const tk0 = +sql('select count(*) from f_tickets');
  await page.click('#fab'); await page.waitForSelector('#dMov[open]');
  await page.evaluate(() => { const e = $('#fMov').elements; e.fecha.value = '2026-12-05'; e.desc.value = '2'; e.ars.value = '18000';
    e.ticket.value = '__nuevo'; e.ticket.dispatchEvent(new Event('change', {bubbles: true})); e.est.value = 'Coto'; });
  await page.click('#fMov button.bt:not(.s):not(.d)');
  { const t = await toastTxt(page, /ticket n\.º \d+/); ok(/ticket n\.º \d+/.test(t), 'toast con número de ticket: ' + t); }
  ok(sql("select count(*) from f_movimientos m join f_tickets t using(id_ticket) where t.establecimiento='Coto' and m.saldo_ars=-18000") === '1', 'ticket creado y vinculado al movimiento');
  // Editar un movimiento existente y pedirle ticket nuevo
  const idm = sql("select id_movimiento from f_movimientos where fecha='2026-12-02' and id_ticket is null and id_estado_movimiento=3 limit 1");
  await page.waitForFunction(() => !document.querySelector('#dMov').open); await listo(page);
  await page.click(`[data-id="${idm}"]`); await page.waitForSelector('#dMov[open]');
  await page.evaluate(() => { const e = $('#fMov').elements; e.ticket.value = '__nuevo'; e.ticket.dispatchEvent(new Event('change', {bubbles: true})); e.est.value = 'Dia'; e.ars.value = '777'; });
  await page.click('#fMov button.bt:not(.s):not(.d)'); await page.waitForFunction(() => !document.querySelector('#dMov').open); await listo(page);
  ok(sql(`select t.establecimiento||' '||m.saldo_ars from f_movimientos m join f_tickets t using(id_ticket) where id_movimiento=${idm}`) === 'Dia -777.00', 'edición + ticket nuevo en una transacción');
  ok(+sql('select count(*) from f_tickets') === tk0 + 2, 'dos tickets nuevos, ninguno huérfano');

  console.log('5) Ticket + productos + pagado de una sola vez');
  await page.click('nav [data-t=tk]'); await listo(page);
  await page.click('#fab'); await page.waitForSelector('#dTk[open]');
  await page.fill('#fTk [name=fecha]', '2027-01-03'); await page.fill('#fTk [name=est]', 'Changomas');
  await page.evaluate(() => { addLn(); const ls = $$('#lns .ln');
    [['Yerba', '3500', '2', '32'], ['Leche', '1200', '3', '16']].forEach((v, k) => { const i = ls[k].querySelectorAll('input'); i[0].value = v[0]; i[1].value = v[1]; i[2].value = v[2]; ls[k].querySelector('select').value = v[3]; }); calcTk(); });
  await page.fill('#fTk [name=pag]', '9000');
  await page.click('#fTk .acc button.bt:not(.s)'); { const t = await toastTxt(page, /guardado con su gasto|Error/); ok(/guardado con su gasto/.test(t), 'toast de ticket guardado con gasto: ' + t); }
  const idt = sql("select max(id_ticket) from f_tickets");
  ok(sql(`select count(*)||' '||sum(precio_total)::int from f_tickets_detalle where id_ticket=${idt}`) === '2 10600', 'productos guardados (2, $10.600)');
  ok(sql(`select saldo_ars from f_movimientos where id_ticket=${idt}`) === '-9000.00', 'gasto de $9.000 vinculado');
  // Pagado con fecha en febrero (no se puede iniciar): no se guarda nada
  const tk1 = sql('select count(*) from f_tickets');
  await page.waitForFunction(() => !document.querySelector('#dTk').open); await listo(page);
  await page.click('#fab'); await page.waitForSelector('#dTk[open]');
  await page.fill('#fTk [name=fecha]', '2027-02-03'); await page.fill('#fTk [name=est]', 'Coto');
  await page.evaluate(() => { const i = $$('#lns .ln')[0].querySelectorAll('input'); i[0].value = 'Pan'; i[1].value = '10'; $$('#lns .ln')[0].querySelector('select').value = '18'; });
  await page.fill('#fTk [name=pag]', '10');
  await page.click('#fTk .acc button.bt:not(.s)');
  ok((await dlg(page)).includes('primero'), 'pagado en febrero: pide cerrar diciembre');
  await page.click('#dCierre [data-cerrar]'); await page.click('#dTk [data-cerrar]');
  ok(sql('select count(*) from f_tickets') === tk1, 'no quedó ticket a medias');
  // Atomicidad en la base: si el movimiento falla, no queda ni ticket ni productos
  const e2 = await page.evaluate(async () => (await db.rpc('guardar_ticket', {p_ticket: {fecha: '2027-04-01', establecimiento: 'X'},
    p_lineas: [{producto: 'A', precio_unitario: 1, cantidad: 1, id_categoria: 1}], p_mov: {fecha: '2027-04-01', id_tipo_movimiento: 3, id_descripcion_movimiento: 2, saldo_ars: -1, id_estado_movimiento: 3}})).error?.message);
  ok(/no está iniciado/.test(e2 || '') && sql('select count(*) from f_tickets') === tk1, 'la función revierte todo si falla el movimiento');
  // Editar productos reemplaza
  await page.click(`[data-tk="${idt}"]`); await page.click('#bEdTk'); await page.waitForSelector('#dTk[open]');
  await page.click('#lns .ln:last-child .q');
  await page.click('#fTk .acc button.bt:not(.s)'); await page.waitForFunction(() => !document.querySelector('#dTk').open); await listo(page);
  ok(sql(`select count(*) from f_tickets_detalle where id_ticket=${idt}`) === '1', 'edición de productos reemplaza las líneas');

  console.log('6) Cerrar, solo lectura reforzado, reabrir');
  await page.click('nav [data-t=res]'); await listo(page);
  await elegirPeriodo(page, '2026-12'); await listo(page);
  await page.click('#bCerrar'); await page.waitForSelector('#bOkPer');
  ok((await dlg(page)).includes('Seguís en enero de 2027'), 'el resumen del cierre dice que sigue en enero');
  await page.click('#bOkPer'); await listo(page);
  ok(periodos() === '2026-12:C 2027-01:A', 'diciembre cerrado: ' + periodos());
  const opc2 = await page.$$eval('#selP option', os => os.map(o => o.textContent));
  ok(opc2.includes('2026-12 (cerrado)') && opc2[opc2.length - 1].includes('2027-02'), 'selector marca cerrado y ofrece iniciar 2027-02: ' + JSON.stringify(opc2));
  const e3 = await page.evaluate(async () => (await db.from('f_movimientos').update({saldo_ars: -1}).eq('fecha', '2026-12-05')).error?.message);
  ok(/está cerrado/.test(e3 || ''), 'la base rechaza modificar diciembre por la API: ' + e3);
  const e4 = await page.evaluate(async () => (await db.from('f_movimientos').delete().eq('fecha', '2026-12-05')).error?.message);
  ok(/está cerrado/.test(e4 || ''), 'la base rechaza borrar en diciembre por la API');
  await elegirPeriodo(page, '2026-12'); await listo(page);
  ok(await page.isVisible('#bReabrir'), 'diciembre cerrado ofrece reabrir (hay 1 abierto)');
  await elegirPeriodo(page, 'Iniciar mes nuevo'); await page.click('#bOkPer'); await listo(page);
  ok(periodos() === '2026-12:C 2027-01:A 2027-02:A', 'febrero iniciado: ' + periodos());
  await elegirPeriodo(page, '2026-12'); await listo(page);
  ok(!(await page.isVisible('#bReabrir')) && (await page.textContent('#vista')).includes('Para reabrirlo no puede haber 2 meses abiertos'), 'con 2 abiertos no ofrece reabrir');
  await page.screenshot({path: S + '/shot_reabrir.png', fullPage: true});
  await elegirPeriodo(page, '2027-02'); await listo(page); await page.click('#bDescartar'); await listo(page);
  await elegirPeriodo(page, '2026-12'); await listo(page);
  await page.click('#bReabrir'); await listo(page);
  ok(periodos() === '2026-12:A 2027-01:A', 'diciembre reabierto: ' + periodos());

  console.log('7) Pagar un pendiente con fecha fuera de los meses abiertos');
  await page.click('nav [data-t=pend]'); await listo(page);
  const idp = await page.getAttribute('[data-pay]', 'data-pay');
  await page.click(`[data-pay="${idp}"]`); await page.fill('#fPago [name=fp]', '2027-02-01');
  await page.click('#fPago button.bt:not(.s)');
  ok((await dlg(page)).includes('primero'), 'pide cerrar diciembre');
  await page.click('#dCierre [data-cerrar]'); await page.fill('#fPago [name=fp]', '2026-12-04'); await page.click('#fPago button.bt:not(.s)');
  { const t = await toastTxt(page, /Pagado el/); ok(/Pagado el 04\/12/.test(t), 'pagado dentro de diciembre: ' + t); }

  console.log('8) Cerrar con un solo mes abierto inicia el siguiente');
  await page.click('nav [data-t=res]'); await listo(page);
  await elegirPeriodo(page, '2027-01'); await listo(page);
  await page.click('#bDescartar').catch(() => {});  // enero tiene un movimiento: no debe estar el botón
  ok(!(await page.isVisible('#bDescartar')), 'enero con movimientos no se puede descartar');
  await elegirPeriodo(page, '2026-12'); await listo(page); await page.click('#bCerrar'); await page.click('#bOkPer'); await listo(page);
  await page.click('#bCerrar'); await page.click('#bOkPer'); await listo(page);
  ok(periodos() === '2026-12:C 2027-01:C 2027-02:A', 'al cerrar enero se inició febrero: ' + periodos());
  ok((await page.textContent('.per .pk')).includes('2027-02'), 'la app quedó en 2027-02');

  console.log('9) Respaldo JSON incluye f_periodos');
  const [dl] = await Promise.all([page.waitForEvent('download'), page.click('nav [data-t=cfg]').then(() => page.click('[data-bk=json]'))]);
  const bk = JSON.parse(fs.readFileSync(await dl.path(), 'utf8'));
  ok(Array.isArray(bk.f_periodos) && bk.f_periodos.length === 3, 'f_periodos en el respaldo (' + (bk.f_periodos || []).length + ' filas)');

  await page.context().close();
  console.log('10) Vista PC');
  page = await abrirApp(browser, rest2, {width: 1366, height: 800}); await listo(page);
  await page.click('.per .pk'); await page.waitForSelector('#dPick[open]');
  await page.screenshot({path: S + '/shot_pc_selector.png'});
  const desborde = await page.evaluate(() => document.documentElement.scrollWidth > innerWidth);
  ok(!desborde, 'sin desborde horizontal a 1366 px');
  await browser.close(); await rest2.pool.end();
  console.log(fallas ? `\n${fallas} FALLA(S)` : '\nTODO OK');
  process.exit(fallas ? 1 : 0);
})().catch(e => { console.error(e); process.exit(1); });
