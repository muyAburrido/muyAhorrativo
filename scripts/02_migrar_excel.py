#!/usr/bin/env python3
"""
Migra Movimientos_2026.xlsx a la base Postgres (Supabase) creada con
01_crear_esquema.sql.

Hojas que lee:
  - "Anual 26"  -> f_movimientos
  - "Detalles"  -> f_tickets (cabecera) + f_tickets_detalle (productos)
                   + d_categoria (categorías distintas)

Uso:
  py 02_migrar_excel.py --dry-run          # solo analiza el Excel, NO toca la base
  py 02_migrar_excel.py                    # migra (pide la cadena de conexión)
  py 02_migrar_excel.py --reset            # borra lo migrado antes y vuelve a cargar

La cadena de conexión se toma de la variable de entorno DATABASE_URL.
Si no existe, el script la pide por teclado (sin mostrarla en pantalla).

Todo se hace en UNA sola transacción: si algo falla, no queda nada a medias.
"""

import argparse
import getpass
import os
import sys
from collections import OrderedDict, defaultdict
from datetime import date, datetime
from decimal import Decimal

from openpyxl import load_workbook

# ---------------------------------------------------------------------------
# Correcciones de datos (inconsistencias detectadas en el Excel)
# ---------------------------------------------------------------------------
NORMALIZA_DESCRIPCION = {
    "Servicio - LUZ": "Servicios - LUZ",
    "Servicio - LUZ MA": "Servicios - LUZ MA",
}
NORMALIZA_CATEGORIA = {
    ("Bebidas", "Gaseosa"): ("Bebidas", "Gaseosas"),
}

D2 = Decimal("0.01")
D4 = Decimal("0.0001")


# ---------------------------------------------------------------------------
# Utilidades
# ---------------------------------------------------------------------------
def txt(v):
    """Texto limpio o None si está vacío."""
    if v is None:
        return None
    s = str(v).strip()
    return s or None


def a_fecha(v, contexto):
    if isinstance(v, datetime):
        return v.date()
    if isinstance(v, date):
        return v
    raise ValueError(f"Fecha inválida ({v!r}) en {contexto}")


def a_decimal(v, quantum, default=None):
    if v is None or (isinstance(v, str) and not v.strip()):
        return default
    return Decimal(repr(v) if isinstance(v, float) else str(v)).quantize(quantum)


# ---------------------------------------------------------------------------
# Lectura del Excel
# ---------------------------------------------------------------------------
def leer_movimientos(wb):
    ws = wb["Anual 26"]
    filas = []
    for n, r in enumerate(ws.iter_rows(min_row=2, max_col=8, values_only=True), start=2):
        if r[0] is None:
            continue
        ctx = f"'Anual 26' fila {n}"
        desc = txt(r[2])
        desc = NORMALIZA_DESCRIPCION.get(desc, desc)
        filas.append({
            "fila": n,
            "fecha": a_fecha(r[0], ctx),
            "tipo": txt(r[1]),
            "descripcion": desc,
            "saldo_ars": a_decimal(r[3], D2, Decimal("0.00")),
            "saldo_usd": a_decimal(r[4], D2, Decimal("0.00")),
            "estado": txt(r[5]) or "N/A",
            "extra": txt(r[6]),
            "id_ticket": int(r[7]) if r[7] is not None else None,
        })
        if not filas[-1]["tipo"] or not filas[-1]["descripcion"]:
            raise ValueError(f"Falta tipo o descripción en {ctx}")
    return filas


def leer_tickets(wb):
    ws = wb["Detalles"]
    cabeceras = OrderedDict()   # id_ticket -> {fecha, establecimiento}
    lineas = []
    for n, r in enumerate(ws.iter_rows(min_row=2, max_col=9, values_only=True), start=2):
        if r[0] is None:
            continue
        ctx = f"'Detalles' fila {n}"
        id_ticket = int(r[8])
        fecha = a_fecha(r[0], ctx)
        estab = txt(r[1])

        if id_ticket in cabeceras:
            c = cabeceras[id_ticket]
            if (c["fecha"], c["establecimiento"]) != (fecha, estab):
                raise ValueError(f"El ticket {id_ticket} tiene fecha/establecimiento distintos ({ctx})")
        else:
            cabeceras[id_ticket] = {"fecha": fecha, "establecimiento": estab}

        cat = (txt(r[6]), txt(r[7]))
        cat = NORMALIZA_CATEGORIA.get(cat, cat)
        if not all(cat):
            raise ValueError(f"Falta categoría en {ctx}")

        lineas.append({
            "fila": n,
            "id_ticket": id_ticket,
            "producto": txt(r[2]),
            "precio_unitario": a_decimal(r[3], D4),
            "cantidad": int(r[4]),
            "categoria": cat,
        })
    return cabeceras, lineas


# ---------------------------------------------------------------------------
# Informe previo (sirve para --dry-run y como resumen antes de migrar)
# ---------------------------------------------------------------------------
def resumen(movs, cabeceras, lineas):
    cats = sorted({l["categoria"] for l in lineas})
    total_tk = defaultdict(Decimal)
    for l in lineas:
        total_tk[l["id_ticket"]] += l["precio_unitario"] * l["cantidad"]

    print("\n=== Resumen del Excel ===")
    print(f"Movimientos (Anual 26) : {len(movs)}")
    print(f"Tickets                : {len(cabeceras)}")
    print(f"Líneas de ticket       : {len(lineas)}")
    print(f"Categorías distintas   : {len(cats)}")
    print(f"Suma saldo ARS         : {sum(m['saldo_ars'] for m in movs):,.2f}")
    print(f"Suma saldo USD         : {sum(m['saldo_usd'] for m in movs):,.2f}")

    # Referencias a tickets que no existen
    huerfanos = [m for m in movs if m["id_ticket"] is not None and m["id_ticket"] not in cabeceras]
    if huerfanos:
        print("\n[ERROR] Movimientos con ID de ticket inexistente:")
        for m in huerfanos:
            print(f"  fila {m['fila']}: ID {m['id_ticket']}")

    # Avisos informativos (no bloquean la migración)
    avisos = []
    for m in movs:
        tid = m["id_ticket"]
        if tid is None or tid not in cabeceras:
            continue
        tk = cabeceras[tid]
        if tk["fecha"] != m["fecha"]:
            avisos.append(f"Ticket {tid}: fecha del movimiento {m['fecha']} != fecha del ticket {tk['fecha']}")
        dif = abs(m["saldo_ars"]) - total_tk[tid]
        if abs(dif) > Decimal("1"):
            avisos.append(
                f"Ticket {tid}: movimiento ${abs(m['saldo_ars']):,.2f} vs suma de productos "
                f"${total_tk[tid]:,.2f} (dif {dif:,.2f})"
            )
    if avisos:
        print("\n[AVISO] Diferencias entre movimientos y tickets (se migran igual):")
        for a in avisos:
            print("  -", a)
    return not huerfanos


# ---------------------------------------------------------------------------
# Carga a Postgres
# ---------------------------------------------------------------------------
def migrar(movs, cabeceras, lineas, dsn, reset):
    import psycopg2
    from psycopg2.extras import execute_values

    conn = psycopg2.connect(dsn)
    try:
        with conn:
            with conn.cursor() as cur:
                # 1) ¿Ya hay datos cargados?
                cur.execute("""
                    SELECT (SELECT count(*) FROM f_movimientos),
                           (SELECT count(*) FROM f_tickets),
                           (SELECT count(*) FROM f_tickets_detalle),
                           (SELECT count(*) FROM d_categoria)
                """)
                previos = cur.fetchone()
                if any(previos):
                    if not reset:
                        sys.exit(
                            "\nLa base ya tiene datos "
                            f"(movimientos={previos[0]}, tickets={previos[1]}, "
                            f"detalle={previos[2]}, categorías={previos[3]}).\n"
                            "Si querés borrarlos y volver a cargar, ejecutá con --reset."
                        )
                    print("Borrando datos previos (--reset)...")
                    cur.execute("""
                        TRUNCATE f_movimientos, f_tickets_detalle, f_tickets, d_categoria
                        RESTART IDENTITY CASCADE
                    """)

                # 2) Cargar dimensiones existentes y validar que estén todos los valores
                def dimension(tabla, col_id):
                    cur.execute(f"SELECT {col_id}, descripcion FROM {tabla}")
                    return {d: i for i, d in cur.fetchall()}

                tipos = dimension("d_tipo_mov", "id_tipo_movimiento")
                estados = dimension("d_estado_mov", "id_estado_movimiento")
                descs = dimension("d_descripcion_mov", "id_descripcion_movimiento")

                faltantes = []
                for nombre, usados, dic in (
                    ("Tipo de movimiento", {m["tipo"] for m in movs}, tipos),
                    ("Estado", {m["estado"] for m in movs}, estados),
                    ("Descripción", {m["descripcion"] for m in movs}, descs),
                ):
                    for v in sorted(usados - set(dic)):
                        faltantes.append(f"{nombre}: '{v}'")
                if faltantes:
                    sys.exit("\nValores del Excel que no existen en las dimensiones:\n  - "
                             + "\n  - ".join(faltantes)
                             + "\nAgregalos a la tabla correspondiente y reintentá.")

                # 3) Categorías
                cats = sorted({l["categoria"] for l in lineas})
                res = execute_values(
                    cur,
                    "INSERT INTO d_categoria (categoria_principal, categoria_secundaria) "
                    "VALUES %s RETURNING id_categoria, categoria_principal, categoria_secundaria",
                    cats, fetch=True,
                )
                cat_id = {(p, s): i for i, p, s in res}

                # 4) Tickets (conservan el ID original del Excel)
                execute_values(
                    cur,
                    "INSERT INTO f_tickets (id_ticket, fecha, establecimiento) "
                    "OVERRIDING SYSTEM VALUE VALUES %s",
                    [(i, c["fecha"], c["establecimiento"]) for i, c in cabeceras.items()],
                )
                cur.execute("""
                    SELECT setval(pg_get_serial_sequence('f_tickets', 'id_ticket'),
                                  (SELECT max(id_ticket) FROM f_tickets))
                """)

                # 5) Detalle de tickets
                execute_values(
                    cur,
                    "INSERT INTO f_tickets_detalle "
                    "(id_ticket, producto, precio_unitario, cantidad, id_categoria) VALUES %s",
                    [(l["id_ticket"], l["producto"], l["precio_unitario"],
                      l["cantidad"], cat_id[l["categoria"]]) for l in lineas],
                )

                # 6) Movimientos (en el mismo orden que la hoja)
                execute_values(
                    cur,
                    "INSERT INTO f_movimientos (fecha, id_tipo_movimiento, "
                    "id_descripcion_movimiento, saldo_ars, saldo_usd, "
                    "id_estado_movimiento, extra, id_ticket) VALUES %s",
                    [(m["fecha"], tipos[m["tipo"]], descs[m["descripcion"]],
                      m["saldo_ars"], m["saldo_usd"], estados[m["estado"]],
                      m["extra"], m["id_ticket"]) for m in movs],
                )

                # 7) Verificación: lo que quedó en la base debe coincidir con el Excel
                cur.execute("""
                    SELECT (SELECT count(*) FROM f_movimientos),
                           (SELECT coalesce(sum(saldo_ars),0) FROM f_movimientos),
                           (SELECT coalesce(sum(saldo_usd),0) FROM f_movimientos),
                           (SELECT count(*) FROM f_tickets),
                           (SELECT count(*) FROM f_tickets_detalle),
                           (SELECT coalesce(sum(precio_total),0) FROM f_tickets_detalle)
                """)
                n_mov, s_ars, s_usd, n_tk, n_det, s_det = cur.fetchone()
                esperado_det = sum(l["precio_unitario"] * l["cantidad"] for l in lineas)
                controles = [
                    ("movimientos", n_mov, len(movs)),
                    ("suma ARS", s_ars, sum(m["saldo_ars"] for m in movs)),
                    ("suma USD", s_usd, sum(m["saldo_usd"] for m in movs)),
                    ("tickets", n_tk, len(cabeceras)),
                    ("líneas de ticket", n_det, len(lineas)),
                    ("total detalle", s_det, esperado_det),
                ]
                print("\n=== Verificación (base vs Excel) ===")
                ok = True
                for nombre, base, excel in controles:
                    bien = Decimal(base) == Decimal(excel)
                    ok &= bien
                    print(f"  {'OK ' if bien else 'MAL'} {nombre}: base={base}  excel={excel}")
                if not ok:
                    raise RuntimeError("La verificación falló: se revierte todo (rollback).")
        print("\nMigración completada y confirmada (commit).")
    finally:
        conn.close()


# ---------------------------------------------------------------------------
def main():
    ap = argparse.ArgumentParser(description="Migra Movimientos_2026.xlsx a Postgres/Supabase")
    ap.add_argument("--excel", default="Movimientos_2026.xlsx", help="Ruta al archivo Excel")
    ap.add_argument("--dry-run", action="store_true", help="Solo analiza el Excel, no toca la base")
    ap.add_argument("--reset", action="store_true", help="Borra lo ya migrado y vuelve a cargar")
    args = ap.parse_args()

    wb = load_workbook(args.excel, data_only=True)
    movs = leer_movimientos(wb)
    cabeceras, lineas = leer_tickets(wb)
    sin_errores = resumen(movs, cabeceras, lineas)
    if not sin_errores:
        sys.exit("\nCorregí los errores indicados antes de migrar.")

    if args.dry_run:
        print("\n(dry-run) No se modificó la base.")
        return

    dsn = os.environ.get("DATABASE_URL") or getpass.getpass(
        "\nPegá la cadena de conexión de Supabase (no se mostrará): "
    ).strip()
    if not dsn:
        sys.exit("Falta la cadena de conexión.")
    migrar(movs, cabeceras, lineas, dsn, args.reset)


if __name__ == "__main__":
    main()
