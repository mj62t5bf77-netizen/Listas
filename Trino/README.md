# Trino: identificador de sonidos de aves y animales que aprende (iOS)

App de iPhone (SwiftUI, iOS 17+) que escucha **en directo por el micrófono** o analiza **un archivo de audio**, y dice:

1. **Qué tipo de animal es** (ave, búho, paloma, perro, rana, grillo…) con el clasificador de sonidos que trae iOS (*SoundAnalysis*). Funciona sin internet y aunque la biblioteca esté vacía.
2. **Qué especie es**, comparando el sonido con tu **biblioteca de sonidos**: una base que importas y que la app va ampliando.

Todo se procesa en el iPhone y no hay dependencias externas.

## La biblioteca aprende y se verifica sola

- **Sonido desconocido**: si no se parece a nada de la biblioteca, lo indica y puedes guardarlo como especie nueva.
- **Hacen falta al menos 4 muestras.** Una especie queda «en verificación» (1/4, 2/4, 3/4) y **no se usa para reconocer** hasta tener 4 muestras coherentes entre sí.
- **Se elimina la muestra distinta.** Cada vez que se añade una muestra a una especie con 4 o más, se comparan todas entre sí. La que se aleja claramente del resto (más de 1,8 veces la distancia típica del grupo y más de 3 desviaciones) se borra. Si era la nueva, se rechaza. Si al borrarla quedan menos de 4, la especie vuelve a «en verificación».
- **Aprende al confirmar**: cuando reconoce algo puedes confirmar («sí, es esto») o corregir. La muestra se añade y pasa por la misma verificación.
- **Control de calidad**: se rechazan grabaciones con demasiado ruido de fondo (menos de 3 dB de señal/ruido) o casi sin sonido. Si una muestra nueva se parece más a otra especie, la app avisa.
- La pestaña **Historial** registra las validaciones y las muestras descartadas.

## Cómo funciona el reconocimiento

`Audio/FeatureExtractor.swift` calcula una **huella acústica** de cada sonido con Accelerate (vDSP):

1. Espectrograma (ventanas de 1024 muestras a 22,05 kHz).
2. Estimación del ruido de fondo con el 20 % de tramas más silenciosas y **resta espectral**.
3. Solo se usan las tramas con sonido; los silencios se descartan.
4. La huella combina: media y variación de los MFCC (timbre), variación de los deltas (ritmo y modulación), perfil en escala mel de 300 Hz a 10 kHz (rango de frecuencias), centroide, frecuencia dominante, ancho de banda y planitud espectral.

`Model/Matcher.swift` compara huellas con distancia euclídea. La puntuación de cada especie es la media de sus 3 muestras más cercanas. El umbral se adapta a cada especie: 1,8 veces la dispersión típica de sus muestras.

Antes de escribirlo en Swift, el algoritmo se probó en una réplica en Python con cuatro tipos de canto sintético y ruido de 3 a 20 dB:

| Prueba | Resultado |
|---|---|
| Especies conocidas bien reconocidas | 60/60 |
| Sonidos que no están, marcados como desconocidos | 15/15 |
| Grupos limpios con una muestra descartada por error | 1/24 |
| Muestras intrusas detectadas | 18/24 (las que escapan tienen muchísimo ruido) |

Con grabaciones reales los resultados dependerán de la calidad de la base. Para especies muy parecidas entre sí (varios mosquiteros, por ejemplo) este método tiene límites. El siguiente paso sería un modelo entrenado con Create ML a partir de la propia biblioteca.

## Importar una base de sonidos

En **Biblioteca → importar** puedes elegir archivos sueltos o **carpetas** (wav, mp3, m4a, aiff, caf, flac). La especie se deduce así:

- de la subcarpeta: `Base/Turdus merula/01.mp3` da «Turdus merula»;
- o del nombre del archivo: `Turdus merula - 01.mp3`, `mirlo_3.wav`, o el formato de xeno-canto `XC123456 - Common Blackbird - Turdus merula.mp3`.

Cada archivo pasa por la misma verificación de 4 muestras y descarte de la distinta. Bases con licencia libre: [xeno-canto](https://xeno-canto.org) (aves, CC) y la Fonoteca Zoológica del MNCN (consulta sus condiciones de uso).

## Abrir y ejecutar

1. Abre `Trino.xcodeproj` con **Xcode 16 o posterior**.
2. En *Signing & Capabilities* elige tu equipo y cambia el *Bundle Identifier* (`com.example.trino`).
3. Ejecuta en un iPhone real; el simulador no tiene micrófono fiable. `⌘U` lanza los tests (huellas, reconocimiento, desconocidos, regla de 4 muestras, descarte de la muestra distinta y nombres de archivo).

## Estructura

```
Trino/
  App/     TrinoApp (pestañas) y CapturedSound
  Audio/   AudioIO (lectura y conversión), FeatureExtractor (huella), AnimalClassifier (SoundAnalysis), LiveListener (micrófono)
  Model/   Matcher (reconocimiento y regla de muestra distinta), SoundLibrary (biblioteca, importación, persistencia)
  UI/      Escuchar, resultado de archivo, enseñar sonido, biblioteca, ficha de especie, historial
TrinoTests/
```
