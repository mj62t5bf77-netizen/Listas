"""Genera el libro Excel «Registro Box Rojo» (eventos del Apple Watch -> episodios -> indicadores).

Uso:  python build_workbook.py SALIDA.xlsx [EPISODIOS_EJEMPLO.csv]
Con el segundo argumento rellena la hoja Eventos con los 40 primeros episodios del CSV (formato del gemelo, ';').
Requiere openpyxl. Recalcula después con LibreOffice si necesitas valores en caché.
"""
import sys, csv, datetime
from openpyxl import Workbook
from openpyxl.styles import Font, PatternFill, Alignment, Border, Side
from openpyxl.worksheet.table import Table, TableStyleInfo
from openpyxl.worksheet.formula import ArrayFormula
from openpyxl.worksheet.datavalidation import DataValidation
from openpyxl.utils import get_column_letter as L
from openpyxl.comments import Comment

if len(sys.argv) < 2: sys.exit(__doc__)
OUT, EXAMPLE = sys.argv[1], (sys.argv[2] if len(sys.argv) > 2 else None)
NE, NP = 3000, 300           # filas de eventos y de episodios
EV_END, EP_END = NE + 1, NP + 1
F = "Arial"
H = Font(name=F, bold=True, color="FFFFFF"); HF = PatternFill("solid", fgColor="1F2A36")
B = Font(name=F); BB = Font(name=F, bold=True); T = Font(name=F, bold=True, size=14); M = Font(name=F, color="56626D", size=9)
IN = PatternFill("solid", fgColor="FFF2B3"); BLUE = Font(name=F, color="0000FF")
DT = "yyyy-mm-dd hh:mm"
COLS = ["episodio_id","caso","fecha_hora_llegada","triaje_inicio","triaje_fin","nivel_triaje","diagrama_mts","discriminador_mts","box_entrada","primera_valoracion_medica","extraccion_analitica","resultado_gasometria","resultado_laboratorio","rx_peticion","rx_realizada","tc_peticion","tc_inicio","tc_fin","antibiotico_administrado","noradrenalina_inicio","intubacion","transfusion_inicio","drenaje_toracico","ecg_12d","aviso_intensivista","valoracion_intensivista","decision_ingreso_uci","solicitud_cama_uci","cama_uci_asignada","salida_box","llegada_uci","coronariografia_inicio","destino","codigo_activado","enfermeras_box","ocupacion_uci_pct"]
VALUE_COLS = {"caso","nivel_triaje","diagrama_mts","discriminador_mts","destino","codigo_activado","enfermeras_box","ocupacion_uci_pct"}
HITOS = [  # clave, texto para el menú del reloj, grupo, valores admitidos
 ("fecha_hora_llegada","Llegada (nuevo paciente)","Llegada",""),
 ("triaje_inicio","Triaje: inicio","Triaje y box",""),("triaje_fin","Triaje: fin","Triaje y box",""),
 ("box_entrada","Entrada en box","Triaje y box",""),("primera_valoracion_medica","1.ª valoración médica","Triaje y box",""),
 ("extraccion_analitica","Analítica extraída","Pruebas",""),("resultado_gasometria","Gasometría: resultado","Pruebas",""),
 ("resultado_laboratorio","Laboratorio: resultado","Pruebas",""),("rx_peticion","Rx: pedida","Pruebas",""),("rx_realizada","Rx: hecha","Pruebas",""),
 ("tc_peticion","TC: pedida","Pruebas",""),("tc_inicio","TC: entra en sala","Pruebas",""),("tc_fin","TC: sale de sala","Pruebas",""),("ecg_12d","ECG 12 derivaciones","Pruebas",""),
 ("antibiotico_administrado","Antibiótico","Tratamientos",""),("noradrenalina_inicio","Noradrenalina","Tratamientos",""),("intubacion","Intubación","Tratamientos",""),
 ("transfusion_inicio","Transfusión","Tratamientos",""),("drenaje_toracico","Drenaje torácico","Tratamientos",""),
 ("aviso_intensivista","Aviso a UCI","UCI",""),("valoracion_intensivista","Llega intensivista","UCI",""),("decision_ingreso_uci","Decisión de ingreso","UCI",""),
 ("solicitud_cama_uci","Cama pedida","UCI",""),("cama_uci_asignada","Cama asignada","UCI",""),("salida_box","Salida del box","UCI",""),
 ("llegada_uci","Llegada a UCI","UCI",""),("coronariografia_inicio","Coronariografía","UCI",""),
 ("caso","Caso","Datos","sepsis | trauma | pcr"),("destino","Destino","Datos","UCI | hemodinamica | quirofano | exitus | otro"),
 ("codigo_activado","Código activado","Datos","si | no"),("enfermeras_box","Enfermeras en box","Datos","1 | 2 | 3 | 4"),
 ("ocupacion_uci_pct","Ocupación UCI (%)","Datos","número 0–120"),("nivel_triaje","Nivel Manchester","Datos","1 | 2"),
 ("diagrama_mts","Diagrama Manchester","Datos","texto"),("discriminador_mts","Discriminador","Datos","texto"),
]
def head(ws, row, labels, widths=None):
    for i, l in enumerate(labels, 1):
        c = ws.cell(row=row, column=i, value=l); c.font = H; c.fill = HF; c.alignment = Alignment(vertical="center", wrap_text=True)
    if widths:
        for i, w in enumerate(widths, 1): ws.column_dimensions[L(i)].width = w

wb = Workbook()
# ---------------- Léeme ----------------
ws = wb.active; ws.title = "Leeme"
ws.column_dimensions["A"].width = 26; ws.column_dimensions["B"].width = 110
ws["A1"] = "Registro Box Rojo · eventos desde Apple Watch"; ws["A1"].font = T
rows = [
 ("Para qué sirve", "Cada toque en el atajo del Apple Watch añade una fila a la hoja Eventos (hora, box, hito). El libro agrupa los eventos por paciente (hoja Episodios, con las mismas columnas que la plantilla del gemelo) y calcula los indicadores (hoja Indicadores)."),
 ("Flujo", "Apple Watch (atajo «Box Rojo») → Power Automate (petición HTTP) → tabla TablaEventos de este libro en OneDrive/SharePoint → Episodios → Indicadores → Guardar como CSV para el gemelo."),
 ("Qué rellenar", "Solo la hoja Eventos (la rellena el atajo; también se puede escribir a mano) y las celdas amarillas de Indicadores (objetivos). Calculo, Episodios e Indicadores son fórmulas: no las edites."),
 ("Cómo se asigna el paciente", "Cada evento se asigna a la última «Llegada (nuevo paciente)» registrada en el mismo box a esa hora o antes. Para un evento del paciente anterior (p. ej. su llegada a UCI cuando ya ha entrado otro en el box), pon «anterior» en la columna paciente; el atajo lo pregunta."),
 ("Correcciones", "Si un hito se registra dos veces, vale el último. Para anular un toque erróneo, borra su fila en Eventos o corrige la hora a mano."),
 ("Identificador", "El episodio se identifica como BR-AAAAMMDD-HHMM-Box (fecha y hora de llegada y box). No anotes nombre, NHC, DNI ni fecha de nacimiento en ninguna hoja."),
 ("Exportar al gemelo", "Abre la hoja Episodios › Archivo › Guardar como › CSV (delimitado por punto y coma o UTF-8). Carga ese archivo en «Datos del centro» del gemelo. Las columnas kpi_… y fila se ignoran al cargar."),
 ("Capacidad", f"{NE} eventos y {NP} episodios (unos 10–12 meses de un box). Para más, copia el libro por periodos."),
]
for i, (a, b) in enumerate(rows, 3):
    ws.cell(row=i, column=1, value=a).font = BB; c = ws.cell(row=i, column=2, value=b); c.font = B; c.alignment = Alignment(wrap_text=True, vertical="top")
    ws.cell(row=i, column=1).alignment = Alignment(vertical="top")
r = len(rows) + 4
ws.cell(row=r, column=1, value="Ejemplo de filas en Eventos").font = BB
r += 1
for j, l in enumerate(["fecha_hora", "box", "hito", "valor", "paciente", "origen"], 1):
    c = ws.cell(row=r, column=j + 1 if False else j, value=l); c.font = H; c.fill = HF
ex = [(datetime.datetime(2026,3,4,10,2),"Box 1","fecha_hora_llegada","","","Apple Watch"),
      (datetime.datetime(2026,3,4,10,2),"Box 1","caso","sepsis","","Apple Watch"),
      (datetime.datetime(2026,3,4,10,6),"Box 1","triaje_fin","","","Apple Watch"),
      (datetime.datetime(2026,3,4,13,40),"Box 1","llegada_uci","","anterior","Apple Watch")]
for k, e in enumerate(ex, r + 1):
    for j, v in enumerate(e, 1):
        c = ws.cell(row=k, column=j, value=v); c.font = BLUE
        if j == 1: c.number_format = DT
ws.cell(row=r + 6, column=1, value="Estas filas son solo un ejemplo del formato; no están en la hoja Eventos.").font = M
for col, w in zip("CDEF", (26, 12, 12, 14)): pass

# ---------------- Eventos ----------------
ev = wb.create_sheet("Eventos")
head(ev, 1, ["fecha_hora", "box", "hito", "valor", "paciente", "origen"], [19, 10, 28, 18, 11, 14])
for rr in range(2, EV_END + 1):
    ev.cell(row=rr, column=1).number_format = DT
dv = DataValidation(type="list", formula1=f"=Hitos!$A$2:$A${len(HITOS)+1}", allow_blank=True); ev.add_data_validation(dv); dv.add(f"C2:C{EV_END}")
dv2 = DataValidation(type="list", formula1='"actual,anterior"', allow_blank=True); ev.add_data_validation(dv2); dv2.add(f"E2:E{EV_END}")
ev.freeze_panes = "A2"
ev["H1"] = "Hoja de entrada: la rellena el atajo a través de Power Automate (tabla TablaEventos). También se puede escribir a mano."; ev["H1"].font = M
nex = 0
if EXAMPLE:
    rowsx = list(csv.DictReader(open(EXAMPLE, encoding="utf-8"), delimiter=";"))[:40]
    evs = []
    for i, x in enumerate(rowsx):
        box = "Box 1" if i % 2 == 0 else "Box 2"
        def p(s):
            try: return datetime.datetime.strptime(s, "%Y-%m-%d %H:%M")
            except Exception: return None
        t0 = p(x["fecha_hora_llegada"])
        if not t0: continue
        for c in COLS:
            if c in VALUE_COLS:
                if x.get(c): evs.append((t0, box, c, x[c]))
            elif c not in ("episodio_id",):
                t = p(x.get(c, ""))
                if t: evs.append((t, box, c, ""))
    evs.sort(key=lambda e: (e[0], e[2] != "fecha_hora_llegada"))
    for k, e in enumerate(evs, 2):
        ev.cell(row=k, column=1, value=e[0]); ev.cell(row=k, column=2, value=e[1]); ev.cell(row=k, column=3, value=e[2])
        ev.cell(row=k, column=4, value=(int(e[3]) if e[3].isdigit() else e[3]) if e[3] else None); ev.cell(row=k, column=6, value="ejemplo ficticio")
    nex = len(evs)
tab = Table(displayName="TablaEventos", ref=f"A1:F{max(2, nex + 1)}")
tab.tableStyleInfo = TableStyleInfo(name="TableStyleLight9", showRowStripes=True); ev.add_table(tab)
for row in ev.iter_rows(min_row=1, max_row=EV_END, max_col=6):
    for c in row:
        if c.row > 1: c.font = BLUE

# ---------------- Hitos ----------------
hs = wb.create_sheet("Hitos")
head(hs, 1, ["hito (clave)", "Texto en el reloj", "Menú", "Valores admitidos"], [28, 28, 14, 44])
for i, h in enumerate(HITOS, 2):
    for j, v in enumerate(h, 1): hs.cell(row=i, column=j, value=v).font = B

# ---------------- Calculo ----------------
ca = wb.create_sheet("Calculo")
head(ca, 1, ["fecha_hora", "box", "hito", "valor", "paciente", "llegada_actual", "llegada_ref", "episodio", "n_llegada", "clave", "clave_ultima"], [17, 9, 26, 14, 10, 17, 17, 26, 10, 40, 40])
R = lambda c: f"Eventos!${c}$2:${c}${EV_END}"
for r in range(2, EV_END + 1):
    ca[f"A{r}"] = f'=IF(Eventos!A{r}="","",Eventos!A{r})'
    ca[f"B{r}"] = f'=IF(A{r}="","",TRIM(Eventos!B{r}))'
    ca[f"C{r}"] = f'=IF(A{r}="","",TRIM(Eventos!C{r}))'
    ca[f"D{r}"] = f'=IF(A{r}="","",IF(Eventos!D{r}="","",Eventos!D{r}))'
    ca[f"E{r}"] = f'=IF(A{r}="","",IF(LOWER(TRIM(Eventos!E{r}))="anterior","anterior","actual"))'
    ca[f"F{r}"] = f'=IF(A{r}="","",_xlfn.MAXIFS({R("A")},{R("B")},Eventos!B{r},{R("C")},"fecha_hora_llegada",{R("A")},"<="&A{r}))'
    ca[f"G{r}"] = f'=IF(A{r}="","",IF(E{r}="anterior",_xlfn.MAXIFS({R("A")},{R("B")},Eventos!B{r},{R("C")},"fecha_hora_llegada",{R("A")},"<"&F{r}),F{r}))'
    ca[f"H{r}"] = f'=IF(OR(A{r}="",N(G{r})=0),"","BR-"&YEAR(G{r})&TEXT(MONTH(G{r}),"00")&TEXT(DAY(G{r}),"00")&"-"&TEXT(HOUR(G{r}),"00")&TEXT(MINUTE(G{r}),"00")&"-"&SUBSTITUTE(B{r}," ",""))'
    ca[f"I{r}"] = f'=IF(OR(A{r}="",C{r}<>"fecha_hora_llegada"),"",COUNTIFS({R("C")},"fecha_hora_llegada",{R("A")},"<"&A{r})+COUNTIFS({R("C")},"fecha_hora_llegada",{R("A")},A{r},{R("B")},"<"&B{r})+1)'
    ca[f"J{r}"] = f'=IF(H{r}="","",H{r}&"|"&C{r})'
    ca[f"K{r}"] = f'=IF(J{r}="","",IF(COUNTIFS($J$2:$J${EV_END},J{r},$A$2:$A${EV_END},">"&A{r})+COUNTIFS($J$2:$J{r},J{r},$A$2:$A{r},A{r})-1=0,J{r},""))'
    for c in "AFG": ca[f"{c}{r}"].number_format = DT
ca.freeze_panes = "A2"; ca.sheet_state = "visible"

# ---------------- Episodios ----------------
ep = wb.create_sheet("Episodios")
KPIS = [("kpi_llegada_fin_triaje", "fecha_hora_llegada", "triaje_fin", 10, False),
        ("kpi_triaje_1a_valoracion", "triaje_fin", "primera_valoracion_medica", 5, True),
        ("kpi_triaje_antibiotico", "triaje_fin", "antibiotico_administrado", 60, False),
        ("kpi_llegada_tc", "fecha_hora_llegada", "tc_inicio", 60, False),
        ("kpi_llegada_ecg", "fecha_hora_llegada", "ecg_12d", 10, False),
        ("kpi_aviso_valoracion_uci", "aviso_intensivista", "valoracion_intensivista", 30, False),
        ("kpi_triaje_decision", "triaje_fin", "decision_ingreso_uci", 120, False),
        ("kpi_decision_salida_box", "decision_ingreso_uci", "salida_box", 60, False),
        ("kpi_estancia_box", "box_entrada", "salida_box", None, False),
        ("kpi_espera_cama", "solicitud_cama_uci", "cama_uci_asignada", None, False),
        ("kpi_llegada_uci", "fecha_hora_llegada", "llegada_uci", None, False)]
hdr = COLS + ["fila"] + [k[0] for k in KPIS]
head(ep, 1, hdr)
ci = {c: L(i + 1) for i, c in enumerate(hdr)}
FILA = ci["fila"]
CK = f"Calculo!$K$2:$K${EV_END}"
for r in range(2, EP_END + 1):
    ep[f"{FILA}{r}"] = f'=IFERROR(MATCH(ROW()-1,Calculo!$I$2:$I${EV_END},0),"")'
    ep[f"A{r}"] = f'=IF(${FILA}{r}="","",INDEX(Calculo!$H$2:$H${EV_END},${FILA}{r}))'
    for c in COLS[1:]:
        col = ci[c]
        if c == "fecha_hora_llegada":
            ep[f"{col}{r}"] = f'=IF(${FILA}{r}="","",INDEX(Calculo!$A$2:$A${EV_END},${FILA}{r}))'
        else:
            src = "D" if c in VALUE_COLS else "A"
            dflt = "1" if c == "nivel_triaje" else '""'
            ep[f"{col}{r}"] = f'=IF($A{r}="","",IFERROR(INDEX(Calculo!${src}$2:${src}${EV_END},MATCH($A{r}&"|{c}",{CK},0)),{dflt}))'
        if c not in VALUE_COLS: ep[f"{col}{r}"].number_format = DT
    for name, a, b, _, clip in KPIS:
        A_, B_ = ci[a], ci[b]
        core = f'({B_}{r}-{A_}{r})*1440'
        ep[f"{ci[name]}{r}"] = f'=IF(OR({A_}{r}="",{B_}{r}=""),"",{"MAX(0,"+core+")" if clip else core})'
        ep[f"{ci[name]}{r}"].number_format = "0"
for i, c in enumerate(hdr, 1):
    ep.column_dimensions[L(i)].width = 24 if c == "episodio_id" else 17 if c in COLS else 12
ep.freeze_panes = "B2"

# ---------------- Indicadores ----------------
ind = wb.create_sheet("Indicadores")
ind["A1"] = "Indicadores del box rojo"; ind["A1"].font = T
ind["A2"] = "Celdas amarillas: objetivos editables (min). Fuentes: Surviving Sepsis Campaign 2021 (antibiótico ≤ 60 min), ERC/ESICM 2021 (ECG ≤ 10 min); el resto, objetivos orientativos del gemelo."; ind["A2"].font = M
EPR = lambda c: f"Episodios!${c}$2:${c}${EP_END}"
summ = [("Episodios registrados", f'=COUNTIF({EPR("A")},"BR-*")'),
        ("Shock séptico", f'=COUNTIF({EPR("B")},"sepsis")'), ("Politraumatismo", f'=COUNTIF({EPR("B")},"trauma")'), ("PCR recuperada", f'=COUNTIF({EPR("B")},"pcr")'),
        ("Eventos registrados", f'=SUMPRODUCT(--(Calculo!$A$2:$A${EV_END}<>""))'),
        ("Eventos sin llegada previa en su box", f'=SUMPRODUCT((Calculo!$A$2:$A${EV_END}<>"")*(Calculo!$H$2:$H${EV_END}=""))'),
        ("Eventos con hito no reconocido", f'=SUMPRODUCT((Calculo!$C$2:$C${EV_END}<>"")*ISNA(MATCH(Calculo!$C$2:$C${EV_END},Hitos!$A$2:$A${len(HITOS)+1},0)))')]
for i, (a, f) in enumerate(summ, 4):
    ind.cell(row=i, column=1, value=a).font = B; c = ind.cell(row=i, column=2, value=f); c.font = BB; c.number_format = "0"
top = 4 + len(summ) + 1
head(ind, top, ["Indicador", "Objetivo (min)", "n", "Mediana (min)", "P90 (min)", "% cumple", "Mediana sepsis", "Mediana trauma", "Mediana PCR"], [40, 14, 8, 14, 12, 11, 15, 15, 14])
labels = {"kpi_llegada_fin_triaje": "Llegada → fin del triaje", "kpi_triaje_1a_valoracion": "Triaje → 1.ª valoración médica", "kpi_triaje_antibiotico": "Triaje → antibiótico (sepsis)",
          "kpi_llegada_tc": "Llegada → TC", "kpi_llegada_ecg": "Llegada → ECG (PCR)", "kpi_aviso_valoracion_uci": "Aviso → valoración intensivista",
          "kpi_triaje_decision": "Triaje → decisión de ingreso", "kpi_decision_salida_box": "Decisión → salida del box (boarding)",
          "kpi_estancia_box": "Estancia en el box", "kpi_espera_cama": "Solicitud → cama asignada", "kpi_llegada_uci": "Llegada → ingreso en UCI"}
for i, (name, a, b, tgt, _) in enumerate(KPIS, top + 1):
    rng = EPR(ci[name]); cas = EPR("B")
    ind.cell(row=i, column=1, value=labels[name]).font = B
    o = ind.cell(row=i, column=2, value=tgt); o.fill = IN; o.font = BLUE
    ind.cell(row=i, column=3, value=f"=COUNT({rng})")
    ind.cell(row=i, column=4, value=f'=IF(C{i}=0,"",MEDIAN({rng}))')
    ind.cell(row=i, column=5, value=f'=IF(C{i}=0,"",PERCENTILE({rng},0.9))')
    ind.cell(row=i, column=6, value=f'=IF(OR(C{i}=0,B{i}=""),"",COUNTIF({rng},"<="&B{i})/C{i})')
    for j, cs in zip((7, 8, 9), ("sepsis", "trauma", "pcr")):
        ref = f"{L(j)}{i}"
        ind[ref] = ArrayFormula(ref, f'=IFERROR(MEDIAN(IF({cas}="{cs}",IF(ISNUMBER({rng}),{rng}))),"")')
    for j in range(3, 10):
        ind.cell(row=i, column=j).font = B
        ind.cell(row=i, column=j).number_format = "0%" if j == 6 else "0"
ind.cell(row=top + len(KPIS) + 2, column=1, value="Las medianas por caso son fórmulas matriciales. Los % se calculan sobre los episodios con ambas horas registradas.").font = M
for wsx in wb.worksheets:
    for row in wsx.iter_rows():
        for c in row:
            if c.font and c.font.name != F: c.font = Font(name=F, bold=c.font.bold, color=c.font.color, size=c.font.size)
wb.move_sheet("Indicadores", offset=-4)
wb.save(OUT)
print("ok", OUT, "eventos ejemplo:", nex)
