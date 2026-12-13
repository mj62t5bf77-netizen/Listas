---
name: box-rojo
description: Registro y análisis de tiempos del box de críticos de urgencias (paciente Manchester rojo, desde el triaje hasta la decisión de ingreso y el traslado a UCI) para calibrar un gemelo digital. Genera el libro Excel de eventos que se rellena desde un atajo de Apple Watch vía Power Automate, guía la creación de ese atajo paso a paso, analiza los datos exportados (medianas, P90, % de cumplimiento de objetivos como antibiótico ≤ 60 min, ECG ≤ 10 min o boarding ≤ 60 min, por caso sepsis/trauma/PCR) con un informe de calidad, y prepara el CSV de episodios que carga el gemelo. Úsala siempre que se hable de box rojo, box vital o de críticos, triaje Manchester rojo, tiempos puerta-antibiótico/TC/ECG, boarding o espera de cama de UCI, registro de hitos con Apple Watch o Atajos, Power Automate hacia Excel, o de cargar o revisar datos reales para el gemelo digital, aunque no se nombre la skill.
---

# Box rojo: registro, análisis y datos para el gemelo

Esta skill reúne las piezas de un proyecto para medir la atención al paciente crítico (triaje Manchester rojo) en el box de urgencias y alimentar con datos reales un gemelo digital que simula el proceso hasta el ingreso en UCI. Quien la usa suele ser personal clínico, a menudo desde el móvil: responde en español, con pasos concretos y sin jerga técnica innecesaria.

Los tres casos clínicos que modela son **sepsis** (shock séptico), **trauma** (politraumatismo grave) y **pcr** (PCR recuperada). Todo gira en torno a una misma lista de 36 columnas (la plantilla del gemelo), descrita en `references/diccionario_datos.md`.

```
Apple Watch (atajo) ─► Power Automate ─► Excel «Registro_BoxRojo» (Eventos → Episodios → Indicadores)
                                              │
                         analizar.py ◄────────┘   (o CSV de episodios de cualquier otra fuente)
                              │
                  informe.md + indicadores.csv + episodios_gemelo.csv ─► gemelo («Datos del centro»)
```

## Privacidad: lo primero

Son datos de salud. Antes de tocar datos reales, ten presente por qué importa cada regla, y recuérdalas al usuario cuando venga al caso:

- **Sin identificadores**: ni nombre, NHC, DNI/NIE, CIP/TIS, teléfono, dirección ni fecha de nacimiento. El episodio se identifica por fecha-hora de llegada y box (`BR-AAAAMMDD-HHMM-Box`) o por un código seudónimo. `analizar.py` descarta columnas con nombres sospechosos y lo avisa como error; si ves otros datos identificativos en celdas de texto, no los copies en tus respuestas y pide que se retiren del origen.
- **Delegado de protección de datos y CEIm**: si los datos se van a usar para algo más que la mejora interna (publicar, investigar), hace falta su visto bueno (RGPD, LOPDGDD).
- **Almacenamiento institucional**: el Excel va en OneDrive/SharePoint de la organización, no en cuentas personales.
- **La URL del flujo de Power Automate es secreta**: quien la tenga puede añadir filas. No la pidas, no la escribas en archivos ni en el chat; si el usuario la pega, recomiéndale regenerarla.

## Qué quiere hacer el usuario

Identifica la tarea y ve a la sección correspondiente. Si pide varias, hazlas en este orden.

| Petición | Sección |
|---|---|
| «Hazme el Excel», «plantilla para registrar los tiempos» | 1. Libro Excel |
| «Atajo del reloj», «Power Automate», «no me funciona el atajo» | 2. Atajo Apple Watch |
| «Analiza estos datos», «saca los indicadores», sube un .xlsx/.csv | 3. Análisis |
| «Prepara el CSV para el gemelo», «calibrar el gemelo» | 4. CSV para el gemelo |
| «Qué datos hacen falta», «qué significa esta columna» | `references/diccionario_datos.md` |
| Dudas sobre objetivos o cómo se calcula un indicador | `references/indicadores.md` |

## 1. Libro Excel de eventos

```bash
python scripts/build_workbook.py Registro_BoxRojo.xlsx                     # vacío
python scripts/build_workbook.py Registro_BoxRojo_ejemplo.xlsx assets/ejemplo_ficticio.csv   # con 40 episodios ficticios
```

El libro tiene: **Indicadores** (objetivos editables en amarillo), **Leeme**, **Eventos** (tabla `TablaEventos`: fecha_hora, box, hito, valor, paciente, origen; la única hoja que se rellena), **Hitos** (las 35 claves y su texto en el reloj), **Calculo** y **Episodios** (fórmulas). Cada evento se asigna a la última «llegada» del mismo box; `paciente = anterior` lo asigna al paciente previo (útil para la llegada a UCI cuando ya ha entrado otro). Si un hito se repite, vale el último. Capacidad: 3000 eventos / 300 episodios.

Si necesitas valores calculados (para comprobar o mostrar), recalcula con LibreOffice (la skill `xlsx` tiene `recalc.py`); en Excel se calculan solos. Al entregarlo, explica que no se deben editar Calculo ni Episodios y que el libro debe guardarse en OneDrive/SharePoint para que Power Automate lo encuentre.

Si el usuario pide cambiar hitos o columnas, edita `scripts/build_workbook.py` (listas `COLS`, `HITOS`, `KPIS`) en lugar de retocar el .xlsx a mano: las fórmulas de Calculo/Episodios dependen de esas listas. Si añades una columna, añádela también en `scripts/analizar.py` y en el diccionario, y avisa de que el gemelo solo usa las 36 columnas de la plantilla.

## 2. Atajo de Apple Watch + Power Automate

Lee `references/atajo_apple_watch.md` y adapta lo necesario a lo que pregunte (no lo vuelques entero si solo pregunta un paso). Puntos que suelen generar dudas:

- Hace falta Power Automate con conector **Premium** (desencadenador «Cuando se recibe una solicitud HTTP»). Si no lo tienen, la guía describe la alternativa con Google Forms, o pueden usar el formulario web del proyecto.
- La fecha debe ir en ISO 8601 (`yyyy-MM-dd'T'HH:mm:ss`) y el libro debe estar en OneDrive/SharePoint, con la tabla `TablaEventos`.
- Los menús del atajo usan el texto de la hoja Hitos, pero lo que se envía es la **clave** (p. ej. `antibiotico_administrado`).
- Para «Salida del box», «Llegada a UCI» y «Coronariografía» el atajo pregunta si es el paciente actual o el anterior.

Para diagnosticar fallos: pide la fila que llegó (o que no llegó) a Eventos y revisa formato de fecha, nombre exacto de la clave, nombre del box (mismo texto siempre, p. ej. «Box 1») y que exista una «llegada» previa en ese box.

## 3. Análisis de datos exportados

```bash
python scripts/analizar.py ENTRADA [--salida CARPETA] [--objetivos kpi_triaje_antibiotico=45,...]
```

`ENTRADA` puede ser el libro Registro (lee Eventos y reconstruye los episodios con la misma lógica que las fórmulas, así que no importa si el archivo no se recalculó), un CSV de eventos, o un CSV/xlsx de episodios con las columnas de la plantilla (separador `;`, `,` o tabulador; UTF-8 o Windows-1252; fechas `AAAA-MM-DD HH:MM` o `DD/MM/AAAA HH:MM`). Genera `informe.md`, `indicadores.csv` y `episodios_gemelo.csv`.

Después de ejecutarlo:

1. Lee `informe.md` y preséntalo resumido: número de episodios y casos, la tabla de indicadores y lo más relevante de calidad. Destaca los indicadores con % de cumplimiento bajo y los de n < 10 (poco fiables).
2. Interpreta con prudencia clínica: una mediana fuera de objetivo puede deberse a cómo se registra (p. ej. «1.ª valoración» anotada tarde) y no solo al proceso. Señala hipótesis, no conclusiones.
3. Los errores de calidad (fechas imposibles, hitos desconocidos, eventos sin llegada, columnas identificativas) conviene corregirlos en el origen; da la lista concreta de filas.
4. Si el usuario tiene objetivos propios, pásalos con `--objetivos`.

Si el archivo tiene columnas con otros nombres (exportación del sistema de urgencias), haz primero un mapeo a las claves del diccionario, muéstraselo al usuario para que lo confirme y guarda un CSV intermedio con los nombres correctos antes de analizar. No inventes horas que falten: una celda vacía significa «no ocurrió o no consta».

Si el usuario prefiere ver el resultado como gráfico o página, puedes construirlo a partir de `indicadores.csv` y `episodios_gemelo.csv`; los datos siguen siendo seudónimos, pero no los publiques en sitios abiertos.

## 4. CSV para el gemelo

`episodios_gemelo.csv` (de `analizar.py`) ya está en el formato exacto: 36 columnas en el orden de `assets/plantilla_episodios.csv`, separador `;`, fechas `AAAA-MM-DD HH:MM`. Se carga en la sección **«Datos del centro»** del gemelo digital (`gemelo-box-rojo/index.html` del repositorio, abierto como artifact), que ajusta distribuciones triangulares por tramo (con ≥ 5 valores), la espera de cama frente a la ocupación de UCI (con ≥ 10 episodios con `ocupacion_uci_pct`) y compara medianas y P90 simulados con los reales. Para que la calibración sea útil hacen falta idealmente 100–200 episodios por caso; con menos, avisa de que el ajuste será orientativo.

El gemelo descarta para calibrar los episodios cuyo destino no es UCI, pero conviene incluirlos: cuentan en el informe.

## Archivos de la skill

- `scripts/build_workbook.py`: genera el libro Excel.
- `scripts/analizar.py`: indicadores, calidad y CSV para el gemelo (solo biblioteca estándar + openpyxl para .xlsx).
- `references/atajo_apple_watch.md`: guía completa del atajo y del flujo, con la lista acción por acción.
- `references/diccionario_datos.md`: las 36 columnas, cómo rellenarlas y qué calibra el gemelo.
- `references/indicadores.md`: definición, objetivo y fuente de cada indicador.
- `assets/plantilla_episodios.csv`, `assets/ejemplo_ficticio.csv`: plantilla y 96 episodios inventados (con una fecha inválida y un intervalo incoherente a propósito) para probar.
