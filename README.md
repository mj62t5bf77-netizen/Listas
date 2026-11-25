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

Es un modelo docente y de mejora de procesos: los parámetros son orientativos y deben calibrarse con datos locales.

---

# Sigilo (iOS)

App de mensajería cifrada de extremo a extremo para iPhone, con texto, fotos, vídeos y audios. Ver `Sigilo/README.md`.

---

# Trino (iOS)

Identificador de sonidos de aves y animales, en directo o desde un archivo. Aprende sonidos nuevos: cada uno necesita 4 muestras coherentes y la que es distinta se elimina. Ver `Trino/README.md`.
