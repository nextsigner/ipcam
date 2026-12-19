# ipcam

App para [Runik](https://github.com/nextsigner/runik) que muestra en el celular las **cámaras de un DVR** y **vibra
cuando aparece una persona o un vehículo**. No avisa por perros ni otros animales. Está hecha en QML para Qt 6.

Runik es una aplicación de Android que abre apps hechas en QML desde GitHub.

## Probarla

1. **Instalar Runik** desde [Runik Releases](https://github.com/nextsigner/runik/releases/latest):
   - `..._arm64-v8a.apk`: celulares de 64 bits, casi todos los actuales.
   - `..._armeabi-v7a.apk`: equipos de 32 bits.
2. Conectar el celular a la misma red Wi-Fi que el DVR.
3. Abrir Runik, escribir `https://github.com/nextsigner/ipcam` y tocar **Actualizar**. La primera vez también descarga
   [runik-vision-plugin](https://github.com/nextsigner/runik-vision-plugin), el que reconoce. Hace falta la versión 1.1.0
   o más nueva, para grabar la 1.2.0 y para varias áreas la 1.3.0.
4. Tocar **Cargar los datos del DVR**: tipo, IP, puerto, usuario y clave. El puerto es el
   **RTSP**, casi siempre 554, no el de la página web ni el del servidor. O copiar una dirección completa, como
   `rtsp://usuario:clave@192.168.1.50:554/cam/realmonitor?channel=1&subtype=0`, y tocar **Pegar una dirección completa**.

Los datos quedan guardados solo en el celular. **No escribir la clave en el código**: el repositorio lo puede ver otra gente.

## Usarla

- En la grilla se ven solo las cámaras conectadas. El punto de arriba, en el medio, está **verde** si wsrun está prendido en la PC y **rojo** si no.
- **Celular vertical**: las cámaras y el menú. **Acostado**: solo las cámaras. Al tocar una se ve en grande.
- **Vigilar**: avisa cuando alguien queda a la vista alrededor de un segundo. Arriba se ve cuántas imágenes lleva revisadas. **Dos vibraciones: una persona. Una larga: un vehículo.** La cámara queda en rojo
  diez segundos. También lo describe en voz alta: *"Vereda: una persona con una mochila, cerca, a la izquierda. Se acerca"*. Un auto que ya estaba estacionado no avisa.
- Al ver una cámara en grande, su nombre aparece abajo a la izquierda. **Al tocarlo se cambia**, y los avisos usan ese nombre.
- Al ver una cámara en grande avisa solo esa. Al volver, o al bloquear el celular, avisan todas.
- **En grande** también se ven los recuadros de las personas, los vehículos y los animales que detecta, aunque Vigilar esté apagado.
- **En grande**, en las esquinas de la imagen: la flecha vuelve, el botón rojo graba, el nombre se cambia y **AUTO** hace que esa
  cámara se grabe sola cuando detecta algo, solo mientras se la está viendo en grande y aunque Vigilar esté apagado. Deslizando para los costados se cambia de cámara y dice cuál es.
- **Avisos**: elegir si avisa por personas, por vehículos o por los dos, qué cámaras avisan, y si vibra, si habla o las dos cosas.
  Las fotos quedan en `Documents/CamarasDVR`.
- **Ajustes > Imagen**: muchos DVR mandan la imagen angosta, y la gente se ve flaca. Por eso se estira a 16:9. Si alguna se ve demasiado ancha,
  elegir "como la manda el DVR".
- **Ajustes > Certeza mínima**: de 20 a 90 %, empieza en 35 %. Si no avisa, bajarla. Si avisa por cosas que no son, subirla. Mientras
  vigila, en la grilla se ve con qué porcentaje reconoce a cada uno.
- Se puede bloquear el celular mientras vigila, pero no cerrar Runik. Gasta batería: conviene dejarlo enchufado.

| Teclado | Qué hace |
|---|---|
| Escape | Lo mismo que el botón atrás de Android |
| Flechas a los costados | Cambia de cámara, viendo una en grande. Saltea las que no tienen imagen. En una foto o un video, pasa a otro |
| Suprimir | En una foto o un video, pregunta si se borra: Enter es sí y Escape es no. Después sigue con el de al lado |
| Barra espaciadora | Empieza o termina de grabar la que se está viendo |

### Áreas de detección

Viendo una cámara en grande, **ÁREAS** abre la pantalla para dibujarlas: arrastrar agrega una, tocarla la elige y el tacho la borra.
Cada cámara tiene las suyas, hasta 12, y quedan guardadas. Lo que está fuera de todas no avisa, no se graba y no se marca con
el recuadro. Una persona o un vehículo cuenta si apoya dentro de un área, o si tiene adentro la mitad de su cuerpo. Sin áreas vale
toda la imagen.

### Guardar los videos en la PC

Si en la PC está prendido [wsrun](https://github.com/nextsigner/wsrun) 1.5 o más nuevo, los videos se le mandan por el Wi-Fi y se borran del
celular, recién cuando la PC confirma que quedaron completos. Se revisa cada minuto y al terminar cada grabación. Las fotos no
se mandan.

- Usa la dirección y la clave cargadas en [wsrungui](https://github.com/nextsigner/wsrungui). Se pueden poner otras en **Ajustes > Guardar
  los videos en la PC**.
- Necesita [runik-audio-record-plugin](https://github.com/nextsigner/runik-audio-record-plugin), que trae la parte que manda archivos.
- **Avisos > Videos grabados** muestra todos, y dice de cada uno si está en el celular, en la PC, o en la PC y está apagada. Para ver uno
  de la PC se trae una copia, que se borra sola.

### Fotos y videos guardados

A la izquierda está la lista y a la derecha se ve el elegido, mitad y mitad. Se recorre con las flechas de arriba y abajo, o de a diez con Re Pág y
Av Pág. Enter, o un toque en la imagen, lo agranda, y Escape vuelve a la lista. Con el modo para no videntes o TalkBack es un menú.

Al mirar uno, deslizando o con las flechas del teclado se pasa al siguiente o al anterior, del más nuevo al más viejo. Los íconos de
arriba a la derecha son para compartirlo (WhatsApp, correo y demás) y para borrarlo. Un toque en el video lo empieza de nuevo.

### Grabaciones

Quedan en `Documents/CamarasDVR`, en MP4 y sin sonido, y se ven en **Avisos > Videos grabados**. Se graba en la mejor calidad de la
cámara y empieza uno o dos segundos después de pedirlo. Las automáticas duran mientras haya una persona a la vista, entre 20 segundos y
3 minutos, y terminan al dejar de ver esa cámara en grande. Quedan las últimas 100. Las que se graban a mano no se borran solas. Hay que
dejar que termine de guardar antes de cerrar Runik.

Si en Runik está elegido el modo para no videntes, las opciones se escuchan al pasar un dedo y se eligen con doble toque
lento. **¿Qué hay?** dice lo que se ve en una cámara. También funciona con TalkBack.

Con [runik-video-plugin](https://github.com/nextsigner/runik-video-plugin), que se descarga desde **Ajustes**, la cámara en
grande se ve con mpv, que recibe mejor el video por Wi-Fi. Es opcional.

## Si no conecta

La app prueba primero una sola vez si el DVR acepta los datos, y si no, dice el motivo. En **Ajustes > Estado de la
conexión** está el detalle, que se puede copiar: no incluye la clave.

Muchos DVR **bloquean al usuario por media hora** después de varios intentos con una clave equivocada, aunque después se ponga
la correcta. Se desbloquea esperando o reiniciando el DVR.

## Archivos

- `main.qml`: la app.
- `Servidor.qml`: la conexión firmada con wsrun, la misma de [audio-mix](https://github.com/nextsigner/audio-mix).

## Límites

- Puede equivocarse o no ver algo, sobre todo de noche, de lejos o si pasa muy rápido. **No reemplaza a una alarma.**
- Después de avisar por una persona en una cámara, espera 20 segundos para volver a avisar por otra en la misma. Igual con
  cada tipo de vehículo.
- No dice quién es la persona ni cómo está vestida. "Cerca" y "lejos" son aproximados.
- Funciona dentro de la red de la casa, no desde afuera.
- En la grilla usa la imagen chica de cada cámara (extra o substream), que tiene que estar activada en el DVR.

## Tipos de DVR

Se elige en **Ajustes > Datos del DVR > Tipo**. Al pegar una dirección completa se elige solo.

| Tipo | Imagen chica | Imagen grande |
|---|---|---|
| Dahua | `/cam/realmonitor?channel=N&subtype=1` | `/cam/realmonitor?channel=N&subtype=0` |
| Hikvision | `/Streaming/Channels/N02` | `/Streaming/Channels/N01` |
| h264/ch1 | `/h264/chN/subs/av_stream` | `/h264/chN/main/av_stream` |

Para otro, agregar un renglón a `marcas` en `main.qml`.
