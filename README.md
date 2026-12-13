# Gemelo Digital Box Rojo

Modelo de gemelo digital (simulación de eventos discretos + fisiología simplificada) de la atención a un paciente triado **ROJO** por el Sistema de Triaje Manchester, desde la llegada a urgencias hasta la decisión de ingreso y el traslado a UCI.

Abrir `gemelo-box-rojo/index.html` en un navegador (no requiere instalación).

## Qué incluye
- **3 casos**: shock séptico, politraumatismo grave y PCR recuperada (con SCACEST o sin él).
- **Monitor en vivo**: FC, PANI/PAM, SpO₂, FR, temperatura, GCS, lactato, NEWS2, índice de shock y qSOFA, con alarmas y tendencias.
- **Cronograma (Gantt)** de actividades con esperas, recursos y predicción del resto del episodio.
- **Recursos**: enfermería de triaje y del box, médico/a de urgencias, TCAE, celador/a, intensivista, radiología y TC.
- **Indicadores**: triaje, primera valoración médica, antibiótico ≤ 60 min, TC ≤ 60 min, ECG ≤ 10 min, respuesta del intensivista, decisión de ingreso y boarding.
- **¿Y si…?**: número de enfermeras, ocupación de la UCI, respuesta del intensivista, presión asistencial, laboratorio y activación de código.
- **Monte Carlo**: distribución del tiempo hasta UCI, desglose del tiempo, cuellos de botella y cumplimiento de objetivos, con comparación frente a una referencia.

- **Datos del centro**: plantilla CSV, carga del archivo (se procesa solo en el navegador), calibración automática de esperas y probabilidades, y validación de lo simulado frente a lo real. Ver `gemelo-box-rojo/datos/README.md`.
- **Formulario de recogida** (`gemelo-box-rojo/formulario/index.html`): registro de episodios por el personal, con horas en tiempo real («Ahora»), comprobación de coherencia, indicadores por episodio y exportación al CSV del gemelo.
- **Apple Watch → Excel** (`gemelo-box-rojo/excel/`): libro `Registro_BoxRojo.xlsx` que recibe un evento por toque desde un atajo del reloj (vía Power Automate), reconstruye los episodios y calcula los indicadores. Guía en `ATAJO_APPLE_WATCH.md`.

Es un modelo docente y de mejora de procesos: los parámetros son orientativos y deben calibrarse con datos locales.
- **Skill «box-rojo»** (`.claude/skills/box-rojo/`, empaquetada en `gemelo-box-rojo/box-rojo.skill`): genera el Excel, guía el atajo, analiza los datos (indicadores y calidad) y prepara el CSV del gemelo.
