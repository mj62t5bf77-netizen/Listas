"""Analiza datos del box rojo: indicadores, calidad y CSV listo para el gemelo digital.

Uso:  python analizar.py ENTRADA [--salida CARPETA] [--objetivos clave=min,...]

ENTRADA puede ser:
  - el libro «Registro_BoxRojo*.xlsx» (lee la hoja Eventos; no depende de que las fórmulas estén calculadas),
  - un CSV de eventos (columnas fecha_hora, box, hito, valor, paciente[, origen]),
  - un CSV o xlsx de episodios (una fila por paciente, columnas de la plantilla del gemelo).

Escribe en CARPETA (por defecto, junto a la entrada):
  episodios_gemelo.csv   36 columnas de la plantilla, separador ';', UTF-8 con BOM (abre bien en Excel)
  indicadores.csv        n, mediana, P90, % cumplimiento y medianas por caso
  informe.md             resumen legible con los problemas de calidad
Requiere solo la biblioteca estándar (+ openpyxl para .xlsx).
"""
import argparse, csv, datetime as dt, io, os, re, statistics, sys

COLS = ["episodio_id","caso","fecha_hora_llegada","triaje_inicio","triaje_fin","nivel_triaje","diagrama_mts","discriminador_mts","box_entrada","primera_valoracion_medica","extraccion_analitica","resultado_gasometria","resultado_laboratorio","rx_peticion","rx_realizada","tc_peticion","tc_inicio","tc_fin","antibiotico_administrado","noradrenalina_inicio","intubacion","transfusion_inicio","drenaje_toracico","ecg_12d","aviso_intensivista","valoracion_intensivista","decision_ingreso_uci","solicitud_cama_uci","cama_uci_asignada","salida_box","llegada_uci","coronariografia_inicio","destino","codigo_activado","enfermeras_box","ocupacion_uci_pct"]
VALUE_COLS = {"episodio_id","caso","nivel_triaje","diagrama_mts","discriminador_mts","destino","codigo_activado","enfermeras_box","ocupacion_uci_pct"}
TIME_COLS = [c for c in COLS if c not in VALUE_COLS]
ALLOWED = {"caso": {"sepsis","trauma","pcr"}, "destino": {"uci","hemodinamica","quirofano","exitus","otro"}, "codigo_activado": {"si","no"}}
# nombre, desde, hasta, objetivo (min), recortar negativos a 0, casos a los que aplica (None = todos)
KPIS = [("kpi_llegada_fin_triaje","Llegada → fin del triaje","fecha_hora_llegada","triaje_fin",10,False,None),
        ("kpi_triaje_1a_valoracion","Triaje → 1.ª valoración médica","triaje_fin","primera_valoracion_medica",5,True,None),
        ("kpi_triaje_antibiotico","Triaje → antibiótico (sepsis)","triaje_fin","antibiotico_administrado",60,False,{"sepsis"}),
        ("kpi_llegada_tc","Llegada → TC (trauma)","fecha_hora_llegada","tc_inicio",60,False,{"trauma"}),
        ("kpi_llegada_ecg","Llegada → ECG (PCR)","fecha_hora_llegada","ecg_12d",10,False,{"pcr"}),
        ("kpi_aviso_valoracion_uci","Aviso → valoración intensivista","aviso_intensivista","valoracion_intensivista",30,False,None),
        ("kpi_triaje_decision","Triaje → decisión de ingreso","triaje_fin","decision_ingreso_uci",120,False,None),
        ("kpi_decision_salida_box","Decisión → salida del box (boarding)","decision_ingreso_uci","salida_box",60,False,None),
        ("kpi_estancia_box","Estancia en el box","box_entrada","salida_box",None,False,None),
        ("kpi_espera_cama","Solicitud → cama asignada","solicitud_cama_uci","cama_uci_asignada",None,False,None),
        ("kpi_llegada_uci","Llegada → ingreso en UCI","fecha_hora_llegada","llegada_uci",None,False,None)]
# Pares que deben ir en orden cronológico (a ≤ b)
ORDER = [("fecha_hora_llegada","triaje_inicio"),("triaje_inicio","triaje_fin"),("triaje_fin","box_entrada"),
         ("extraccion_analitica","resultado_laboratorio"),("extraccion_analitica","resultado_gasometria"),
         ("rx_peticion","rx_realizada"),("tc_peticion","tc_inicio"),("tc_inicio","tc_fin"),
         ("aviso_intensivista","valoracion_intensivista"),("decision_ingreso_uci","salida_box"),
         ("solicitud_cama_uci","cama_uci_asignada"),("cama_uci_asignada","salida_box"),("salida_box","llegada_uci")]
# Columnas que delatan datos identificativos: se descartan y se avisa
ID_RX = re.compile(r"(^|_)(nhc|dni|nie|nombre|apellido|apellidos|nacimiento|fnac|cip|tis|historia|telefono|direccion|nuss|sip)($|_)", re.I)
MAX_MIN = 24 * 60

def parse_time(v):
    if v is None or v == "": return None
    if isinstance(v, dt.datetime): return v.replace(second=0, microsecond=0, tzinfo=None)
    if isinstance(v, dt.date): return dt.datetime(v.year, v.month, v.day)
    s = str(v).strip().replace("T", " ")
    s = re.sub(r"(Z|[+-]\d\d:?\d\d)$", "", s).strip()
    for f in ("%Y-%m-%d %H:%M:%S","%Y-%m-%d %H:%M","%d/%m/%Y %H:%M:%S","%d/%m/%Y %H:%M","%d-%m-%Y %H:%M","%Y/%m/%d %H:%M"):
        try: return dt.datetime.strptime(s[:19] if "%S" in f else s[:16], f)
        except ValueError: pass
    raise ValueError(s)

def norm(v):
    if v is None: return ""
    if isinstance(v, float) and v.is_integer(): v = int(v)
    s = str(v).strip()
    return s.lower() if s.lower() in {x for a in ALLOWED.values() for x in a} | {"uci"} else s

def fold(s):
    return s.lower().translate(str.maketrans("áéíóúü", "aeiouu"))

def read_table(path):
    """Devuelve (cabeceras, filas como dict) de un CSV o de un xlsx (hoja Eventos/Episodios o la primera)."""
    if path.lower().endswith((".xlsx", ".xlsm")):
        from openpyxl import load_workbook
        wb = load_workbook(path, data_only=True, read_only=True)
        name = next((n for n in ("Eventos", "Episodios") if n in wb.sheetnames), wb.sheetnames[0])
        rows = list(wb[name].iter_rows(values_only=True))
        hdr = [str(h).strip() if h is not None else "" for h in rows[0]]
        data = [dict(zip(hdr, r)) for r in rows[1:] if any(x not in (None, "") for x in r)]
        return hdr, data, name
    raw = open(path, "rb").read()
    try: txt = raw.decode("utf-8-sig")
    except UnicodeDecodeError: txt = raw.decode("cp1252")
    first = txt.splitlines()[0] if txt else ""
    delim = max([";", ",", "\t"], key=first.count)
    rd = csv.reader(io.StringIO(txt), delimiter=delim)
    rows = [r for r in rd if any(x.strip() for x in r)]
    hdr = [h.strip() for h in rows[0]]
    return hdr, [dict(zip(hdr, r)) for r in rows[1:]], "csv"

def events_to_episodes(data, issues):
    """Misma lógica que el libro Excel: cada evento va a la última llegada de su box (o la anterior si paciente=anterior)."""
    evs = []
    for i, r in enumerate(data, 2):
        try: t = parse_time(r.get("fecha_hora"))
        except ValueError as e:
            issues.append(("error", f"Eventos fila {i}: fecha_hora no válida «{e}»")); continue
        if t is None: continue
        box = str(r.get("box") or "").strip()
        hito = str(r.get("hito") or "").strip()
        if hito not in COLS or hito == "episodio_id":
            issues.append(("error", f"Eventos fila {i}: hito no reconocido «{hito}»")); continue
        evs.append(dict(fila=i, t=t, box=box, hito=hito, valor=r.get("valor"),
                        anterior=str(r.get("paciente") or "").strip().lower() == "anterior"))
    llegadas = {}
    for e in evs:
        if e["hito"] == "fecha_hora_llegada": llegadas.setdefault(e["box"], []).append(e["t"])
    for b in llegadas: llegadas[b] = sorted(set(llegadas[b]))
    eps = {}
    for e in sorted(evs, key=lambda e: (e["t"], e["fila"])):  # el último registrado gana
        ls = [x for x in llegadas.get(e["box"], []) if x <= e["t"]]
        if e["anterior"] and e["hito"] != "fecha_hora_llegada": ls = [x for x in ls if x < ls[-1]] if ls else []
        if not ls:
            issues.append(("aviso", f"Eventos fila {e['fila']}: {e['hito']} a las {e['t']:%Y-%m-%d %H:%M} en «{e['box']}» sin llegada previa en ese box (no se asigna)")); continue
        t0 = ls[-1]
        eid = f"BR-{t0:%Y%m%d-%H%M}-{e['box'].replace(' ', '')}"
        ep = eps.setdefault(eid, {"episodio_id": eid, "fecha_hora_llegada": t0, "_box": e["box"]})
        if e["hito"] == "fecha_hora_llegada": continue
        if e["hito"] in ep and e["hito"] not in VALUE_COLS and ep[e["hito"]] != e["t"]:
            issues.append(("info", f"{eid}: {e['hito']} registrado más de una vez; vale el último ({e['t']:%H:%M})"))
        ep[e["hito"]] = norm(e["valor"]) if e["hito"] in VALUE_COLS else e["t"]
    return list(eps.values())

def rows_to_episodes(hdr, data, issues):
    eps = []
    for i, r in enumerate(data, 2):
        ep = {}
        for c in COLS:
            v = r.get(c)
            if c in VALUE_COLS: ep[c] = norm(v)
            else:
                try: ep[c] = parse_time(v)
                except ValueError as e:
                    ep[c] = None; issues.append(("error", f"Fila {i} ({r.get('episodio_id') or 's/id'}): {c} no válida «{e}»"))
        if not ep.get("episodio_id") and not ep.get("fecha_hora_llegada"): continue
        eps.append(ep)
    return eps

def check(eps, issues):
    seen = set()
    for ep in eps:
        eid = ep.get("episodio_id") or "s/id"
        if eid in seen: issues.append(("error", f"{eid}: episodio_id duplicado"))
        seen.add(eid)
        if not ep.get("caso"): issues.append(("error", f"{eid}: falta caso (sepsis | trauma | pcr)"))
        if not ep.get("fecha_hora_llegada"): issues.append(("error", f"{eid}: falta la hora de llegada"))
        for k, ok in ALLOWED.items():
            v = ep.get(k)
            if v and v not in ok: issues.append(("aviso", f"{eid}: {k} = «{v}» no está entre {' | '.join(sorted(ok))}"))
        for k in ("nivel_triaje",):
            v = ep.get(k)
            if v and str(v) not in ("1", "2"): issues.append(("aviso", f"{eid}: nivel_triaje = «{v}» (se esperaba 1 = rojo)"))
        v = ep.get("ocupacion_uci_pct")
        if v:
            try:
                if not 0 <= float(str(v).replace(",", ".")) <= 120: raise ValueError
            except ValueError: issues.append(("aviso", f"{eid}: ocupacion_uci_pct = «{v}» fuera de 0–120"))
        for a, b in ORDER:
            ta, tb = ep.get(a), ep.get(b)
            if ta and tb and tb < ta: issues.append(("aviso", f"{eid}: {b} ({tb:%H:%M}) es anterior a {a} ({ta:%H:%M})"))
        t0 = ep.get("fecha_hora_llegada")
        if t0:
            for c in TIME_COLS:
                t = ep.get(c)
                if t and (t - t0).total_seconds() / 60 > MAX_MIN:
                    issues.append(("aviso", f"{eid}: {c} más de 24 h después de la llegada (¿día equivocado?)"))

def pct(vals, p):  # igual que PERCENTILE / PERCENTIL.INC de Excel
    v = sorted(vals); k = (len(v) - 1) * p; f = int(k)
    return v[f] + (v[min(f + 1, len(v) - 1)] - v[f]) * (k - f)

def indicators(eps, targets):
    out = []
    for name, label, a, b, tgt, clip, casos in KPIS:
        tgt = targets.get(name, tgt)
        vals, por = [], {"sepsis": [], "trauma": [], "pcr": []}
        excl = 0
        for ep in eps:
            if casos and ep.get("caso") not in casos: continue
            ta, tb = ep.get(a), ep.get(b)
            if not (ta and tb): continue
            m = (tb - ta).total_seconds() / 60
            if clip: m = max(0, m)
            if m < 0 or m > MAX_MIN: excl += 1; continue
            vals.append(m)
            if ep.get("caso") in por: por[ep["caso"]].append(m)
        row = dict(indicador=label, clave=name, objetivo=tgt, n=len(vals), excluidos=excl,
                   mediana=statistics.median(vals) if vals else None, p90=pct(vals, .9) if vals else None,
                   cumple=(sum(v <= tgt for v in vals) / len(vals)) if (vals and tgt is not None) else None)
        for c, v in por.items(): row[f"mediana_{c}"] = statistics.median(v) if v else None
        out.append(row)
    return out

def f0(x): return "—" if x is None else f"{x:.0f}"
def pc(x): return "—" if x is None else f"{x * 100:.0f} %"

def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("entrada"); ap.add_argument("--salida")
    ap.add_argument("--objetivos", default="", help="p. ej. kpi_triaje_antibiotico=45,kpi_decision_salida_box=120")
    a = ap.parse_args()
    out = a.salida or os.path.dirname(os.path.abspath(a.entrada)); os.makedirs(out, exist_ok=True)
    targets = {k.strip(): float(v) for k, v in (x.split("=") for x in a.objetivos.split(",") if "=" in x)}
    issues = []
    hdr, data, sheet = read_table(a.entrada)
    dropped = [h for h in hdr if h and ID_RX.search(fold(h))]
    if dropped:
        issues.append(("error", f"Columnas con posibles datos identificativos descartadas y no exportadas: {', '.join(dropped)}. Revisa el archivo de origen."))
        data = [{k: v for k, v in r.items() if k not in dropped} for r in data]
    hset = set(hdr)
    if {"fecha_hora", "hito"} <= hset:
        modo = "eventos"; eps = events_to_episodes(data, issues)
    elif "fecha_hora_llegada" in hset:
        modo = "episodios"; eps = rows_to_episodes(hdr, data, issues)
        falt = [c for c in COLS if c not in hset]
        if falt: issues.append(("info", f"Columnas ausentes (se dejan vacías): {', '.join(falt)}"))
        extra = [h for h in hdr if h and h not in COLS and not h.startswith("kpi_") and h != "fila" and h not in dropped]
        if extra: issues.append(("info", f"Columnas no usadas por el gemelo: {', '.join(extra)}"))
    else:
        sys.exit("No reconozco el formato: necesito columnas fecha_hora+hito (eventos) o fecha_hora_llegada (episodios).")
    eps.sort(key=lambda e: e.get("fecha_hora_llegada") or dt.datetime.max)
    check(eps, issues)
    kp = indicators(eps, targets)

    with open(os.path.join(out, "episodios_gemelo.csv"), "w", newline="", encoding="utf-8-sig") as f:
        w = csv.writer(f, delimiter=";"); w.writerow(COLS)
        for ep in eps:
            w.writerow([(ep[c].strftime("%Y-%m-%d %H:%M") if isinstance(ep.get(c), dt.datetime) else (ep.get(c) or "")) for c in COLS])
    keys = ["indicador","clave","objetivo","n","excluidos","mediana","p90","cumple","mediana_sepsis","mediana_trauma","mediana_pcr"]
    with open(os.path.join(out, "indicadores.csv"), "w", newline="", encoding="utf-8-sig") as f:
        w = csv.writer(f, delimiter=";"); w.writerow(keys)
        for r in kp: w.writerow([("" if r[k] is None else (round(r[k], 3) if isinstance(r[k], float) else r[k])) for k in keys])

    casos = {c: sum(e.get("caso") == c for e in eps) for c in ("sepsis", "trauma", "pcr")}
    dest = {}
    for e in eps: dest[e.get("destino") or "(vacío)"] = dest.get(e.get("destino") or "(vacío)", 0) + 1
    fechas = [e["fecha_hora_llegada"] for e in eps if e.get("fecha_hora_llegada")]
    sev = {"error": 0, "aviso": 0, "info": 0}
    for s, _ in issues: sev[s] += 1
    L = [f"# Informe del box rojo", "",
         f"Origen: `{os.path.basename(a.entrada)}` ({modo}{'' if sheet == 'csv' else ', hoja ' + sheet}).  ",
         f"Generado: {dt.datetime.now():%Y-%m-%d %H:%M}.", "",
         "## Resumen", "",
         f"- Episodios: **{len(eps)}** (sepsis {casos['sepsis']}, trauma {casos['trauma']}, PCR {casos['pcr']}, sin caso {len(eps) - sum(casos.values())}).",
         f"- Periodo: {min(fechas):%Y-%m-%d} a {max(fechas):%Y-%m-%d}." if fechas else "- Periodo: sin fechas válidas.",
         "- Destino: " + ", ".join(f"{k} {v}" for k, v in sorted(dest.items(), key=lambda x: -x[1])) + ".",
         f"- Calidad: {sev['error']} errores, {sev['aviso']} avisos, {sev['info']} notas.", "",
         "## Indicadores (minutos)", "",
         "| Indicador | Objetivo | n | Mediana | P90 | % cumple | Sepsis | Trauma | PCR |",
         "|---|---:|---:|---:|---:|---:|---:|---:|---:|"]
    for r in kp:
        L.append(f"| {r['indicador']} | {f0(r['objetivo']) if r['objetivo'] is not None else '—'} | {r['n']} | {f0(r['mediana'])} | {f0(r['p90'])} | "
                 f"{pc(r['cumple'])} | "
                 f"{f0(r['mediana_sepsis'])} | {f0(r['mediana_trauma'])} | {f0(r['mediana_pcr'])} |")
    L += ["", "Se excluyen intervalos negativos o de más de 24 h (columna «excluidos» en indicadores.csv). "
          "Antibiótico, TC y ECG se calculan solo en su caso (sepsis, trauma, PCR). "
          "Con menos de 10 valores, mediana y P90 son orientativos.", ""]
    pocos = [r["indicador"] for r in kp if 0 < r["n"] < 10]
    if pocos: L += [f"> Pocos datos (n < 10): {', '.join(pocos)}.", ""]
    L += ["## Calidad de los datos", ""]
    if not issues: L.append("Sin problemas detectados.")
    for s in ("error", "aviso", "info"):
        items = [m for k, m in issues if k == s]
        if not items: continue
        L.append(f"### {'Errores' if s == 'error' else 'Avisos' if s == 'aviso' else 'Notas'} ({len(items)})"); L.append("")
        L += [f"- {m}" for m in items[:60]]
        if len(items) > 60: L.append(f"- … y {len(items) - 60} más.")
        L.append("")
    L += ["## Siguiente paso", "",
          "Carga `episodios_gemelo.csv` en la sección «Datos del centro» del gemelo digital para calibrarlo y comparar lo simulado con lo real."]
    open(os.path.join(out, "informe.md"), "w", encoding="utf-8").write("\n".join(L) + "\n")
    print(f"{modo}: {len(eps)} episodios · errores {sev['error']} · avisos {sev['aviso']} · salida en {out}")

if __name__ == "__main__":
    main()
