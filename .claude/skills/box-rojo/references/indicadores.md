# Indicadores del box rojo

Todos en minutos, calculados como `hasta − desde` por episodio. Se excluyen intervalos negativos o de más de 24 h (suelen ser errores de fecha). El % de cumplimiento es la proporción de episodios con el intervalo ≤ objetivo, sobre los que tienen ambas horas. El P90 usa el mismo método que `PERCENTIL.INC` de Excel.

| Clave | Indicador | Desde → hasta | Objetivo | Casos | Fuente del objetivo |
|---|---|---|---:|---|---|
| kpi_llegada_fin_triaje | Llegada → fin del triaje | fecha_hora_llegada → triaje_fin | 10 | todos | Estándar habitual de triaje (Manchester / SET) |
| kpi_triaje_1a_valoracion | Triaje → 1.ª valoración médica | triaje_fin → primera_valoracion_medica | 5 | todos | Nivel rojo: atención inmediata (≈ 0–5 min). Negativos → 0 (valorado ya en triaje) |
| kpi_triaje_antibiotico | Triaje → antibiótico | triaje_fin → antibiotico_administrado | 60 | sepsis | Surviving Sepsis Campaign 2021 (≤ 1 h en shock séptico) |
| kpi_llegada_tc | Llegada → TC | fecha_hora_llegada → tc_inicio | 60 | trauma | Objetivo orientativo de los códigos trauma |
| kpi_llegada_ecg | Llegada → ECG | fecha_hora_llegada → ecg_12d | 10 | pcr | ERC/ESICM 2021, cuidados posresucitación (ECG precoz ≤ 10 min) |
| kpi_aviso_valoracion_uci | Aviso → valoración intensivista | aviso_intensivista → valoracion_intensivista | 30 | todos | Orientativo |
| kpi_triaje_decision | Triaje → decisión de ingreso | triaje_fin → decision_ingreso_uci | 120 | todos | Orientativo |
| kpi_decision_salida_box | Decisión → salida del box (boarding) | decision_ingreso_uci → salida_box | 60 | todos | Orientativo; la literatura asocia boarding > 2–6 h a peor pronóstico |
| kpi_estancia_box | Estancia en el box | box_entrada → salida_box | — | todos | Descriptivo |
| kpi_espera_cama | Solicitud → cama asignada | solicitud_cama_uci → cama_uci_asignada | — | todos | Descriptivo; depende de la ocupación de UCI |
| kpi_llegada_uci | Llegada → ingreso en UCI | fecha_hora_llegada → llegada_uci | — | todos | Descriptivo |

Los objetivos «orientativos» son los que usa el gemelo por defecto; cada servicio debería sustituirlos por los de su protocolo (`--objetivos` en `analizar.py`, o las celdas amarillas de la hoja Indicadores).

## Cómo leerlos

- **Mediana** describe el caso típico; **P90**, la cola (los peores 10 %). Un proceso puede tener buena mediana y un P90 inaceptable.
- Con **n < 10** los resultados son orientativos; con < 5 no permiten calibrar el gemelo.
- Un mal resultado puede venir del **registro** (horas anotadas a posteriori, reloj del sistema desfasado) y no solo del proceso: revisa la calidad antes de sacar conclusiones.
- La espera de cama y el boarding dependen sobre todo de la **ocupación de UCI**; si hay `ocupacion_uci_pct`, compáralos por tramos (< 85 %, 85–95 %, > 95 %).
