# ipcam

App para [Runik](https://github.com/nextsigner/runik) que muestra en el celular las **cámaras de un DVR** y **vibra
cuando se mueve una persona o un vehículo**. No avisa por perros ni otros animales. Está hecha en QML para Qt 6.

Runik es una aplicación de Android que abre apps hechas en QML desde GitHub.

## Probarla

1. **Instalar Runik** desde [Runik Releases](https://github.com/nextsigner/runik/releases/latest):
   - `..._arm64-v8a.apk`: celulares de 64 bits, casi todos los actuales.
   - `..._armeabi-v7a.apk`: equipos de 32 bits.
2. Conectar el celular a la misma red Wi-Fi que el DVR.
3. Abrir Runik, escribir `https://github.com/nextsigner/ipcam` y tocar **Actualizar**. La primera vez también descarga
   [runik-vision-plugin](https://github.com/nextsigner/runik-vision-plugin), el que reconoce. Hace falta la versión 1.1.0
   o más nueva.
4. Tocar **Cargar los datos del DVR**: IP, puerto, usuario y clave. O copiar una dirección completa, como
   `rtsp://usuario:clave@192.168.1.50:554/h264/ch1/main/av_stream`, y tocar **Pegar una dirección completa**.

Los datos quedan guardados solo en el celular. **No escribir la clave en el código**: el repositorio lo puede ver otra gente.

## Usarla

- **Celular vertical**: las cámaras y el menú. **Acostado**: solo las cámaras. Al tocar una se ve en grande.
- **Vigilar**: avisa cuando algo se mueve. **Dos vibraciones: una persona. Una larga: un vehículo.** La cámara queda en rojo
  diez segundos. Un auto estacionado no avisa; si arranca, sí.
- **Avisos**: elegir si avisa por personas, por vehículos o por los dos, qué cámaras avisan, y si además lo dice en voz alta.
  Las fotos quedan en `Documents/CamarasDVR`.
- Se puede bloquear el celular mientras vigila, pero no cerrar Runik. Gasta batería: conviene dejarlo enchufado.

Si en Runik está elegido el modo para no videntes, las opciones se escuchan al pasar un dedo y se eligen con doble toque
lento. **¿Qué hay?** dice lo que se ve en una cámara. También funciona con TalkBack.

Con [runik-video-plugin](https://github.com/nextsigner/runik-video-plugin), que se descarga desde **Ajustes**, la cámara en
grande se ve con mpv, que recibe mejor el video por Wi-Fi. Es opcional.

## Límites

- Puede equivocarse o no ver algo, sobre todo de noche, de lejos o si pasa muy rápido. **No reemplaza a una alarma.**
- Después de avisar por una persona en una cámara, espera 20 segundos para volver a avisar por otra en la misma. Igual con
  cada tipo de vehículo.
- Funciona dentro de la red de la casa, no desde afuera.
- Usa las direcciones `/h264/chN/subs/av_stream` para la grilla y `/h264/chN/main/av_stream` para verla en grande. Para un
  DVR de otro tipo hay que cambiarlas en la función `direccion` de `main.qml`.
