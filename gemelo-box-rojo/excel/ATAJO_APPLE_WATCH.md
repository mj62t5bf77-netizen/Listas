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
