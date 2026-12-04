// Mini PostgREST + Auth para pruebas: traduce los pedidos de supabase-js a SQL
// contra un PostgreSQL local, ejecutando como rol "authenticated" (RLS + grants reales).
const {Pool} = require('pg');
const PK = {f_tickets: 'id_ticket'};
const OPS = {eq: '=', neq: '<>', gt: '>', gte: '>=', lt: '<', lte: '<='};
const q = id => '"' + id.replace(/"/g, '') + '"';

function splitTop(s) {
  const out = []; let d = 0, cur = '';
  for (const c of s) { if (c === '(') d++; if (c === ')') d--; if (c === ',' && !d) { out.push(cur); cur = ''; } else cur += c; }
  if (cur) out.push(cur); return out.map(x => x.trim()).filter(Boolean);
}
function selectList(table, sel, alias) {
  return splitTop(sel || '*').map(c => {
    const m = c.match(/^(\w+)\((.*)\)$/);
    if (!m) return c === '*' ? `${alias}.*` : `${alias}.${q(c)}`;
    const [, child, cols] = m, k = PK[table];
    return `(SELECT coalesce(json_agg(x), '[]') FROM (SELECT ${selectList(child, cols, 'c')} FROM ${q(child)} c WHERE c.${q(k)} = ${alias}.${q(k)}) x) AS ${q(child)}`;
  }).join(', ');
}
function where(params, vals) {
  const conds = [];
  for (const [k, v] of params) {
    if (['select', 'order', 'limit', 'offset', 'columns', 'on_conflict'].includes(k)) continue;
    const i = v.indexOf('.'), op = v.slice(0, i), val = v.slice(i + 1);
    if (op === 'in') { vals.push(val.slice(1, -1).split(',').map(x => x.replace(/^"|"$/g, ''))); conds.push(`${q(k)} = ANY($${vals.length})`); }
    else if (op === 'is') conds.push(`${q(k)} IS ${val === 'null' ? 'NULL' : val.toUpperCase()}`);
    else { vals.push(val); conds.push(`${q(k)} ${OPS[op]} $${vals.length}`); }
  }
  return conds.length ? ' WHERE ' + conds.join(' AND ') : '';
}

module.exports = function fakeRest(connStr) {
  const pool = new Pool({connectionString: connStr, max: 2});
  async function run(sql, vals) {
    const c = await pool.connect();
    try {
      await c.query('BEGIN'); await c.query('SET LOCAL ROLE authenticated');
      const r = await c.query(sql, vals); await c.query('COMMIT'); return r;
    } catch (e) { await c.query('ROLLBACK'); throw e; } finally { c.release(); }
  }
  async function handle(route) {
    const req = route.request(), u = new URL(req.url()), method = req.method(), h = req.headers();
    const json = (status, body, headers = {}) => route.fulfill({status, contentType: 'application/json', headers: {'access-control-allow-origin': '*', ...headers}, body: body === undefined ? '' : JSON.stringify(body)});
    if (method === 'OPTIONS') return route.fulfill({status: 204, headers: {'access-control-allow-origin': '*', 'access-control-allow-headers': '*', 'access-control-allow-methods': '*'}});
    if (u.pathname.startsWith('/auth/v1/token')) {
      const exp = Math.floor(Date.now() / 1000) + 3600;
      const b64 = o => Buffer.from(JSON.stringify(o)).toString('base64url');
      const tok = b64({alg: 'HS256', typ: 'JWT'}) + '.' + b64({sub: 'u1', role: 'authenticated', exp}) + '.x';
      return json(200, {access_token: tok, token_type: 'bearer', expires_in: 3600, expires_at: exp, refresh_token: 'r',
        user: {id: 'u1', aud: 'authenticated', role: 'authenticated', email: 'prueba@example.com', app_metadata: {}, user_metadata: {}, created_at: new Date().toISOString()}});
    }
    if (u.pathname.startsWith('/auth/v1/')) return json(200, {});
    const path = u.pathname.replace('/rest/v1/', ''), p = [...u.searchParams];
    const prefer = h['prefer'] || '', single = (h['accept'] || '').includes('vnd.pgrst.object');
    try {
      if (path.startsWith('rpc/')) {
        const fn = path.slice(4), args = req.postDataJSON() || {}, vals = [], parts = [];
        for (const [k, v] of Object.entries(args)) { vals.push(v === null ? null : typeof v === 'object' ? JSON.stringify(v) : v); parts.push(`${q(k)} => $${vals.length}`); }
        const r = await run(`SELECT to_json(${q(fn)}(${parts.join(', ')})) AS r`, vals);
        return json(200, r.rows[0].r);
      }
      const t = q(path), vals = [];
      if (method === 'GET' || method === 'HEAD') {
        const w = where(p, vals), ord = u.searchParams.getAll('order').flatMap(o => o.split(',')).map(o => { const [c, d] = o.split('.'); return `${q(c)} ${d === 'desc' ? 'DESC' : 'ASC'}`; });
        let sql = `SELECT ${selectList(path, u.searchParams.get('select'), 't')} FROM ${t} t${w}${ord.length ? ' ORDER BY ' + ord.join(', ') : ''}`;
        if (u.searchParams.get('limit')) sql += ' LIMIT ' + (+u.searchParams.get('limit'));
        if (u.searchParams.get('offset')) sql += ' OFFSET ' + (+u.searchParams.get('offset'));
        const r = await run(`SELECT coalesce(json_agg(z), '[]') AS r, count(*) AS n FROM (${sql}) z`, vals);
        const rows = r.rows[0].r, n = +r.rows[0].n;
        if (method === 'HEAD') return json(200, undefined, {'content-range': `0-${Math.max(n - 1, 0)}/${n}`});
        return json(200, single ? rows[0] : rows, prefer.includes('count=exact') ? {'content-range': `0-${Math.max(n - 1, 0)}/${n}`} : {});
      }
      if (method === 'POST') {
        const body = req.postDataJSON(), arr = Array.isArray(body) ? body : [body], cols = [...new Set(arr.flatMap(Object.keys))].map(q).join(', ');
        vals.push(JSON.stringify(arr));
        const r = await run(`WITH ins AS (INSERT INTO ${t} (${cols}) SELECT ${cols} FROM json_populate_recordset(null::${t}, $1) RETURNING *) SELECT coalesce(json_agg(ins), '[]') AS r FROM ins`, vals);
        const rows = r.rows[0].r;
        return json(201, prefer.includes('return=representation') ? (single ? rows[0] : rows) : undefined);
      }
      if (method === 'PATCH') {
        const body = req.postDataJSON(), cols = Object.keys(body).map(q).join(', ');
        vals.push(JSON.stringify(body));
        const w = where(p, vals);
        const r = await run(`WITH up AS (UPDATE ${t} SET (${cols}) = (SELECT ${cols} FROM json_populate_record(null::${t}, $1))${w} RETURNING *) SELECT coalesce(json_agg(up), '[]') AS r FROM up`, vals);
        return json(200, prefer.includes('return=representation') ? r.rows[0].r : undefined);
      }
      if (method === 'DELETE') {
        const w = where(p, vals);
        await run(`DELETE FROM ${t}${w}`, vals);
        return json(204);
      }
    } catch (e) {
      const status = ['23505', '23503'].includes(e.code) ? 409 : e.code === '42501' ? 403 : 400;
      return json(status, {code: e.code, message: e.message, details: e.detail || null, hint: e.hint || null});
    }
    return json(404, {message: 'no soportado'});
  }
  return {handle, pool};
};
