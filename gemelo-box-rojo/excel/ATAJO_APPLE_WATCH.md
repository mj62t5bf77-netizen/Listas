# Atajo de Apple Watch → Excel (Registro Box Rojo)

```
Apple Watch (atajo «Box Rojo»)
   │  1 toque por hito: hora actual + box + hito
   ▼
Power Automate (flujo con petición HTTP)
   ▼
Registro_BoxRojo.xlsx en OneDrive / SharePoint → hoja Eventos (tabla TablaEventos)
   ▼
Episodios (una fila por paciente, mismas columnas que la plantilla del gemelo)
   ▼
Indicadores (n, mediana, P90, % de cumplimiento, medianas por caso)
```

El reloj no puede escribir directamente en un Excel: el atajo envía cada evento a un flujo de Power Automate y el flujo añade la fila.

## Antes de empezar

- **Licencia**: el desencadenador «Cuando se recibe una solicitud HTTP» es **Premium** en Power Automate. Comprueba con informática que vuestra licencia lo incluye.
- **Protección de datos**: el libro no guarda ningún dato del paciente (solo box, hora e hitos), pero sigue siendo información de salud seudonimizada. Guárdalo en el OneDrive o SharePoint **institucional** y consulta al delegado de protección de datos.
- **La URL del flujo es secreta**: quien la tenga puede añadir filas. No la compartas fuera del atajo.

## 1. Subir el Excel

Sube `Registro_BoxRojo.xlsx` a OneDrive para la Empresa o SharePoint. La hoja **Eventos** ya contiene la tabla **TablaEventos**, con las columnas `fecha_hora`, `box`, `hito`, `valor`, `paciente` y `origen`.

## 2. Crear el flujo en Power Automate

1. **Crear › Flujo de nube instantáneo**. Desencadenador: **Cuando se recibe una solicitud HTTP**. En «Quién puede desencadenar el flujo» elige **Cualquiera**: la URL lleva su propia firma.
2. En el esquema JSON del cuerpo de la solicitud, pega:
   ```json
   {"type":"object","properties":{
     "fecha_hora":{"type":"string"},"box":{"type":"string"},"hito":{"type":"string"},
     "valor":{"type":"string"},"paciente":{"type":"string"},"origen":{"type":"string"}}}
   ```
3. Añade **Excel Online (Business) › Agregar una fila a una tabla** y configúrala así:
   - Ubicación y biblioteca: las del paso 1.
   - Archivo: `Registro_BoxRojo.xlsx`.
   - Tabla: `TablaEventos`.
   - **Formato de fecha y hora: ISO 8601**.
   - Asigna cada columna al campo del mismo nombre del desencadenador.
4. Añade **Respuesta** con código de estado **200**.
5. Guarda el flujo y copia la **URL HTTP POST** que aparece en el desencadenador.

## 3. Crear el atajo «Box Rojo» en el iPhone (app Atajos)

En los detalles del atajo, activa **Mostrar en el Apple Watch**.

1. **Elegir del menú** «Box», con las opciones `Box 1` y `Box 2`. Cada rama contiene solo una acción **Texto** con el nombre del box. Después del menú: **Definir variable** `box` = Resultado del menú.
   - Si solo hay un box, sustituye el menú por una acción Texto `Box 1`.
2. **Elegir del menú** «Momento», con estas opciones: Llegada · Triaje y box · Pruebas · Tratamientos · UCI · Datos.
   - Cada opción abre un submenú con los textos de la hoja **Hitos** del Excel. Cada rama contiene una acción **Texto** con la *clave*, por ejemplo `triaje_fin`.
   - Después del menú: **Definir variable** `hito` = Resultado del menú.
   - **Llegada**: el texto es `fecha_hora_llegada`. Añade además un menú «Caso» (`sepsis` / `trauma` / `pcr`) y guarda el resultado en la variable `caso`.
   - **Datos**: elige el campo (destino, código activado, enfermeras, ocupación…) y su valor con un menú, o con **Solicitar entrada (número)** para la ocupación. Guarda el campo en `hito` y el valor en `valor`.
3. **Si** `hito` es `salida_box`, `llegada_uci` o `coronariografia_inicio`: **Elegir del menú** «¿Paciente?» (`actual` / `anterior`) y guarda el resultado en la variable `paciente`.
4. **Fecha actual** › **Formatear fecha** con el formato personalizado `yyyy-MM-dd'T'HH:mm:ss`.
5. **Obtener contenido de URL**:
   - URL: la del flujo.
   - Método: **POST**.
   - Cuerpo de la solicitud: **JSON** con estos campos:

   | Clave | Valor |
   |---|---|
   | fecha_hora | Fecha formateada |
   | box | variable `box` |
   | hito | variable `hito` |
   | valor | variable `valor` (vacía si no aplica) |
   | paciente | variable `paciente` (vacía = actual) |
   | origen | `Apple Watch` |
6. **Si** `hito` es `fecha_hora_llegada`: repite el paso 5 con `hito` = `caso` y `valor` = variable `caso`.
7. **Mostrar notificación**: «✓ `hito` · `hora`».

Para tenerlo a un toque, pon el atajo como **complicación** en la esfera del reloj. También funciona con «Oye Siri, Box Rojo».

## Uso en el box

- **Paciente nuevo**: toca «Llegada» y elige el caso. Desde ese momento, todos los toques de ese box se asignan a ese paciente.
- **Error al tocar**: repite el hito con la hora buena (vale el último registro) o borra la fila en la hoja Eventos.
- **Sin conexión**: si el reloj no tiene red, el envío falla y el atajo muestra un error. En ese caso, anota la hora y escríbela después en Eventos.
- **Exportar al gemelo**: hoja Episodios › Guardar como › CSV, y cárgalo en «Datos del centro».

## Alternativa sin Power Automate Premium

Si no tenéis la licencia Premium, el atajo puede enviar los mismos campos a un formulario que vuelque en una hoja de cálculo. Por ejemplo, un formulario de Google con envío a `formResponse` y su hoja de respuestas. Después, esas filas se pegan en la hoja Eventos.

Úsalo solo si la política del centro permite ese servicio para datos de salud seudonimizados.

## Lista exacta del atajo «Box Rojo» (acción por acción)

Nombres de las acciones tal como aparecen en Atajos en español. `→ variable` significa añadir debajo **Definir variable** con ese nombre.

```
1  Texto  (vacío)                          → variable valor
2  Texto  (vacío)                          → variable paciente
3  Elegir del menú  «¿Box?»
     Box 1 ─ Texto  Box 1
     Box 2 ─ Texto  Box 2
   Finalizar menú                          → variable box
4  Elegir del menú  «¿Qué registras?»
   ├ Llegada
   │   Elegir del menú «Caso»
   │     Sepsis ─ Texto sepsis
   │     Trauma ─ Texto trauma
   │     PCR    ─ Texto pcr
   │   Finalizar menú                      → variable caso
   │   Texto fecha_hora_llegada
   ├ Triaje y box
   │   Elegir del menú
   │     Triaje: inicio        ─ Texto triaje_inicio
   │     Triaje: fin           ─ Texto triaje_fin
   │     Entrada en box        ─ Texto box_entrada
   │     1.ª valoración médica ─ Texto primera_valoracion_medica
   │   Finalizar menú
   ├ Pruebas
   │   Elegir del menú
   │     Analítica extraída    ─ Texto extraccion_analitica
   │     Gasometría resultado  ─ Texto resultado_gasometria
   │     Laboratorio resultado ─ Texto resultado_laboratorio
   │     Rx pedida             ─ Texto rx_peticion
   │     Rx hecha              ─ Texto rx_realizada
   │     TC pedida             ─ Texto tc_peticion
   │     TC entra en sala      ─ Texto tc_inicio
   │     TC sale de sala       ─ Texto tc_fin
   │     ECG                   ─ Texto ecg_12d
   │   Finalizar menú
   ├ Tratamientos
   │   Elegir del menú
   │     Antibiótico           ─ Texto antibiotico_administrado
   │     Noradrenalina         ─ Texto noradrenalina_inicio
   │     Intubación            ─ Texto intubacion
   │     Transfusión           ─ Texto transfusion_inicio
   │     Drenaje torácico      ─ Texto drenaje_toracico
   │   Finalizar menú
   ├ UCI
   │   Elegir del menú
   │     Aviso a UCI           ─ Texto aviso_intensivista
   │     Llega intensivista    ─ Texto valoracion_intensivista
   │     Decisión de ingreso   ─ Texto decision_ingreso_uci
   │     Cama pedida           ─ Texto solicitud_cama_uci
   │     Cama asignada         ─ Texto cama_uci_asignada
   │     Salida del box        ─ [¿Paciente?] + Texto salida_box
   │     Llegada a UCI         ─ [¿Paciente?] + Texto llegada_uci
   │     Coronariografía       ─ [¿Paciente?] + Texto coronariografia_inicio
   │   Finalizar menú
   │     [¿Paciente?] = Elegir del menú «¿Paciente?»
   │                      Actual   ─ Texto actual
   │                      Anterior ─ Texto anterior
   │                    Finalizar menú → variable paciente
   └ Datos
       Elegir del menú
         Destino ─ Elegir del menú: UCI / hemodinamica / quirofano / exitus / otro
                   (cada opción: Texto con ese valor) → variable valor
                   Texto destino
         Código activado ─ Elegir del menú: si / no → variable valor
                   Texto codigo_activado
         Enfermeras ─ Elegir del menú: 1 / 2 / 3 / 4 → variable valor
                   Texto enfermeras_box
         Ocupación UCI ─ Solicitar entrada (Número) «Ocupación UCI %» → variable valor
                   Texto ocupacion_uci_pct
         Corregir caso ─ Elegir del menú: sepsis / trauma / pcr → variable valor
                   Texto caso
       Finalizar menú
   Finalizar menú                          → variable hito
5  Fecha actual
6  Formatear fecha  · Personalizado: yyyy-MM-dd'T'HH:mm:ss   → variable hora
7  Obtener contenido de URL
     URL: (la URL HTTP POST del flujo)   Método: POST   Cuerpo: JSON
     fecha_hora = hora · box = box · hito = hito · valor = valor
     paciente = paciente · origen = Apple Watch
8  Si  hito  es  fecha_hora_llegada
     Obtener contenido de URL (igual que el 7, pero hito = caso y valor = caso)
   Fin si
9  Mostrar notificación  «✓ hito · hora»
```

Regla para que funcione: **la última acción de cada rama del menú es el Texto con la clave**. Así, «Resultado del menú» lleva la clave hasta el paso 4.

Pruébalo antes en el iPhone: ejecútalo, comprueba que aparece la fila en la hoja Eventos y que la hoja Episodios crea el paciente. Después, actívalo en el reloj.
