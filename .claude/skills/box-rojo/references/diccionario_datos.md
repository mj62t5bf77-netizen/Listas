# Datos del centro para calibrar el gemelo

## Archivos

- `plantilla_episodios.csv`: cabecera y tres filas de muestra (una por caso). Borra las filas de muestra antes de rellenarla.
- `ejemplo_ficticio.csv`: 96 episodios **inventados** para probar la carga. Incluye a propósito una fecha no válida y un intervalo incoherente para ver el informe de calidad.

## Cómo se rellena

- Una fila por episodio de paciente triado como rojo con sospecha de ingreso en UCI. Incluid también los que acabaron en quirófano, hemodinámica o exitus: se descartan de la calibración, pero quedan contados en el informe.
- Separador `;` (también se aceptan `,` y tabulador). Codificación UTF-8 o Windows-1252.
- Fechas y horas completas: `AAAA-MM-DD HH:MM` o `DD/MM/AAAA HH:MM`. Una celda vacía significa que no ocurrió o que no consta.
- Datos **seudonimizados**: ni NHC, ni DNI, ni nombre. Conviene contar con el visto bueno del CEIm y del delegado de protección de datos.

## Diccionario

| Columna | Contenido | Uso | Formato |
|---|---|---|---|
| `episodio_id` | Identificador seudonimizado del episodio. Nunca NHC, DNI ni nombre | Obligatoria | texto o número |
| `caso` | sepsis | trauma | pcr (shock séptico, politraumatismo grave, PCR recuperada) | Obligatoria | texto o número |
| `fecha_hora_llegada` | Hora de admisión en urgencias | Obligatoria | AAAA-MM-DD HH:MM |
| `triaje_inicio` | Inicio del triaje Manchester | Recomendada | AAAA-MM-DD HH:MM |
| `triaje_fin` | Fin del triaje (asignación del nivel) | Recomendada | AAAA-MM-DD HH:MM |
| `nivel_triaje` | Nivel Manchester asignado (1 = rojo) | Opcional | texto o número |
| `diagrama_mts` | Diagrama de presentación usado | Opcional | texto o número |
| `discriminador_mts` | Discriminador que asignó el nivel | Opcional | texto o número |
| `box_entrada` | Entrada en el box de críticos | Recomendada | AAAA-MM-DD HH:MM |
| `primera_valoracion_medica` | Primera valoración médica registrada | Recomendada | AAAA-MM-DD HH:MM |
| `extraccion_analitica` | Extracción de la analítica | Recomendada | AAAA-MM-DD HH:MM |
| `resultado_gasometria` | Resultado de la gasometría o lactato | Opcional | AAAA-MM-DD HH:MM |
| `resultado_laboratorio` | Validación del resultado de laboratorio | Recomendada | AAAA-MM-DD HH:MM |
| `rx_peticion` | Petición de Rx portátil | Opcional | AAAA-MM-DD HH:MM |
| `rx_realizada` | Realización de la Rx | Opcional | AAAA-MM-DD HH:MM |
| `tc_peticion` | Petición de TC | Opcional | AAAA-MM-DD HH:MM |
| `tc_inicio` | Inicio de la TC (entrada en la sala) | Opcional | AAAA-MM-DD HH:MM |
| `tc_fin` | Fin de la TC (salida de la sala) | Opcional | AAAA-MM-DD HH:MM |
| `antibiotico_administrado` | Administración de la primera dosis de antibiótico (sepsis) | Recomendada | AAAA-MM-DD HH:MM |
| `noradrenalina_inicio` | Inicio de la noradrenalina | Opcional | AAAA-MM-DD HH:MM |
| `intubacion` | Intubación orotraqueal | Opcional | AAAA-MM-DD HH:MM |
| `transfusion_inicio` | Inicio de la transfusión (trauma) | Opcional | AAAA-MM-DD HH:MM |
| `drenaje_toracico` | Colocación del drenaje torácico (trauma) | Opcional | AAAA-MM-DD HH:MM |
| `ecg_12d` | ECG de 12 derivaciones (PCR) | Recomendada | AAAA-MM-DD HH:MM |
| `aviso_intensivista` | Aviso o interconsulta al intensivista | Recomendada | AAAA-MM-DD HH:MM |
| `valoracion_intensivista` | Valoración presencial por el intensivista | Recomendada | AAAA-MM-DD HH:MM |
| `decision_ingreso_uci` | Decisión de ingreso en UCI | Recomendada | AAAA-MM-DD HH:MM |
| `solicitud_cama_uci` | Solicitud de cama a UCI | Recomendada | AAAA-MM-DD HH:MM |
| `cama_uci_asignada` | Cama de UCI confirmada | Recomendada | AAAA-MM-DD HH:MM |
| `salida_box` | Salida física del box | Recomendada | AAAA-MM-DD HH:MM |
| `llegada_uci` | Llegada a UCI | Recomendada | AAAA-MM-DD HH:MM |
| `coronariografia_inicio` | Inicio de la coronariografía (PCR con SCACEST) | Opcional | AAAA-MM-DD HH:MM |
| `destino` | UCI | hemodinamica | quirofano | exitus | otro | Recomendada | texto o número |
| `codigo_activado` | si | no (código sepsis, trauma o infarto, o prealerta) | Opcional | texto o número |
| `enfermeras_box` | Número de enfermeras asignadas al box en ese turno | Opcional | texto o número |
| `ocupacion_uci_pct` | Ocupación de la UCI (%) al solicitar la cama | Recomendada | texto o número |

## Qué calibra el gemelo

| Parámetro del modelo | Intervalo de los datos |
|---|---|
| Espera y duración del triaje | llegada → inicio del triaje → fin del triaje |
| Ubicación en box | fin del triaje → entrada en box |
| Tiempo hasta el antibiótico (sepsis) | entrada en box → antibiótico |
| Laboratorio | extracción → resultado |
| Rx y TC | petición → realización; inicio → fin de la TC |
| Respuesta del intensivista | aviso → valoración |
| Espera de cama (ajustada a la ocupación si hay ≥ 10 episodios con `ocupacion_uci_pct`) | solicitud (o decisión) → cama asignada |
| Preparación y traslado | cama asignada → salida del box → llegada a UCI |
| Probabilidad de hemoneumotórax (trauma) y de SCACEST (PCR) | % con drenaje torácico o coronariografía |

Cada intervalo se ajusta a una distribución triangular (P5, moda estimada, P95) si hay al menos 5 valores. Se excluyen intervalos negativos o de más de 24 h.
Después, el gemelo compara las medianas y los P90 simulados con los reales para cada indicador y marca las diferencias de más del 20 %.
