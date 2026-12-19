import QtQuick
import QtCore
import QtMultimedia
import Qt.labs.folderlistmodel
import unik.UnikQProcess 1.0

// Cámaras de un DVR por RTSP, con aviso cuando se mueve una persona o un vehículo. Se abre con Runik.
// Con el celular vertical: la grilla y el menú. Acostado: solo las cámaras, y un toque agranda una.
//  - Con el modo para no videntes de Runik: al pasar un dedo dice lo que hay y el doble toque elige.
Window {
    id: app
    visible: true
    width: 540
    height: 960
    visibility: Qt.platform.os === 'android' ? Window.FullScreen : Window.Windowed
    title: "Cámaras"
    color: 'black'

    readonly property string pluginVision: "runik-vision-plugin"   // reconoce personas y vehículos
    readonly property string pluginVideo: "runik-video-plugin"     // opcional: para ver una cámara en grande
    readonly property int msDobleToque: 1200      // igual que en paula-fitness
    readonly property int fs: Math.min(width, height) * 0.06
    readonly property real fb: fs * 0.5           // los botones sobre la imagen
    readonly property bool hayTalkback: typeof accesibilidad !== 'undefined' && accesibilidad.talkback === true
    readonly property bool explorar: runik.noVidente && !hayTalkback
    readonly property bool conVozSiempre: runik.noVidente || hayTalkback
    readonly property bool acostado: width > height
    readonly property bool enFrente: Qt.application.state === Qt.ApplicationActive
    readonly property bool hayDvr: cfg.ip !== ''
    readonly property bool conArchivo: pagina === 'foto' || pagina === 'video'      // mirando algo guardado
    // Fotos y videos: la lista a la izquierda y lo elegido a la derecha. Con voz sigue el menú de siempre, que se explora con el dedo
    readonly property bool conLista: !conVozSiempre && (pagina === 'alertas' || pagina === 'videos')
    readonly property bool conGuardado: conArchivo || conLista
    readonly property bool enVideo: pagina === 'video' || pagina === 'videos' && !conVozSiempre
    readonly property bool soloImagen: acostado && !conVozSiempre && (conArchivo || hayDvr && acceso !== 'mal' && (enCamara || pagina === 'inicio' && !menuAcostado))

    property bool listo: false                    // ya se sabe qué plugins hay: se pueden abrir las cámaras
    property bool conVision: false
    property bool conAreas: false                 // 1.3 o más nuevo: el plugin sabe de varias áreas
    property bool conGrabar: false                // el plugin de visión es 1.2 o más nuevo
    property bool hayVideo: false
    property bool bajando: false
    property string pagina: 'inicio'
    property int hoja: 0
    property int marcada: -1                      // lo último que se dijo: 0 el texto, 1 en adelante las opciones
    property string mensaje: ''
    property bool menuAcostado: false
    property bool vigilando: false
    property int actual: 0                        // la cámara que se ve en grande
    property string foto: ''
    property string campo: ''                     // lo que se está escribiendo
    property string ultimaAlerta: ''
    property string ultimoVisto: ''               // aunque no haya avisado
    property int revisadas: 0
    property var mpv: null
    property bool mpvFallo: false
    property bool mpvAnduvo: false
    property string grande: ''                    // la dirección que abre el reproductor de Qt
    readonly property string carpetaFotos: '' + StandardPaths.writableLocation(StandardPaths.DocumentsLocation) + '/CamarasDVR'

    // El modo elegido en Runik (Main.qml, Settings "apps")
    Settings { id: runik; property bool noVidente: false }
    Settings {
        id: cfg
        category: 'runik_ipcam'
        property string ip: ''
        property int puerto: 554
        property string usuario: 'admin'
        property string clave: ''
        property int cantidad: 8
        property string marca: 'Dahua'
        property string nombres: '{}'
        property string sinVigilar: ','           // cámaras que no avisan: ",2,5,"
        property string avisar: 'personas y vehículos'
        property bool vibrar: true
        property int certeza: 35                  // por ciento. Lo que el detector ve con menos, no cuenta
        property string voz: ''                   // 'no': solo vibra
        property string areas: '{}'               // por cámara: {"4": [[x, y, ancho, alto], ...]}, de 0 a 1
        property bool ancha: true                 // estirar a 16:9: muchos DVR mandan la imagen angosta
        property bool mandarPc: true              // pasar los videos a la PC y borrarlos del celular
        property string pcDireccion: ''           // vacío: lo que está cargado en wsrungui
        property string pcClave: ''
        property string enPc: '[]'                // los videos que ya están en la PC, para mostrarlos aunque esté apagada
        property string temporal: ''              // el que se bajó de la PC para mirarlo
        property string autoGrabar: ','           // cámaras que se graban solas al detectar: ",2,5,"
    }
    Settings {                          // lo ya cargado en wsrungui sirve también acá (solo se lee)
        id: cfgWsrun
        category: 'runik-wsrungui'
        property string servidor: 'ws://192.168.1.12:8765'
        property string clave: ''
    }
    readonly property bool enCamara: pagina === 'ver' || pagina === 'areas'        // una cámara en grande
    // Mirando una cámara en grande, avisa solo esa. Con el celular bloqueado o en otra app, vuelven a avisar todas
    readonly property int soloEsta: enFrente && (enCamara || pagina === 'escribir' && campo === 'nombre') ? actual : -1
    onSoloEstaChanged: if (soloEsta >= 0) {       // lo de las otras que faltaba decir ya no interesa
        cola = []
        tCola.stop()
        if (vigilando && typeof accesibilidad !== 'undefined') accesibilidad.callar()
    }
    // El lugar de la imagen dentro de un ancho y alto: el más grande de 16:9, o todo
    function lugar(w, h) {
        if (!cfg.ancha || w <= 0 || h <= 0) return Qt.rect(0, 0, w, h)
        const a = Math.min(w, h * 16 / 9), b = a * 9 / 16
        return Qt.rect((w - a) / 2, (h - b) / 2, a, b)
    }
    readonly property bool conVoz: cfg.voz !== 'no'
    // Dónde está cada cámara en el DVR. c: cámara, desde 1. g: en grande
    readonly property var marcas: [
        { n: 'Dahua', es: /\/cam\/realmonitor/i, f: function (c, g) { return '/cam/realmonitor?channel=' + c + '&subtype=' + (g ? 0 : 1) } },
        { n: 'Hikvision', es: /\/Streaming\/Channels\//i, f: function (c, g) { return '/Streaming/Channels/' + c + (g ? '01' : '02') } },
        { n: 'h264/ch1', es: /\/h-?264\/ch/i, f: function (c, g) { return '/h264/ch' + c + '/' + (g ? 'main' : 'subs') + '/av_stream' } }]
    readonly property var cantidades: [1, 2, 4, 6, 8, 9, 16]
    // "tren": así ve el detector a las camionetas y furgones de cerca. Se las llama camioneta
    readonly property var avisos: [
        { n: 'personas y vehículos', l: ['personas', 'auto', 'moto', 'colectivo', 'camión', 'bicicleta', 'tren'] }, { n: 'solo personas', l: ['personas'] },
        { n: 'solo vehículos', l: ['auto', 'moto', 'colectivo', 'camión', 'bicicleta', 'tren'] }]
    readonly property var campos: ({
        ip: 'Dirección IP del DVR, por ejemplo 192.168.1.50',
        puerto: 'Puerto RTSP. Casi siempre es 554. No es el de la página web ni el del servidor',
        usuario: 'Usuario del DVR',
        clave: 'Clave del DVR',
        nombre: 'Nombre de la cámara, por ejemplo Vereda',
        pcDireccion: 'Dirección de la PC, por ejemplo 192.168.1.12. Vacía: la de wsrungui',
        pcClave: 'Clave de wsrun. Vacía: la de wsrungui' })

    Component.onCompleted: Qt.callLater(cargar)
    Component.onDestruction: if (typeof dispositivo !== 'undefined') { dispositivo.segundoPlano(false); dispositivo.pantallaEncendida = false }
    // El Escape del teclado hace lo mismo que el botón atrás de Android
    Shortcut { sequence: 'Escape'; onActivated: app.close() }
    Shortcut { sequence: 'Right'; enabled: app.pagina === 'ver' || app.conGuardado; onActivated: app.pasar(1) }
    Shortcut { sequence: 'Left'; enabled: app.pagina === 'ver' || app.conGuardado; onActivated: app.pasar(-1) }
    // Suprimir pregunta si se borra la foto o el video. Ahí, Enter es sí y Escape es no
    // En la lista de fotos o videos. Enter lo agranda
    Shortcut { sequence: 'Down'; enabled: app.conGuardado; onActivated: app.pasar(1) }
    Shortcut { sequence: 'Up'; enabled: app.conGuardado; onActivated: app.pasar(-1) }
    Shortcut { sequence: 'PgDown'; enabled: app.conLista; onActivated: app.pasar(10) }
    Shortcut { sequence: 'PgUp'; enabled: app.conLista; onActivated: app.pasar(-10) }
    Shortcut { sequences: ['Return', 'Enter']; enabled: app.conLista; autoRepeat: false; onActivated: app.agrandar() }
    Shortcut { sequence: 'Delete'; enabled: app.conGuardado; autoRepeat: false; onActivated: app.preguntarBorrar(true) }
    Shortcut { sequences: ['Return', 'Enter']; enabled: app.pagina === 'borrar'; autoRepeat: false; onActivated: app.borrarGuardado() }
    Shortcut { sequence: 'Space'; enabled: app.pagina === 'ver'; autoRepeat: false; onActivated: app.alternarGrabar() }
    // Qt.quit() también pregunta acá: si se le dice que no, no sale
    onClosing: (c) => { if (!saliendo && (pagina !== 'inicio' || menuAbierto)) { c.accepted = false; atras() } }

    // ---------- Plugins ----------
    function cargar() {
        if (typeof plugins === 'undefined') { listo = true; avisar("Esta versión de Runik no carga plugins: se ven las cámaras, pero no avisa."); return }
        hayVideo = plugins.descargado(pluginVideo)
        borrarTemporal()
        plugins.instalado.connect(function (nombre, ok, error) {
            bajando = false
            if (nombre === pluginRed) { avisar(ok ? 'Listo' : error); if (ok) revisarPc(); return }
            if (nombre === pluginVideo) {
                hayVideo = ok
                avisar(ok ? 'Listo. Las cámaras en grande usan el plugin de video' : error)
                return
            }
            if (nombre !== pluginVision) return
            if (listo) { avisar(ok ? 'Descargado. Para usarlo, cerrá Runik y volvé a abrirlo' : error); return }
            if (ok) usarVision(); else { listo = true; avisar(error) }
        })
        if (plugins.descargado(pluginVision)) {
            if (plugins.cargar(pluginVision)) usarVision()
            else { listo = true; avisar(plugins.error) }
        } else {
            bajando = true
            avisar('Descargando el plugin que reconoce personas y vehículos. Es la primera vez nada más.')
            plugins.instalar(pluginVision)
        }
    }
    function usarVision() {
        const p = ('' + plugins.version(pluginVision)).split('.').map(function (x) { return parseInt(x) || 0 })
        conVision = p[0] > 1 || p[0] === 1 && p[1] >= 1
        conGrabar = p[0] > 1 || p[0] === 1 && p[1] >= 2
        conAreas = p[0] > 1 || p[0] === 1 && p[1] >= 3
        listo = true
        mensaje = ''
        if (!conVision) avisar('Para avisar hace falta una versión más nueva de ' + pluginVision + '. Está en Ajustes')
        else tDecir.restart()
    }

    // ---------- Voz ----------
    function hablar(t) {
        if (typeof accesibilidad === 'undefined' || t === '') return
        if (hayTalkback) accesibilidad.anunciar(t)
        else accesibilidad.decir(t)
    }
    function leer(t) { if (conVozSiempre) hablar(t) }
    function avisar(t) { mensaje = t; leer(t) }

    // ---------- DVR ----------
    function direccion(n, enGrande) {       // n: desde 0
        const c = encodeURIComponent
        return 'rtsp://' + c(cfg.usuario) + ':' + c(cfg.clave) + '@' + cfg.ip + ':' + cfg.puerto
             + (marcas.find(function (x) { return x.n === cfg.marca }) || marcas[0]).f(n + 1, enGrande)
    }
    // De una dirección completa saca la marca, la IP, el puerto, el usuario y la clave
    function tomarDireccion(t) {
        const m = /^rtsp:\/\/(?:([^:@\/]*):(.*)@)?([A-Za-z0-9.-]+)(?::(\d+))?(?:\/|$)/i.exec(('' + t).trim())
        if (!m) return false
        const d = function (x) { try { return decodeURIComponent(x) } catch (e) { return x } }
        const marca = marcas.find(function (x) { return x.es.test(t) })
        if (marca) cfg.marca = marca.n
        cfg.ip = m[3]
        cfg.puerto = m[4] ? parseInt(m[4]) : 554
        if (m[1] !== undefined) { cfg.usuario = d(m[1]); cfg.clave = d(m[2]) }
        return true
    }
    function nombreCam(n) {
        let o = {}
        try { o = JSON.parse(cfg.nombres) } catch (e) { }
        return o[n] || 'Cámara ' + (n + 1)
    }
    function seVigila(n) { return cfg.sinVigilar.indexOf(',' + n + ',') < 0 }
    function alternarVigilada(n) {
        cfg.sinVigilar = seVigila(n) ? cfg.sinVigilar + n + ',' : cfg.sinVigilar.replace(',' + n + ',', ',')
    }
    function guardarCampo(t) {
        t = ('' + t).trim()
        if (campo === 'ip') {
            if (t.indexOf('://') > 0) { if (!tomarDireccion(t)) { avisar('Esa dirección no es de un DVR'); return } }
            else if (!/^[A-Za-z0-9.-]+$/.test(t)) { avisar('La dirección IP lleva números y puntos'); return }
            else cfg.ip = t
        } else if (campo === 'puerto') {
            const p = parseInt(t)
            if (!(p > 0 && p < 65536)) { avisar('El puerto es un número'); return }
            cfg.puerto = p
        } else if (campo === 'nombre') {
            let o = {}
            try { o = JSON.parse(cfg.nombres) } catch (e) { }
            if (t === '') delete o[actual]; else o[actual] = t
            cfg.nombres = JSON.stringify(o)
        } else cfg[campo] = t
        Qt.inputMethod.hide()
        ir(campo === 'nombre' ? 'ver' : deLaPc(campo) ? 'pc' : 'dvr')
    }
    function deLaPc(c) { return c === 'pcDireccion' || c === 'pcClave' }
    function escribir(c) { campo = c; ir('escribir') }

    // ---------- Entrar al DVR ----------
    // Antes de abrir las cámaras se prueba una sola vez si el DVR acepta los datos. Muchos DVR bloquean al usuario
    // por media hora después de unos pocos intentos con una clave equivocada, y acá serían 8 cámaras insistiendo.
    property string acceso: ''                    // '', 'probando', 'ok' o 'mal'
    property string motivo: ''
    property string probado: ''                   // con qué datos se probó
    property string formato: ''                   // cómo viene el video: H264, H265
    property string ultimoError: ''               // lo último que dijo el reproductor
    property int paso: 0                          // 1: sin clave, 2: con clave
    property string recibido: ''
    property string credencial: ''
    readonly property bool editando: pagina === 'dvr' || pagina === 'escribir' && campo !== 'nombre' && !deLaPc(campo)
    readonly property string datos: [cfg.marca, cfg.ip, cfg.puerto, cfg.usuario, cfg.clave].join('\n')
    readonly property bool paraProbar: listo && enFrente && hayDvr && !editando && datos !== probado
    onParaProbarChanged: if (paraProbar) tProbar.restart()
    onDatosChanged: { acceso = ''; motivo = ''; formato = ''; ultimoError = ''; nc.upkill(); tEspera.stop(); tOtra.stop(); otraVez = false }
    Timer { id: tProbar; interval: 300; onTriggered: if (app.paraProbar) app.probar() }
    // Sin contestar no hubo intento de entrar: se puede insistir. Con la clave rechazada, no.
    Timer { id: tInsistir; interval: 20000; onTriggered: if (app.acceso === 'mal' && app.enFrente && !app.editando) app.probar() }
    Timer { id: tEspera; interval: 9000; onTriggered: app.terminarPrueba(false, 'El DVR no contesta en ' + cfg.ip + ', puerto ' + cfg.puerto + '. Revisá la IP, el puerto y que el celular esté en el mismo Wi-Fi', app.paso !== 2) }
    UnikQProcess {
        id: nc
        onLogDataChanged: app.llego(logData)
        onFinished: {
            app.ncAbierto = false
            if (app.ncPendiente) app.lanzarNc()
            else app.seCorto()
        }
    }
    function recurso() {
        return 'rtsp://' + cfg.ip + ':' + cfg.puerto + (marcas.find(function (x) { return x.n === cfg.marca }) || marcas[0]).f(1, false)
    }
    function probar() {
        probado = datos
        tInsistir.stop()
        if (cfg.clave === '' || cfg.usuario === '') { terminarPrueba(false, 'Falta ' + (cfg.clave === '' ? 'la clave' : 'el usuario') + ' del DVR', false); return }
        acceso = 'probando'
        motivo = ''
        credencial = ''
        paso = 1
        abrirNc()
    }
    property bool ncAbierto: false
    property bool ncPendiente: false              // arranca cuando termine de cerrarse el anterior
    function abrirNc() {
        recibido = ''
        if (ncAbierto) { ncPendiente = true; nc.upkill() }
        else lanzarNc()
    }
    function lanzarNc() {
        ncPendiente = false
        if (acceso !== 'probando') return
        tEspera.restart()
        ncAbierto = nc.iniciar('/system/bin/nc', ['-w', '7', cfg.ip, '' + cfg.puerto])
        if (ncAbierto) pedir()
        else { ultimoError = 'no se pudo probar antes (nc)'; terminarPrueba(true, '', false) }
    }
    // Algunos DVR cortan después de pedir la clave: se abre otra conexión, una sola vez
    Timer { id: tOtra; interval: 2500; onTriggered: app.reabrir() }
    function pedir() {        // runWrite agrega el último salto de línea
        nc.runWrite('DESCRIBE ' + recurso() + ' RTSP/1.0\r\nCSeq: ' + paso + '\r\nAccept: application/sdp\r\nUser-Agent: Runik\r\n'
                    + (credencial !== '' ? 'Authorization: ' + credencial + '\r\n' : '') + '\r')
    }
    function llego(t) {
        if (acceso !== 'probando' || ncPendiente) return
        recibido += t
        if (/^(nc|netcat|toybox):/m.test(recibido)) {
            const no = /refused/i.test(recibido)
            terminarPrueba(false, no ? 'Hay un equipo en ' + cfg.ip + ', pero el puerto ' + cfg.puerto + ' está cerrado. Revisá el puerto RTSP en el DVR'
                                     : 'No se llega a ' + cfg.ip + '. Revisá la IP y que el celular esté en el mismo Wi-Fi que el DVR', true)
            return
        }
        const fin = recibido.indexOf('\r\n\r\n')
        if (fin < 0) return
        const largo = /^Content-Length: *(\d+)/im.exec(recibido)
        if (largo && recibido.length < fin + 4 + parseInt(largo[1])) return
        const r = recibido
        recibido = ''
        const m = /^RTSP\/1\.\d (\d+) *([^\r\n]*)/.exec(r)
        if (!m) { terminarPrueba(false, 'En el puerto ' + cfg.puerto + ' contesta otra cosa, no las cámaras. Tiene que ser el puerto RTSP, casi siempre 554', true); return }
        const c = parseInt(m[1])
        if (c === 401 && paso === 1) {
            credencial = firmar(r)
            if (credencial !== '') { paso = 2; tOtra.restart(); pedir(); return }
        }
        if (c === 401) { terminarPrueba(false, 'El DVR rechazó el usuario o la clave, o bloqueó al usuario por muchos intentos. Para desbloquearlo, esperá media hora o reinicialo. No se insiste solo', false); return }
        if (c === 403) { terminarPrueba(false, 'El DVR no le da permiso al usuario ' + cfg.usuario + ' para ver las cámaras, o lo bloqueó. Código 403 ' + m[2], false); return }
        const v = /^a=rtpmap:\d+ (H26\d)/im.exec(r)
        formato = v ? v[1].toUpperCase() : ''
        if (c !== 200) ultimoError = 'cámara 1: ' + c + ' ' + m[2]      // puede no estar conectada: que prueben las demás
        terminarPrueba(true, '', false)
    }
    property bool otraVez: false
    function reabrir() {
        if (acceso !== 'probando' || paso !== 2 || recibido !== '' || otraVez) return
        otraVez = true
        abrirNc()
    }
    function seCorto() {
        if (acceso !== 'probando') return
        if (paso === 2 && !otraVez) reabrir()
        else terminarPrueba(false, paso === 2 ? 'El DVR corta la conexión después de recibir la clave'
                                              : 'No se puede entrar a ' + cfg.ip + ', puerto ' + cfg.puerto + '. Revisá los dos, y que el celular esté en el mismo Wi-Fi', paso !== 2)
    }
    function terminarPrueba(ok, porque, insistir) {
        tEspera.stop()
        tOtra.stop()
        otraVez = false
        acceso = ok ? 'ok' : 'mal'
        motivo = porque
        nc.upkill()
        if (!ok) { leer(porque); if (insistir) tInsistir.restart() }
    }
    // La respuesta al pedido de clave del DVR (RFC 2617)
    function firmar(r) {
        const b = /^WWW-Authenticate: *Digest (.*)$/im.exec(r)
        if (!b) return /^WWW-Authenticate: *Basic/im.test(r) ? 'Basic ' + Qt.btoa(cfg.usuario + ':' + cfg.clave) : ''
        const v = function (k) { const x = new RegExp('(?:^|[ ,])' + k + '="?([^",\r]*)"?', 'i').exec(b[1]); return x ? x[1] : '' }
        const a1 = Qt.md5(cfg.usuario + ':' + v('realm') + ':' + cfg.clave)
        const a2 = Qt.md5('DESCRIBE:' + recurso())
        const qop = /(^|[ ,"])auth($|[ ,"])/.test((/qop="([^"]*)"/i.exec(b[1]) || ['', ''])[1])
        const resp = qop ? Qt.md5(a1 + ':' + v('nonce') + ':00000001:72756e696b:auth:' + a2) : Qt.md5(a1 + ':' + v('nonce') + ':' + a2)
        return 'Digest username="' + cfg.usuario + '", realm="' + v('realm') + '", nonce="' + v('nonce') + '", uri="' + recurso() + '", response="' + resp + '"'
             + (v('opaque') !== '' ? ', opaque="' + v('opaque') + '"' : '') + (qop ? ', qop=auth, nc=00000001, cnonce="72756e696b"' : '')
    }
    // Para la pantalla Estado: sin la clave
    function estado() {
        let n = 0, leidas = 0, falla = '', ms = 0
        for (let i = 0; i < camaras.count; i++) {
            const c = camaras.itemAt(i)
            if (!c) continue
            if (c.seVe) n++
            if (c.lee) leidas++
            if (c.vision && c.vision.error !== '') falla = c.vision.error
            if (c.vision) ms = Math.max(ms, c.vision.milisegundos)
        }
        return 'DVR ' + cfg.marca + ' en ' + cfg.ip + ', puerto ' + cfg.puerto + '. '
             + (acceso === 'ok' ? 'Aceptó los datos. ' : acceso === 'probando' ? 'Probando. ' : motivo !== '' ? motivo + '. ' : 'Sin probar. ')
             + (formato !== '' ? 'Video ' + formato + '. ' : '') + 'Cámaras con imagen: ' + n + ' de ' + cfg.cantidad + '. '
             + (ultimoError !== '' ? 'Último error: ' + ultimoError + '. ' : '') + (!conVision ? 'Sin plugin de visión.'
                : 'Plugin de visión ' + plugins.version(pluginVision) + (falla !== '' ? ', error: ' + falla : '') + '. Vigilar: ' + (vigilando ? 'sí, ' + revisadas + ' imágenes revisadas' : 'no')
                + '. Cámaras que puede leer: ' + leidas + '. Certeza mínima: ' + cfg.certeza + ' %. Tarda ' + ms + ' milisegundos. Último visto: ' + (ultimoVisto || 'nada') + '.')
    }

    // Las que tienen imagen, o todavía están conectando. Son las que se ven en la grilla
    property int armadas: 0                       // cambia al crearse cada cámara
    readonly property var conectadas: {
        const L = [], hay = armadas
        for (let i = 0; i < camaras.count; i++) { const c = camaras.itemAt(i); if (c && c.conectada) L.push(i) }
        return L
    }

    // ---------- Vigilar ----------
    function alternarVigilar() {
        if (!conVision) { avisar(bajando ? 'Todavía se está descargando el plugin' : 'Para avisar falta el plugin ' + pluginVision + '. Está en Ajustes'); return }
        vigilando = !vigilando
        ultimaAlerta = ''
        mensaje = ''
        leer(vigilando ? 'Vigilando. Avisa si aparece ' + (cfg.avisar === 'solo personas' ? 'una persona' : cfg.avisar === 'solo vehículos' ? 'un vehículo' : 'una persona o un vehículo')
                       : 'Vigilancia detenida')
    }
    // Las cámaras son de la red: se puede seguir con la pantalla apagada
    property int grabaciones: 0                   // cuántas hay andando
    readonly property bool trabajando: vigilando || grabaciones > 0
    onTrabajandoChanged: if (typeof dispositivo !== 'undefined') dispositivo.segundoPlano(trabajando, 'Cámaras: vigilando o grabando')
    readonly property bool mirando: enFrente && hayDvr && (pagina === 'inicio' || enCamara)
    onMirandoChanged: if (typeof dispositivo !== 'undefined') dispositivo.pantallaEncendida = mirando
    function limpiar(L, n) {
        const r = [], areas = areasDe(n)
        for (let i = 0; i < L.length; i++) {
            const o = L[i]
            if (o.ancho * o.alto > 0.7 && o.grupo !== 'persona') continue      // "ve" un vehículo en toda la imagen: es un error
            if (o.nombre === 'avión' || o.nombre === 'barco') continue
            if (areas.length > 0 && !areas.some(function (a) { return estaEn(a, o) })) continue
            r.push(o.nombre === 'tren' ? Object.assign({}, o, { nombre: 'camioneta' }) : o)
        }
        return r
    }
    // Un vehículo que estaba quieto y arranca. Comparado con su tamaño, porque el recuadro tiembla
    function seMovio(a, b) {
        const dx = Math.abs(a.x + a.ancho / 2 - b.x - b.ancho / 2) / Math.max(0.01, a.ancho, b.ancho)
        const dy = Math.abs(a.y + a.alto - b.y - b.alto) / Math.max(0.01, a.alto, b.alto)
        const crece = Math.max(a.alto, b.alto) / Math.max(0.01, Math.min(a.alto, b.alto))
        return dx > 0.3 || dy > 0.25 || crece > 1.35
    }
    function alertar(n, objeto, todos, antes) {
        const t = describir(objeto, todos, antes)
        ultimaAlerta = Qt.formatTime(new Date(), 'HH:mm') + ' ' + nombreCam(n) + ': ' + t
        if (cfg.vibrar) vibrar(objeto.grupo)
        if (conVoz) encolar(nombreCam(n) + ': ' + t)
    }
    // Lo que dice al avisar: qué es, qué lleva, dónde está y para dónde va. antes: cuando se lo empezó a ver
    function describir(o, todos, antes) {
        const una = { 'mochila': 1, 'cartera': 1, 'valija': 1, 'bicicleta': 1, 'moto': 1, 'persona': 1, 'camioneta': 1 }
        const con = function (x) { return (una[x] ? 'una ' : 'un ') + x }
        let t = con(o.nombre)
        if (o.grupo === 'persona') {
            const lleva = ['mochila', 'cartera', 'valija', 'paraguas', 'bicicleta', 'moto', 'perro'].filter(function (x) {
                return todos.some(function (c) { return c.nombre === x && junto(o, c) })
            })
            if (lleva.length > 0) t += ' con ' + lleva.map(con).join(' y ')
        }
        const iguales = todos.filter(function (c) { return c.nombre === o.nombre }).length
        const cx = o.x + o.ancho / 2
        t += ', ' + o.cercania + ', ' + (cx < 0.36 ? 'a la izquierda' : cx > 0.64 ? 'a la derecha' : 'en el medio')
        if (antes) {
            const dx = (cx - antes.x - antes.ancho / 2) / Math.max(o.ancho, antes.ancho, 0.01)
            const crece = o.alto / Math.max(antes.alto, 0.01)
            if (crece > 1.2) t += '. Se acerca'
            else if (crece < 0.83) t += '. Se aleja'
            else if (Math.abs(dx) > 0.2) t += '. Va hacia la ' + (dx > 0 ? 'derecha' : 'izquierda')
        }
        if (iguales > 1) t += '. En total se ven ' + iguales
        return t
    }
    // c está pegado a la persona o: se superponen y no queda mucho más lejos de los pies
    function junto(o, c) {
        const w = Math.min(o.x + o.ancho, c.x + c.ancho) - Math.max(o.x, c.x)
        const h = Math.min(o.y + o.alto, c.y + c.alto) - Math.max(o.y, c.y)
        return w > 0 && h > 0 && (w * h > 0.3 * c.ancho * c.alto || w * h > 0.3 * o.ancho * o.alto)
    }
    // Un aviso no corta al anterior. Si se juntan muchos, quedan los últimos
    property var cola: []
    function encolar(t) {
        cola.push(t)
        if (cola.length > 3) cola.shift()
        if (!tCola.running) seguirCola()
    }
    function seguirCola() {
        if (cola.length === 0) return
        const t = cola.shift()
        hablar(t)
        tCola.interval = 1200 + t.length * 75
        tCola.restart()
    }
    Timer { id: tCola; onTriggered: app.seguirCola() }
    // Muestra que está trabajando, o avisa que no
    Timer {
        property int vueltas: 0
        interval: 3000
        repeat: true
        running: app.vigilando
        onRunningChanged: { vueltas = 0; app.revisadas = 0; for (let i = 0; i < camaras.count; i++) camaras.itemAt(i).analizadas = 0 }
        onTriggered: {
            let n = 0, lee = false
            for (let i = 0; i < camaras.count; i++) { n += camaras.itemAt(i).analizadas; lee = lee || camaras.itemAt(i).lee }
            app.revisadas = n
            if (++vueltas === 7 && n === 0) app.avisar('No está vigilando: el plugin no recibe imágenes. Mirá Ajustes, Estado de la conexión')
            else if (vueltas === 7 && !lee) app.avisar('No está vigilando: el plugin no puede leer las imágenes. Cerrá Runik del todo y abrí primero esta app')
        }
    }
    // Persona: dos veces. Vehículo: una larga.
    function vibrar(grupo) {
        if (typeof dispositivo !== 'undefined') dispositivo.vibrarPatron(grupo === 'persona' ? [0, 500, 250, 500] : [0, 1300])
    }

    // ---------- Una cámara en grande ----------
    readonly property bool verGrande: enCamara && enFrente && acceso === 'ok'
    onVerGrandeChanged: abrirGrande()
    onActualChanged: if (verGrande) abrirGrande()
    function abrirGrande() {
        tGrande.stop()
        grande = ''
        if (!verGrande) { if (mpv) mpv.fuente = ''; return }
        const url = direccion(actual, true)
        if (hayVideo && !mpvFallo && !mpv) crearMpv()
        if (mpv && !mpvFallo) {
            mpv.fuente = ''
            mpv.fuente = url
        } else grande = url
    }
    function crearMpv() {
        mpvFallo = true
        if (!plugins.cargar(pluginVideo)) { console.log('ipcam: ' + plugins.error); return }
        let m = null
        try {
            m = Qt.createQmlObject('import runik.Video; Reproductor { anchors.fill: parent; silencio: true }', marco, 'video')
        } catch (e) { console.log('ipcam: ' + e); return }
        if (m.error !== '') { m.destroy(); return }
        m.visible = Qt.binding(function () { return app.enCamara && !app.mpvFallo })
        m.poner('cache', 'no')
        m.poner('video-aspect-override', cfg.ancha ? '16:9' : 'no')
        m.listo.connect(function () { mpvAnduvo = true })
        m.fin.connect(function () { if (verGrande) tGrande.restart() })
        m.fallo.connect(function () {
            if (!verGrande) return
            if (mpvAnduvo) { tGrande.restart(); return }
            mpvFallo = true                      // nunca anduvo: se sigue con el de Qt
            mpv.fuente = ''
            Qt.callLater(abrirGrande)
        })
        mpv = m
        mpvFallo = false
    }
    readonly property var camActual: enCamara && camaras.count > actual ? camaras.itemAt(actual) : null
    // La siguiente (1) o la anterior (-1) que tenga imagen
    function cambiarCamara(paso) {
        const n = cfg.cantidad
        for (let i = 1; i < n; i++) {
            const k = ((actual + paso * i) % n + n) % n
            const c = camaras.itemAt(k)
            if (!c || !c.conectada) continue
            actual = k
            mensaje = ''
            hablar(nombreCam(k))
            return
        }
        mensaje = 'No hay otra cámara conectada'
        hablar(mensaje)
    }

    // ---------- Áreas de detección ----------
    // Lo que está fuera de las áreas de su cámara no existe: ni aviso, ni grabación, ni recuadro. Sin áreas, vale toda la imagen
    readonly property var todasLasAreas: { try { return JSON.parse(cfg.areas) } catch (e) { return ({}) } }
    function areasDe(n) { return todasLasAreas[n] || [] }
    function guardarAreas(n, L) {
        const o = Object.assign({}, todasLasAreas)
        if (L.length > 0) o[n] = L; else delete o[n]
        cfg.areas = JSON.stringify(o)
        areaElegida = -1
    }
    // Cuenta si apoya en el área, o si tiene adentro la mitad de su recuadro. Igual que en el plugin
    function estaEn(a, o) {
        const px = o.x + o.ancho / 2, py = o.y + o.alto * 0.9
        if (px >= a[0] && px <= a[0] + a[2] && py >= a[1] && py <= a[1] + a[3]) return true
        const w = Math.min(a[0] + a[2], o.x + o.ancho) - Math.max(a[0], o.x)
        const h = Math.min(a[1] + a[3], o.y + o.alto) - Math.max(a[1], o.y)
        return w > 0 && h > 0 && w * h >= 0.5 * o.ancho * o.alto
    }
    // Con un plugin anterior a 1.3, que tiene una sola zona: el rectángulo que las contiene a todas
    function zonaDe(L) {
        if (L.length === 0) return Qt.rect(0, 0, 1, 1)
        const x = Math.min.apply(null, L.map(function (a) { return a[0] })), y = Math.min.apply(null, L.map(function (a) { return a[1] }))
        return Qt.rect(x, y, Math.max.apply(null, L.map(function (a) { return a[0] + a[2] })) - x, Math.max.apply(null, L.map(function (a) { return a[1] + a[3] })) - y)
    }
    property int areaElegida: -1
    function agregarArea(a) {
        const L = areasDe(actual)
        if (L.length >= 12) { hablar('Ya hay doce áreas'); return }
        const q = function (x) { return Math.round(Math.max(0, Math.min(1, x)) * 1000) / 1000 }
        const x = q(a[0]), y = q(a[1])
        guardarAreas(actual, L.concat([[x, y, q(a[0] + a[2]) - x, q(a[1] + a[3]) - y]]))
        hablar('Área ' + (L.length + 1))
    }
    function borrarArea() {
        if (areaElegida < 0) return
        guardarAreas(actual, areasDe(actual).filter(function (x, i) { return i !== areaElegida }))
        hablar('Área borrada')
    }
    function textoAreas(n) { const c = areasDe(n).length; return c === 0 ? 'toda la imagen' : '' + c }

    // ---------- Grabar ----------
    function puedeGrabar() {
        if (conGrabar) return true
        mensaje = 'Para grabar hace falta ' + pluginVision + ' 1.2 o más nuevo. Está en Ajustes'
        hablar(mensaje)
        return false
    }
    function alternarGrabar() {
        const c = camaras.itemAt(actual)
        if (!c || !puedeGrabar()) return
        mensaje = ''
        if (c.estadoGrabar === '') { c.grabar(false); hablar('Grabando') }
        else if (c.estadoGrabar !== 'cerrando') c.pararGrabar()
    }
    function grabaSola(n) { return cfg.autoGrabar.indexOf(',' + n + ',') >= 0 }
    function alternarAuto() {
        if (!puedeGrabar()) return
        const si = !grabaSola(actual)
        cfg.autoGrabar = si ? cfg.autoGrabar + actual + ',' : cfg.autoGrabar.replace(',' + actual + ',', ',')
        mensaje = ''
        hablar(si ? 'Graba sola al detectar, mientras se vea en grande' : 'No graba sola')
    }
    function nombreVideo(archivo) {     // grabacion_2026-12-19_01-45-10_auto_Vereda.mp4
        const m = /^grabacion_\d+-(\d+)-(\d+)_(\d+)-(\d+)-\d+_(manual|auto)_(.+)\.mp4$/.exec(archivo)
        return m ? m[6].replace(/-/g, ' ') + ', ' + parseInt(m[2]) + '/' + parseInt(m[1]) + ' a las ' + m[3] + ':' + m[4] + (m[5] === 'auto' ? ', automática' : '') : archivo
    }
    property string video: ''                     // el que se está mirando: su archivo en el celular, o '' si está solo en la PC
    property string nombreArchivo: ''             // y su nombre, esté donde esté
    property int bajandoVideo: -1                 // de 0 a 100 mientras llega de la PC
    function verVideo() { grande = ''; Qt.callLater(function () { if (enVideo) grande = video }) }

    // ---------- La PC ----------
    // wsrun, en la PC, guarda los videos. Cada minuto se mira si está prendido: si está, se le mandan los del celular y
    // recién cuando contesta que quedaron completos se borran de acá.
    property var red: null                        // Transferencia, de runik-audio-record-plugin
    readonly property string pluginRed: 'runik-audio-record-plugin'
    readonly property string claveWsrun: cfg.pcClave !== '' ? cfg.pcClave : cfgWsrun.clave
    property string subiendo: ''
    property int subido: 0
    property string errorPc: ''
    property string rechazado: ''                 // el último que no se pudo mandar: se prueba con los demás primero
    readonly property var enPc: { try { return JSON.parse(cfg.enPc) } catch (e) { return [] } }
    Servidor {
        id: pc
        red: app.red
        local: cfg.pcDireccion !== '' ? cfg.pcDireccion : cfgWsrun.servidor
        clave: app.claveWsrun
    }
    function prepararRed() {
        if (red !== null || typeof plugins === 'undefined' || !plugins.descargado(pluginRed) || !plugins.cargar(pluginRed)) return red !== null
        try { red = Qt.createQmlObject('import runik.AudioRecord; Transferencia { }', app, 'red') } catch (e) { errorPc = 'El plugin para mandar a la PC es una versión vieja' }
        return red !== null
    }
    Timer { interval: 60000; repeat: true; triggeredOnStart: true; running: app.listo && cfg.mandarPc; onTriggered: app.revisarPc() }
    // El indicador de arriba: pregunta seguido si wsrun contesta. Eso no necesita clave ni plugin
    property bool pcPrendida: false
    property var preguntaPc: null
    onPcPrendidaChanged: if (pcPrendida && listo && cfg.mandarPc) revisarPc()
    Timer { interval: 15000; repeat: true; triggeredOnStart: true; running: true; onTriggered: app.preguntarPc() }
    function preguntarPc() {
        if (preguntaPc !== null) {                // la anterior no tuvo respuesta en 15 segundos
            const vieja = preguntaPc
            preguntaPc = null
            vieja.abort()
            pcPrendida = false
        }
        const x = new XMLHttpRequest()
        preguntaPc = x
        x.onreadystatechange = function () {
            if (x.readyState !== XMLHttpRequest.DONE || preguntaPc !== x) return
            preguntaPc = null
            pcPrendida = x.status === 200 && x.responseText.indexOf('"nonce"') >= 0
        }
        x.open('GET', pc.limpiar(pc.local, true) + '/mix/estado')
        x.send()
    }
    function revisarPc(listo) {
        if (subiendo !== '') return
        if (claveWsrun === '' || !prepararRed()) { if (listo) listo(false); return }
        pc.pedir('GET', '/cam/videos', {}, function (ok, L, error) {
            errorPc = ok ? '' : error === 'No está en la PC' ? 'La PC tiene un wsrun viejo, sin lugar para los videos' : error
            if (ok && Array.isArray(L)) {
                cfg.enPc = JSON.stringify(L.map(function (x) { return x.nombre }))
                if (cfg.mandarPc) mandarSiguiente()
            }
            if (listo) listo(ok)
        })
    }
    function rutaVideo(n) { return carpetaFotos + '/' + n }
    function enUso(n) {
        for (let i = 0; i < camaras.count; i++) { const c = camaras.itemAt(i); if (c && c.ocupado && c.archivoGrabando === n) return true }
        return enVideo && n === nombreArchivo || pagina === 'borrar' && n === nombreArchivo
    }
    function borrarLocal(url) { return typeof unik !== 'undefined' && unik.deleteFile(decodeURIComponent(('' + url).replace(/^file:\/\//, ''))) }
    function mandarSiguiente() {
        if (subiendo !== '' || !cfg.mandarPc) return
        const L = []
        for (let i = videos.count - 1; i >= 0; i--) {          // los más viejos primero
            const n = videos.get(i, 'fileName')
            if (enUso(n)) continue
            if (enPc.indexOf(n) >= 0) borrarLocal(rutaVideo(n))     // ya está allá: quedó de antes
            else L.push(n)
        }
        if (L.length === 0) return
        const n = L.find(function (x) { return x !== rechazado }) || L[0]
        subiendo = n
        subido = 0
        pc.pedir('PUT', '/cam/video/' + n, { subir: rutaVideo(n), avance: function (p) { subido = Math.round(p * 100) } }, function (ok, d, error) {
            subiendo = ''
            if (ok && d && d.nombre === n && d.bytes > 0) {
                cfg.enPc = JSON.stringify([n].concat(enPc.filter(function (x) { return x !== n })))
                if (!enUso(n)) borrarLocal(rutaVideo(n))
                Qt.callLater(mandarSiguiente)
            } else {
                errorPc = error || 'La PC no confirmó el video'
                rechazado = n                                      // se vuelve a probar en un minuto
            }
        })
    }
    // Todos, estén donde estén, del más nuevo al más viejo
    readonly property var todosLosVideos: {
        const L = []
        for (let i = 0; i < videos.count; i++) L.push(videos.get(i, 'fileName'))
        for (const n of enPc) if (L.indexOf(n) < 0) L.push(n)
        return L.sort().reverse()
    }
    function enCelular(n) { for (let i = 0; i < videos.count; i++) if (videos.get(i, 'fileName') === n) return true; return false }
    function dondeEsta(n) {
        if (n === subiendo) return 'Pasando a la PC, ' + subido + ' %'
        if (enCelular(n)) return 'En el celular'
        return pcPrendida ? 'En la PC' : 'En la PC, apagada'
    }
    function borrarTemporal() { if (cfg.temporal !== '') { borrarLocal(cfg.temporal); cfg.temporal = '' } }
    function abrirVideo(n) {
        nombreArchivo = n
        mensaje = ''
        bajandoVideo = -1
        if (enCelular(n)) { video = rutaVideo(n); verVideo(); return }
        const ya = carpetaFotos + '/temporal/' + n
        if (cfg.temporal === ya) { video = ya; verVideo(); return }
        video = ''
        verVideo()
        if (!prepararRed() || claveWsrun === '') return
        bajandoVideo = 0
        pc.pedir('GET', '/cam/video/' + n, { bajar: ya, avance: function (p) { if (nombreArchivo === n) bajandoVideo = Math.round(p * 100) } }, function (ok, d, error) {
            if (nombreArchivo !== n) {            // ya se pasó a otro: no hace falta
                if (ok && cfg.temporal !== ya) borrarLocal(ya)
                return
            }
            if (ok) { if (cfg.temporal !== ya) borrarTemporal(); cfg.temporal = ya }
            bajandoVideo = -1
            if (ok) { video = ya; verVideo() }
            else errorPc = error
        })
    }
    function textoPc() {
        if (claveWsrun === '') return 'Falta la clave de wsrun. En la PC se ve con: ./wsrun.sh clave'
        if (typeof plugins !== 'undefined' && red === null && !plugins.descargado(pluginRed)) return 'Falta el plugin para mandar archivos'
        if (subiendo !== '') return 'Pasando a la PC: ' + nombreVideo(subiendo) + ', ' + subido + ' %'
        if (errorPc !== '') return errorPc
        return (pcPrendida ? 'PC encendida' + (pc.pc !== '' ? ': ' + pc.pc : '') : 'PC apagada o no contesta') + '. Videos en la PC: ' + enPc.length + '. En el celular: ' + videos.count
    }
    function textoVideo() {
        const t = nombreVideo(nombreArchivo)
        if (video !== '') return t + (enCelular(nombreArchivo) ? '' : '. Está guardado en la PC')
        if (bajandoVideo >= 0) return t + '. Trayéndolo de la PC, ' + bajandoVideo + ' %'
        return t + '. Se grabó y está guardado en la PC, no en el celular. ' + (pcPrendida ? 'No se pudo traer: ' + errorPc : 'Ahora la PC está apagada o no contesta')
    }

    // ---------- Fotos y videos guardados ----------
    function pasar(paso) { if (conGuardado) cambiarArchivo(paso); else cambiarCamara(paso) }
    readonly property string guardado: enVideo || pagina === 'borrar' && borrar === 'video' ? video : foto
    property string borrar: 'video'               // qué se va a borrar: 'foto' o 'video'
    function nombreGuardado() {
        if (enVideo || pagina === 'borrar' && borrar === 'video') return nombreVideo(nombreArchivo)
        return nombreFecha(foto.substring(foto.lastIndexOf('/') + 1))
    }
    // Van del más nuevo al más viejo
    readonly property var todasLasFotos: { const L = []; for (let i = 0; i < fotos.count; i++) L.push(fotos.get(i, 'fileName')); return L }
    readonly property var guardados: enVideo ? todosLosVideos : todasLasFotos
    readonly property string elegido: enVideo ? nombreArchivo : foto.substring(foto.lastIndexOf('/') + 1)
    function cambiarArchivo(paso) {
        const L = guardados, k = L.indexOf(elegido)
        // De a diez, en la lista, frena en la punta
        const otro = k < 0 ? 0 : Math.abs(paso) > 1 ? Math.max(0, Math.min(L.length - 1, k + paso)) : k + paso
        if (otro < 0 || otro >= L.length) {
            hablar(L.length === 0 ? 'No hay más' : (paso > 0 ? 'Es el más viejo' : 'Es el más nuevo'))
            return
        }
        mensaje = ''
        mostrarGuardado(L[otro])
    }
    function mostrarGuardado(n) {
        if (!enVideo) foto = carpetaFotos + '/' + n
        else if (conLista) {          // recién carga al quedarse quieto: recorriendo rápido no los abre a todos
            nombreArchivo = n
            grande = ''
            video = ''
            bajandoVideo = enCelular(n) ? -1 : 0
        } else abrirVideo(n)
        if (conLista) tElegido.restart(); else hablar(nombreGuardado())
    }
    Timer {
        id: tElegido
        interval: 400
        onTriggered: {
            if (!app.conLista || app.elegido === '') return
            if (app.enVideo) app.abrirVideo(app.nombreArchivo)
            app.hablar(app.nombreGuardado())
        }
    }
    // Al entrar queda elegido el que se estaba viendo, o el más nuevo
    function entrarLista() {
        if (!conLista) return
        if (guardados.indexOf(elegido) < 0) {
            if (enVideo) { nombreArchivo = guardados[0] || ''; video = '' }
            else foto = guardados.length > 0 ? carpetaFotos + '/' + guardados[0] : ''
        }
        tElegido.restart()
    }
    function agrandar() { if (elegido !== '') ir(enVideo ? 'video' : 'foto') }
    function compartir() {
        if (elegido === '') return
        if (enVideo && video === '') { mensaje = 'Para compartirlo hay que traerlo de la PC, y no se pudo'; hablar(mensaje); return }
        const si = typeof AndroidShare !== 'undefined' && AndroidShare.compartirArchivo(guardado, enVideo ? 'video/mp4' : 'image/jpeg', nombreGuardado())
        if (!si) { mensaje = 'No se pudo compartir'; hablar(mensaje) }
    }
    property string volverDeBorrar: 'video'
    function preguntarBorrar(conTeclado) {
        if (elegido === '') return
        volverDeBorrar = pagina
        borrar = enVideo ? 'video' : 'foto'
        ir('borrar')
        if (conTeclado) hablar('¿Borrar ' + (borrar === 'foto' ? 'esta foto' : 'este video') + '? Enter, sí. Escape, no')
    }
    // Después de borrar se sigue con el de al lado. Si era el último que quedaba, a la lista
    function seguirCon(n) {
        if (n === '') { ir(borrar === 'video' ? 'videos' : 'alertas'); return }
        if (borrar === 'video') nombreArchivo = n; else foto = carpetaFotos + '/' + n
        ir(volverDeBorrar)
    }
    function alLado() {
        const L = borrar === 'video' ? todosLosVideos : todasLasFotos
        const k = L.indexOf(borrar === 'video' ? nombreArchivo : foto.substring(foto.lastIndexOf('/') + 1))
        return L[k + 1] || (k > 0 ? L[k - 1] : '')
    }
    function borrarGuardado() {
        const n = nombreArchivo, otro = alLado()
        if (borrar === 'video' && !enCelular(n)) {
            pc.pedir('DELETE', '/cam/video/' + n, {}, function (ok, d, error) {
                if (ok) {
                    cfg.enPc = JSON.stringify(enPc.filter(function (x) { return x !== n }))
                    borrarTemporal()
                    seguirCon(otro)
                    hablar('Borrado de la PC')
                } else { mensaje = 'No se pudo borrar de la PC: ' + error; hablar(mensaje) }
            })
            return
        }
        borrarLocal(borrar === 'video' ? rutaVideo(n) : foto)
        seguirCon(otro)
        hablar('Borrado')
    }
    Timer { id: tGrande; interval: 4000; onTriggered: app.abrirGrande() }

    // ---------- Navegación ----------
    function ir(p) {
        mensaje = ''
        if (p === pagina) decirTodo()
        else pagina = p
    }
    onPaginaChanged: {
        hoja = 0
        marcada = -1
        if (pagina === 'escribir') Qt.callLater(entrada.empezar)
        if (pagina === 'video') abrirVideo(nombreArchivo)
        else if (pagina !== 'ver' && pagina !== 'areas') grande = ''
        if (pagina === 'videos') revisarPc()
        if (pagina === 'videos' || pagina === 'alertas') Qt.callLater(entrarLista)
        if (pagina !== 'areas') areaElegida = -1
        tDecir.restart()
    }
    onAcostadoChanged: menuAcostado = false
    // Acostado, el menú tapa las cámaras y se puede cerrar. Vertical está siempre a la vista
    readonly property bool menuAbierto: menuAcostado && acostado && !conVozSiempre && hayDvr && acceso !== 'mal'
    property bool saliendo: false
    function salir() { saliendo = true; Qt.quit() }
    function cerrarMenu() { menuAcostado = false }
    function atras() { const f = contenido.atras || contenido.volver; if (f) f() }
    function nombreFecha(archivo) {     // alerta_2026-12-19_01-45-10_persona_Cámara-1.jpg
        const m = /^alerta_\d+-(\d+)-(\d+)_(\d+)-(\d+)-\d+_([^_]+)(?:_(.+))?\.jpg$/.exec(archivo)
        if (!m) return archivo
        const s = function (x) { return x.replace(/-/g, ' ') }
        return s(m[5]).replace('tren', 'camioneta') + (m[6] ? ' en ' + s(m[6]) : '') + ', ' + parseInt(m[2]) + '/' + parseInt(m[1]) + ' a las ' + m[3] + ':' + m[4]
    }

    readonly property var contenido: armar()
    function armar() {
        const o = []
        const mas = function (t, f) { o.push({ t: t, f: f }) }
        const a = function (p) { return function () { ir(p) } }
        const siNo = function (x) { return x ? 'sí' : 'no' }
        if (pagina === 'lista') {
            for (let i = 0; i < cfg.cantidad; i++) if (conectadas.indexOf(i) >= 0) mas(nombreCam(i), function () { actual = i; ir('ver') })
            return { texto: '¿Cuál querés ver?', opciones: o, volver: a('inicio') }
        }
        if (pagina === 'ver') {
            if (conVision) mas('¿Qué hay?', function () {
                const c = camaras.itemAt(actual)
                const t = c && c.vision ? c.vision.describir().replace('tren', 'camioneta') : ''
                mensaje = t
                hablar(t)
            })
            if (cfg.cantidad > 1 && conVozSiempre) {      // a los demás les alcanza con deslizar
                mas('La siguiente', function () { cambiarCamara(1) })
                mas('La anterior', function () { cambiarCamara(-1) })
            }
            mas(camActual && camActual.estadoGrabar !== '' ? 'Dejar de grabar' : 'Grabar', alternarGrabar)
            mas('Grabar sola al detectar: ' + siNo(grabaSola(actual)), alternarAuto)
            mas('Áreas de detección: ' + textoAreas(actual), a('areas'))
            mas('Cambiarle el nombre', function () { escribir('nombre') })
            return { texto: nombreCam(actual) + (vigilando ? (seVigila(actual) ? '. Avisa solo esta' : '. Esta no avisa') : ''), opciones: o, volver: a('inicio') }
        }
        if (pagina === 'areas') {
            const L = areasDe(actual)
            if (conVozSiempre) {          // sin ver la imagen no se pueden dibujar
                mas('Agregar la mitad izquierda', function () { agregarArea([0, 0, 0.5, 1]) })
                mas('Agregar la mitad derecha', function () { agregarArea([0.5, 0, 0.5, 1]) })
                mas('Agregar la mitad de abajo', function () { agregarArea([0, 0.5, 1, 0.5]) })
                mas('Agregar el centro', function () { agregarArea([0.25, 0.25, 0.5, 0.5]) })
            }
            if (areaElegida >= 0) mas('Borrar el área ' + (areaElegida + 1), borrarArea)
            if (L.length > 0) mas('Borrar todas', function () { guardarAreas(actual, []); leer('Vale toda la imagen') })
            return { texto: nombreCam(actual) + '. ' + (L.length === 0 ? 'Vale toda la imagen. Dibujá un área con el dedo' : 'Áreas: ' + L.length + '. Dibujá otra, o tocá una para borrarla'),
                     opciones: o, tVolver: 'Listo', volver: a('ver') }
        }
        if (pagina === 'avisos') {
            mas('Avisar por: ' + cfg.avisar, function () {
                const i = avisos.findIndex(function (x) { return x.n === cfg.avisar })
                cfg.avisar = avisos[(i + 1) % avisos.length].n
                leer(cfg.avisar)
            })
            mas('Vibrar: ' + siNo(cfg.vibrar), function () { cfg.vibrar = !cfg.vibrar; if (cfg.vibrar) vibrar('persona'); leer('Vibrar: ' + siNo(cfg.vibrar)) })
            mas('Describir en voz alta: ' + siNo(conVoz), function () {
                cfg.voz = conVoz ? 'no' : 'si'
                if (conVoz) hablar('Así avisa. ' + nombreCam(0) + ': una persona con una mochila, cerca, a la izquierda. Se acerca')
                else leer('En voz alta: no')
            })
            mas('Qué cámaras avisan', a('vigiladas'))
            mas('Fotos de los avisos', a('alertas'))
            mas('Videos grabados', a('videos'))
            return { texto: 'Avisos', opciones: o, volver: a('inicio') }
        }
        if (pagina === 'vigiladas') {
            for (let i = 0; i < cfg.cantidad; i++) mas(nombreCam(i) + ': ' + siNo(seVigila(i)), function () { alternarVigilada(i); leer(nombreCam(i) + ': ' + siNo(seVigila(i))) })
            return { texto: '¿Cuáles avisan?', opciones: o, volver: a('avisos') }
        }
        if (pagina === 'alertas') {
            for (let i = 0; i < Math.min(fotos.count, 100); i++) {
                const n = fotos.get(i, 'fileName')
                mas(nombreFecha(n), function () { foto = carpetaFotos + '/' + n; ir('foto') })
            }
            return { texto: fotos.count > 0 ? 'Avisos, del más nuevo al más viejo' : 'No hay fotos guardadas', opciones: o, volver: a('avisos') }
        }
        if (pagina === 'videos') {
            const L = todosLosVideos
            for (let i = 0; i < Math.min(L.length, 500); i++) {
                const n = L[i]
                mas(nombreVideo(n) + '. ' + dondeEsta(n), function () { nombreArchivo = n; ir('video') })
            }
            return { texto: L.length > 0 ? 'Videos: ' + videos.count + ' en el celular, ' + enPc.length + ' en la PC' : 'No hay videos grabados', opciones: o, volver: a('avisos') }
        }
        if (conArchivo) {
            if (pagina === 'video') mas('Verlo de nuevo', verVideo)
            if (conVozSiempre) {          // a los demás les alcanza con deslizar y con los íconos
                mas('Siguiente', function () { cambiarArchivo(1) })
                mas('Anterior', function () { cambiarArchivo(-1) })
                mas('Compartir', compartir)
            }
            mas('Borrar', function () { preguntarBorrar(false) })
            return { texto: pagina === 'video' ? textoVideo() : nombreGuardado(), opciones: o, volver: a(pagina === 'video' ? 'videos' : 'alertas') }
        }
        if (pagina === 'borrar') {
            mas('Sí, borrar', borrarGuardado)
            return { texto: '¿Borrar ' + (borrar === 'foto' ? 'esta foto' : enCelular(nombreArchivo) ? 'este video' : 'este video de la PC') + '? ' + nombreGuardado(), opciones: o, tVolver: 'No, dejar', volver: a(volverDeBorrar) }
        }
        if (pagina === 'ajustes') {
            mas('Datos del DVR', a('dvr'))
            mas('Cantidad de cámaras: ' + cfg.cantidad, function () {
                cfg.cantidad = cantidades[(cantidades.indexOf(cfg.cantidad) + 1) % cantidades.length]
                leer('' + cfg.cantidad)
            })
            if (listo && !conGrabar && !bajando && typeof plugins !== 'undefined')
                mas(conVision ? 'Actualizar el plugin, para grabar' : 'Descargar el plugin para avisar', function () { bajando = true; avisar('Descargando...'); plugins.instalar(pluginVision) })
            if (listo && !hayVideo && !bajando && typeof plugins !== 'undefined')
                mas('Descargar el plugin de video, para ver mejor en grande', function () { bajando = true; avisar('Descargando. Son varias decenas de megas...'); plugins.instalar(pluginVideo) })
            mas('Certeza mínima: ' + cfg.certeza + ' %', a('certeza'))
            if (hayDvr) mas('Estado de la conexión', a('estado'))
            mas('Imagen: ' + (cfg.ancha ? 'a lo ancho, 16:9' : 'como la manda el DVR'), function () {
                cfg.ancha = !cfg.ancha
                if (mpv) mpv.poner('video-aspect-override', cfg.ancha ? '16:9' : 'no')
                leer(cfg.ancha ? 'A lo ancho' : 'Como la manda el DVR')
            })
            mas('Guardar los videos en la PC: ' + siNo(cfg.mandarPc), a('pc'))
            mas('Cómo se usa', a('ayuda'))
            return { texto: 'Ajustes', opciones: o, volver: a('inicio') }
        }
        if (pagina === 'certeza') {
            const poner = function (x) { return function () { cfg.certeza = Math.max(20, Math.min(90, x)); leer(cfg.certeza + ' por ciento') } }
            if (cfg.certeza < 90) mas('Subir: se equivoca menos', poner(cfg.certeza + 5))
            if (cfg.certeza > 20) mas('Bajar: detecta más', poner(cfg.certeza - 5))
            if (cfg.certeza !== 35) mas('Dejarla en 35 %', poner(35))
            return { texto: 'Certeza mínima: ' + cfg.certeza + ' %' + (ultimoVisto !== '' ? '. Último visto: ' + ultimoVisto : ''), opciones: o, volver: a('ajustes') }
        }
        if (pagina === 'estado') {
            mas('Probar de nuevo', function () { probar(); leer('Probando') })
            mas('Copiar este texto', function () { if (typeof clipboard !== 'undefined') clipboard.setText(estado()); leer('Copiado') })
            return { texto: estado(), largo: true, opciones: o, volver: a('ajustes') }
        }
        if (pagina === 'pc') {
            const conPlugin = typeof plugins !== 'undefined' && (red !== null || plugins.descargado(pluginRed))
            mas('Pasar los videos a la PC: ' + siNo(cfg.mandarPc), function () { cfg.mandarPc = !cfg.mandarPc; leer(siNo(cfg.mandarPc)) })
            if (!conPlugin && !bajando && typeof plugins !== 'undefined') mas('Descargar el plugin para mandar archivos', function () { bajando = true; avisar('Descargando...'); plugins.instalar(pluginRed) })
            mas('Dirección: ' + pc.limpiar(pc.local, true).replace('http://', ''), function () { escribir('pcDireccion') })
            mas('Clave de wsrun: ' + (claveWsrun !== '' ? 'cargada' : 'falta'), function () { escribir('pcClave') })
            mas('Probar ahora', function () { mensaje = 'Probando...'; revisarPc(function (ok) { mensaje = ''; leer(textoPc()) }) })
            return { texto: textoPc(), opciones: o, volver: a('ajustes') }
        }
        if (pagina === 'dvr') {
            mas('Tipo: ' + cfg.marca, function () {
                const i = marcas.findIndex(function (x) { return x.n === cfg.marca })
                cfg.marca = marcas[(i + 1) % marcas.length].n
                leer(cfg.marca)
            })
            mas('IP: ' + (cfg.ip || 'falta'), function () { escribir('ip') })
            mas('Puerto: ' + cfg.puerto, function () { escribir('puerto') })
            mas('Usuario: ' + (cfg.usuario || 'falta'), function () { escribir('usuario') })
            mas('Clave: ' + (cfg.clave ? 'guardada' : 'falta'), function () { escribir('clave') })
            mas('Pegar una dirección completa', function () {
                const ok = typeof clipboard !== 'undefined' && tomarDireccion(clipboard.getText())
                avisar(ok ? 'Listo, quedaron los datos' : 'Lo que copiaste no es una dirección de cámara. Empieza con rtsp')
            })
            return { texto: 'Datos del DVR', opciones: o, volver: a(hayDvr ? 'ajustes' : 'inicio') }
        }
        if (pagina === 'escribir') {
            mas('Aceptar', function () { guardarCampo(entrada.text) })
            mas('Borrar lo escrito', function () { entrada.text = ''; entrada.forceActiveFocus(); Qt.inputMethod.show() })
            return { texto: campos[campo] || '', opciones: o, volver: a(campo === 'nombre' ? 'ver' : deLaPc(campo) ? 'pc' : 'dvr') }
        }
        if (pagina === 'ayuda') {
            return { texto: 'El celular tiene que estar en la misma red Wi-Fi que el DVR. Acostado se ven solo las cámaras: un toque agranda una. Ahí, la flecha o Escape vuelve, deslizar o las flechas del teclado cambia de cámara, y el botón rojo o la barra espaciadora graba. En ÁREAS se dibuja qué partes de la imagen interesan: lo demás no avisa ni graba. '
                          + 'Vigilar avisa cuando aparece una persona o un vehículo. Persona: vibra dos veces. Vehículo: una vibración larga. También dice qué cámara es, qué ve, dónde está y para dónde va. '
                          + 'Se puede apagar la pantalla, pero no cerrar Runik. Puede equivocarse o no ver algo, sobre todo de noche o de lejos: no reemplaza a una alarma.',
                     largo: true, opciones: o, volver: a('ajustes') }
        }
        if (!hayDvr) mas('Cargar los datos del DVR', a('dvr'))
        else {
            if (acceso === 'mal') mas('Probar de nuevo', function () { probar(); leer('Probando') })
            mas('Vigilar: ' + siNo(vigilando), alternarVigilar)
            mas('Ver una cámara', a('lista'))
            mas('Avisos', a('avisos'))
        }
        mas('Ajustes', a('ajustes'))
        return { texto: !hayDvr ? 'Cámaras. Faltan los datos del DVR' : acceso === 'mal' ? motivo : acceso === 'probando' ? 'Entrando al DVR...' : ultimaAlerta !== '' ? ultimaAlerta : vigilando ? (revisadas > 0 ? 'Vigilando. Imágenes revisadas: ' + revisadas : 'Empezando a vigilar...') : 'Cámaras',
                 opciones: menuAbierto ? o.concat([{ t: 'Cerrar el menú', f: cerrarMenu }]) : o,
                 tVolver: 'Salir', volver: salir, atras: menuAbierto ? cerrarMenu : salir }
    }
    readonly property var filas: {
        const L = contenido.opciones
        const fin = [{ t: contenido.tVolver || 'Volver', f: contenido.volver }]
        if (L.length + 1 <= 7) return L.concat(fin)
        const total = Math.ceil(L.length / 5)
        const h = hoja % total
        return L.slice(h * 5, h * 5 + 5).concat([{ t: 'Ver más. Página ' + (h + 1) + ' de ' + total, f: function () { hoja = (h + 1) % total; marcada = -1; decirTodo() } }], fin)
    }
    function textoArriba() { return mensaje !== '' ? mensaje : contenido.texto }
    function decirTodo() {
        if (pagina === 'ver' && !conVozSiempre) hablar(nombreCam(actual))
        else leer(textoArriba() + '. ' + filas.length + (filas.length === 1 ? ' opción.' : ' opciones.'))
    }
    Timer { id: tDecir; interval: 350; onTriggered: app.decirTodo() }
    function queHay(x, y) {
        if (cabeza.contains(cabeza.mapFromItem(app.contentItem, x, y))) return 0
        for (let i = 0; i < rep.count; i++) {
            const b = rep.itemAt(i)
            if (b && b.contains(b.mapFromItem(app.contentItem, x, y))) return i + 1
        }
        return -1
    }
    function elegir(n) {
        if (n === 0) leer(textoArriba())
        else if (filas[n - 1]) { mensaje = ''; filas[n - 1].f() }
    }

    // Exploración con un dedo y doble toque lento: el mismo componente del Main.qml de Runik
    component ToqueNV: MouseArea{
        id: tnv
        property var queHay: function(x, y){ return -1 }
        signal tocado(int n)
        signal elegido(int n)
        property int actual: -1
        property real x0: 0
        property real y0: 0
        property double t0: 0
        property double tAnterior: 0     // hora en que se soltó el primer toque
        property real xAnterior: 0
        property real yAnterior: 0
        property int nAnterior: -1
        property bool segundo: false
        readonly property real lado: Math.min(width, height)
        function distancia(x1, y1, x2, y2){ return Math.abs(x1-x2)+Math.abs(y1-y2) }
        function pasar(x, y){
            let n=queHay(x, y)
            if(n===actual)return
            actual=n
            if(n>=0)tocado(n)
        }
        onPressed: (m) => {
            x0=m.x; y0=m.y; t0=Date.now()
            segundo=t0-tAnterior<=app.msDobleToque
                    && (distancia(m.x, m.y, xAnterior, yAnterior)<lado*0.15 || queHay(m.x, m.y)===nAnterior)
            if(segundo)return
            actual=-1
            pasar(m.x, m.y)
        }
        onPositionChanged: (m) => {
            if(segundo){
                if(distancia(m.x, m.y, x0, y0)<lado*0.08)return
                segundo=false            // se movió: está explorando
            }
            pasar(m.x, m.y)
        }
        onReleased: (m) => {
            let toque=distancia(m.x, m.y, x0, y0)<lado*0.08 && Date.now()-t0<900
            let fueSegundo=segundo
            let n=nAnterior
            segundo=false
            tAnterior=0
            actual=-1
            if(!toque)return
            if(fueSegundo){
                if(n>=0)elegido(n)
                return
            }
            tAnterior=Date.now()
            xAnterior=m.x; yAnterior=m.y
            nAnterior=queHay(m.x, m.y)
        }
        onCanceled: { segundo=false; tAnterior=0; actual=-1 }
    }

    FolderListModel {
        id: videos
        folder: app.carpetaFotos
        nameFilters: ["grabacion_*.mp4"]
        showDirs: false
        sortField: FolderListModel.Name
        sortReversed: true
    }
    FolderListModel {
        id: fotos
        folder: app.carpetaFotos
        nameFilters: ["alerta_*.jpg"]
        showDirs: false
        sortField: FolderListModel.Name
        sortReversed: true
    }

    // ---------- Lo que se ve ----------
    readonly property bool conImagen: hayDvr && acceso !== 'mal' && (pagina === 'inicio' || enCamara) || conGuardado
    Text {
        id: cabeza
        visible: !app.soloImagen && !app.conLista
        x: app.fs * 0.5
        y: app.fs * 0.5
        width: app.width - app.fs
        height: !visible ? 0 : app.height * (app.contenido.largo ? 0.65 : app.conImagen ? (app.pagina === 'inicio' && app.ultimaAlerta !== '' ? 0.17 : 0.1) : app.acceso === 'mal' && app.pagina === 'inicio' ? 0.35 : rep.count > 5 ? 0.16 : 0.25)
        text: app.textoArriba()
        textFormat: Text.PlainText
        color: 'white'
        font.pixelSize: app.fs * 1.5
        fontSizeMode: Text.Fit
        minimumPixelSize: 12
        font.bold: true
        wrapMode: Text.Wrap
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        Accessible.role: Accessible.StaticText
        Accessible.name: text
    }
    Item {
        id: marco
        visible: app.conImagen
        x: app.conLista ? app.width / 2 : app.soloImagen ? 0 : app.fs * 0.5
        y: app.soloImagen || app.conLista ? 0 : cabeza.y + cabeza.height + app.fs * 0.3
        width: app.conLista ? app.width / 2 : app.width - x * 2
        height: app.conLista ? Math.min(width * 9 / 16, app.height * 0.75) : app.soloImagen ? app.height
              : !visible ? 0 : app.height * (app.explorar ? 0.25 : app.pagina === 'inicio' ? 0.42 : 0.4)
        clip: true

        // La mejor cantidad de columnas para imágenes de 16:9
        readonly property int columnas: {
            const n = Math.max(1, app.conectadas.length)
            let mejor = 1, ancho = 0
            for (let c = 1; c <= n; c++) {
                const w = Math.min(width / c, height / Math.ceil(n / c) * 16 / 9)
                if (w > ancho) { ancho = w; mejor = c }
            }
            return mejor
        }
        readonly property int renglones: Math.ceil(Math.max(1, app.conectadas.length) / columnas)

        Text {
            anchors.centerIn: parent
            visible: app.pagina === 'inicio' && app.acceso === 'ok' && camaras.count > 0 && app.conectadas.length === 0
            text: 'Ninguna cámara conectada'
            color: 'white'
            font.pixelSize: app.fs
            font.bold: true
        }
        Repeater {
            id: camaras
            model: app.listo ? cfg.cantidad : 0
            Rectangle {
                id: cam
                readonly property bool vigila: app.vigilando && app.seVigila(index) && (app.soloEsta < 0 || app.soloEsta === index)
                readonly property bool laGrande: app.enCamara && app.actual === index
                readonly property string url: app.acceso === 'ok' && (app.enFrente || vigila) ? app.direccion(index, false) : ''
                property var vision: null
                property int cuadros: 0           // cuántas imágenes llegaron
                property int antes: 0
                property int demora: 0            // revisiones seguidas sin imágenes nuevas
                property bool seVe: false
                property bool fallo: false        // el DVR no contestó o no dejó entrar
                property bool alerta: false
                property var primeros: ({})
                property int analizadas: 0        // imágenes que revisó el plugin
                property bool lee: false          // el plugin puede leer las imágenes
                property var movidos: ({})
                property var vistos: []
                property double ultimoVehiculo: 0
                property int luz: -1              // -1: no se sabe. Cerca de 0: el canal no tiene cámara
                property int medidas: 0
                readonly property bool conectada: !fallo && !(luz >= 0 && luz < 8)
                readonly property int puesto: app.conectadas.indexOf(index)
                property bool midiendo: true      // se mide la luz al conectar, para saber si el canal tiene cámara
                property var grabador: null
                property bool grabaAuto: false
                // Grabar sola: únicamente mientras se la está viendo en grande. No depende de Vigilar
                readonly property bool puedeSola: laGrande && app.enFrente && app.conGrabar && app.grabaSola(index)
                property string archivoGrabando: ''
                property double grabarHasta: 0
                readonly property string estadoGrabar: grabador !== null ? grabador.estado : ''
                readonly property bool ocupado: estadoGrabar !== ''
                onOcupadoChanged: app.grabaciones += ocupado ? 1 : -1
                visible: app.pagina === 'inicio' && puesto >= 0
                x: (Math.max(0, puesto) % marco.columnas) * width
                y: Math.floor(Math.max(0, puesto) / marco.columnas) * height
                width: marco.width / marco.columnas
                height: marco.height / marco.renglones
                color: 'black'

                onUrlChanged: { seVe = false; fallo = false; midiendo = true; medidas = 0; demora = 0; tConectar.interval = 100 + index * 300; tConectar.restart() }
                Component.onCompleted: {
                    // Menos demora entre lo que pasa y lo que se ve
                    try { mp.playbackOptions.playbackIntent = PlaybackOptions.PlaybackIntent.LowLatencyStreaming } catch (e) { console.log('ipcam: ' + e) }
                    tConectar.interval = 100 + index * 300
                    tConectar.restart()
                    crearVision()
                    app.armadas++
                }
                function conectar() {
                    mp.stop()
                    mp.source = ''
                    if (url === '') return
                    antes = cuadros
                    demora = 0
                    mp.source = url
                    mp.play()
                }
                function avisar(o, todos) {
                    const ahora = Date.now()
                    if (o.grupo === 'vehículo') {       // el plugin y seMovio pueden avisar por el mismo
                        if (ahora - ultimoVehiculo < 20000) return
                        ultimoVehiculo = ahora
                    }
                    if (vigila) {
                        alerta = true
                        tAlerta.restart()
                        app.alertar(index, o, todos, primeros[o.id])
                    }
                    if (puedeSola) {
                        grabarHasta = ahora + 20000
                        if (!ocupado) grabar(true)
                    }
                }
                function grabar(sola) {
                    if (grabador === null) {
                        const g = Qt.createQmlObject('import runik.Vision; Grabador { }', cam, 'grabador')
                        g.terminado.connect(function () {
                            if (cam.grabaAuto) g.dejarUltimos(app.carpetaFotos, 'grabacion_*_auto_*.mp4', 100)
                            else app.hablar('Video guardado')
                            Qt.callLater(app.revisarPc)
                        })
                        g.fallo.connect(function (e) {
                            app.ultimoError = app.nombreCam(index) + ': ' + e
                            if (!cam.grabaAuto) { app.mensaje = e; app.hablar(e) }
                        })
                        grabador = g
                    }
                    grabaAuto = sola
                    if (typeof grabador.pantallaAncha === 'boolean') grabador.pantallaAncha = cfg.ancha
                    grabador.fuente = app.direccion(index, true)
                    archivoGrabando = 'grabacion_' + Qt.formatDateTime(new Date(), 'yyyy-MM-dd_HH-mm-ss') + (sola ? '_auto_' : '_manual_')
                                    + app.nombreCam(index).replace(/[^A-Za-z0-9ÁÉÍÓÚÜÑáéíóúüñ]+/g, '-') + '.mp4'
                    grabador.grabar(app.rutaVideo(archivoGrabando))
                }
                function pararGrabar() { if (grabador !== null) grabador.detener() }
                // La automática sigue mientras haya una persona, hasta tres minutos
                Timer {
                    interval: 1000
                    repeat: true
                    running: cam.grabaAuto && (cam.estadoGrabar === 'grabando' || cam.estadoGrabar === 'abriendo')
                    onTriggered: {
                        const ahora = Date.now()
                        if (cam.vistos.some(function (o) { return o.grupo === 'persona' })) cam.grabarHasta = Math.max(cam.grabarHasta, ahora + 10000)
                        if (ahora > cam.grabarHasta || cam.grabador.segundos >= 180 || !cam.puedeSola) cam.pararGrabar()
                    }
                }
                function crearVision() {
                    if (!app.conVision) return
                    let v = null
                    try {
                        v = Qt.createQmlObject('import runik.Vision; Vision { activo: false; modelo: "rapido"; porSegundo: 3 }', cam, 'vision')
                    } catch (e) { app.avisar('No se pudo iniciar el plugin: ' + e); return }
                    v.carpetaFotos = app.carpetaFotos
                    if (typeof v.pantallaAncha === 'boolean') v.pantallaAncha = Qt.binding(function () { return cfg.ancha })     // desde 1.4
                    v.etiqueta = Qt.binding(function () { return app.nombreCam(index) })
                    v.avisarPor = Qt.binding(function () { return app.avisos.find(function (x) { return x.n === cfg.avisar }).l })
                    if (app.conAreas) v.areas = Qt.binding(function () { return app.areasDe(index) })
                    else v.zona = Qt.binding(function () { return app.zonaDe(app.areasDe(index)) })
                    v.ahorrar = Qt.binding(function () { return !cam.laGrande })
                    v.umbral = Qt.binding(function () { return cfg.certeza / 100 })
                    v.vigilar = Qt.binding(function () { return cam.vigila || cam.puedeSola })
                    v.activo = Qt.binding(function () { return cam.vigila || cam.laGrande || app.conGrabar && cam.midiendo })
                    v.objetosChanged.connect(function () {
                        const L = app.limpiar(v.objetos, index)
                        cam.vistos = L
                        if (cam.vigila) cam.analizadas++
                        if (v.milisegundos > 5) cam.lee = true
                        if (typeof v.luz === 'number' && v.luz >= 0 && ++cam.medidas >= 5) { cam.luz = v.luz; cam.midiendo = false }
                        if (Object.keys(cam.primeros).length > 300) { cam.primeros = {}; cam.movidos = {} }
                        for (let i = 0; i < L.length; i++) {
                            const o = L[i]
                            if (o.grupo !== 'persona' && o.grupo !== 'vehículo') continue
                            app.ultimoVisto = o.nombre + ' ' + Math.round(o.confianza * 100) + ' % en ' + app.nombreCam(index) + ', ' + Qt.formatTime(new Date(), 'HH:mm:ss')
                            if (!cam.primeros[o.id]) { cam.primeros[o.id] = o; continue }      // dónde estaba al aparecer
                            if (!(cam.vigila || cam.puedeSola) || o.grupo !== 'vehículo' || cfg.avisar === 'solo personas' || cam.movidos[o.id] > 1) continue
                            if (!app.seMovio(cam.primeros[o.id], o)) cam.movidos[o.id] = 0
                            else if ((cam.movidos[o.id] = (cam.movidos[o.id] || 0) + 1) === 2) cam.avisar(o, L)
                        }
                    })
                    v.alarma.connect(function (nombre, objeto) {
                        const L = app.limpiar([objeto], index)
                        if (L.length > 0) cam.avisar(L[0], cam.vistos)
                    })
                    v.videoSink = salida.videoSink
                    vision = v
                }
                Timer { id: tConectar; onTriggered: cam.conectar() }
                Timer { id: tAlerta; interval: 10000; onTriggered: cam.alerta = false }
                // Si la imagen se corta o se congela, se vuelve a conectar sola
                Timer {
                    interval: 5000
                    repeat: true
                    running: cam.url !== ''
                    onTriggered: {
                        if (cam.cuadros !== cam.antes) { cam.demora = 0; cam.seVe = true; cam.fallo = false }
                        else if (++cam.demora >= 3) { cam.seVe = false; cam.fallo = true }
                        cam.antes = cam.cuadros
                        if (cam.demora >= 5) cam.conectar()
                    }
                }
                Connections {
                    target: salida.videoSink
                    function onVideoFrameChanged() { cam.cuadros++ }
                }
                MediaPlayer {
                    id: mp
                    videoOutput: salida
                    onErrorOccurred: (codigo, texto) => {
                        cam.seVe = false
                        cam.fallo = true
                        app.ultimoError = app.nombreCam(index) + ': ' + texto + ', código ' + codigo
                        if (cam.url !== '') { tConectar.interval = 30000; tConectar.restart() }
                    }
                }
                VideoOutput {
                    id: salida
                    readonly property rect caja: app.lugar(cam.width - 4, cam.height - 4)
                    x: 2 + caja.x
                    y: 2 + caja.y
                    width: caja.width
                    height: caja.height
                    fillMode: cfg.ancha ? VideoOutput.Stretch : VideoOutput.PreserveAspectFit
                    Accessible.ignored: true
                }
                Repeater {
                    model: cam.vision !== null && cam.vigila && cam.visible ? cam.vistos : []
                    Rectangle {
                        visible: modelData.grupo === 'persona' || modelData.grupo === 'vehículo'
                        x: salida.x + salida.contentRect.x + modelData.x * salida.contentRect.width
                        y: salida.y + salida.contentRect.y + modelData.y * salida.contentRect.height
                        width: modelData.ancho * salida.contentRect.width
                        height: modelData.alto * salida.contentRect.height
                        color: 'transparent'
                        border.color: 'yellow'
                        border.width: 2
                        Text {
                            anchors.bottom: parent.top
                            text: modelData.nombre + ' ' + Math.round(modelData.confianza * 100) + ' %'
                            color: 'yellow'
                            font.pixelSize: app.fs * 0.5
                            font.bold: true
                            Accessible.ignored: true
                        }
                    }
                }
                Text {
                    anchors.centerIn: parent
                    visible: !cam.seVe && cam.cuadros === cam.antes || cam.luz >= 0 && cam.luz < 8
                    text: cam.url === '' ? '' : cam.luz >= 0 && cam.luz < 8 ? 'Sin cámara' : cam.fallo ? 'No conecta' : 'Conectando...'
                    color: 'white'
                    font.pixelSize: app.fs * 0.7
                    font.bold: true
                    Accessible.ignored: true
                }
                Rectangle {
                    width: Math.min(rotulo.implicitWidth + app.fs * 0.4, parent.width)
                    height: rotulo.implicitHeight
                    color: cam.alerta ? 'red' : 'black'
                    Text {
                        id: rotulo
                        x: app.fs * 0.2
                        width: parent.width - app.fs * 0.2
                        text: app.nombreCam(index)
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: 'white'
                        font.pixelSize: app.fs * 0.6
                        font.bold: true
                        Accessible.ignored: true
                    }
                }
                Rectangle {
                    anchors.fill: parent
                    color: 'transparent'
                    border.color: cam.alerta ? 'red' : cam.vigila ? 'yellow' : '#555'
                    border.width: cam.alerta ? 8 : 2
                }
                Rectangle {       // grabando
                    visible: cam.ocupado
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: app.fs * 0.2
                    width: app.fs * 0.8
                    height: width
                    radius: width / 2
                    color: 'red'
                    border.color: 'white'
                    border.width: 2
                }
                MouseArea {
                    anchors.fill: parent
                    enabled: !app.explorar
                    onClicked: { app.actual = index; app.ir('ver') }
                }
            }
        }
        // En grande: el reproductor de Qt. Con runik-video-plugin se agrega otro encima (crearMpv)
        // Nada de QtMultimedia se puede crear antes de cargar runik-vision-plugin: Qt decide cómo decodificar los videos
        // con el primer objeto, y el plugin le pide antes que lo haga con el procesador, para poder leer las imágenes.
        Loader {
            id: medioGrande
            anchors.fill: parent
            active: app.listo
            sourceComponent: Component {
                Item {
                    readonly property alias pantalla: salidaGrande
                    VideoOutput {
                        id: salidaGrande
                        readonly property rect caja: app.lugar(marco.width, marco.height)
                        x: caja.x
                        y: caja.y
                        width: caja.width
                        height: caja.height
                        visible: (app.enCamara || app.enVideo) && app.grande !== ''
                        fillMode: cfg.ancha ? VideoOutput.Stretch : VideoOutput.PreserveAspectFit
                        Accessible.ignored: true
                    }
                    MediaPlayer {
                        id: mpGrande
                        videoOutput: salidaGrande
                        source: app.grande
                        onSourceChanged: if (app.grande !== '') play()
                        onErrorOccurred: if (app.verGrande) tGrande.restart()
                    }
                }
            }
        }
        Image {
            readonly property rect caja: app.lugar(marco.width, marco.height)
            x: caja.x
            y: caja.y
            width: caja.width
            height: caja.height
            visible: app.pagina === 'foto' || app.pagina === 'alertas' && app.conLista
            source: visible ? app.foto : ''
            fillMode: cfg.ancha ? Image.Stretch : Image.PreserveAspectFit
            Accessible.ignored: true
        }
    }
    // En grande: los recuadros de lo que detecta. Se analiza la imagen chica de la misma cámara: las medidas van de 0 a 1
    readonly property rect dondeGrande: {
        if (mpv && !mpvFallo) {       // mpv muestra el video entero y centrado
            if (!(mpv.anchoVideo > 0 && mpv.altoVideo > 0)) return Qt.rect(0, 0, 0, 0)
            const k = Math.min(marco.width / mpv.anchoVideo, marco.height / mpv.altoVideo)
            const w = mpv.anchoVideo * k, h = mpv.altoVideo * k
            return Qt.rect((marco.width - w) / 2, (marco.height - h) / 2, w, h)
        }
        const p = medioGrande.item ? medioGrande.item.pantalla : null
        return p ? Qt.rect(p.x + p.contentRect.x, p.y + p.contentRect.y, p.contentRect.width, p.contentRect.height) : Qt.rect(0, 0, 0, 0)
    }
    Repeater {
        model: app.camActual !== null && marco.visible && app.dondeGrande.width > 0 ? app.camActual.vistos : []
        Rectangle {
            visible: modelData.grupo === 'persona' || modelData.grupo === 'vehículo' || modelData.grupo === 'animal'
            x: marco.x + app.dondeGrande.x + modelData.x * app.dondeGrande.width
            y: marco.y + app.dondeGrande.y + modelData.y * app.dondeGrande.height
            width: modelData.ancho * app.dondeGrande.width
            height: modelData.alto * app.dondeGrande.height
            color: 'transparent'
            border.color: 'yellow'
            border.width: 4
            Rectangle {
                y: parent.y - marco.y > height ? -height : 0      // arriba del recuadro, o adentro si no entra
                width: tVisto.implicitWidth + app.fs * 0.4
                height: tVisto.implicitHeight
                color: 'black'
                Text {
                    id: tVisto
                    anchors.centerIn: parent
                    text: modelData.nombre + ' ' + Math.round(modelData.confianza * 100) + ' %'
                    color: 'yellow'
                    font.pixelSize: app.fs * 0.8
                    font.bold: true
                    Accessible.ignored: true
                }
            }
        }
    }
    // La mitad izquierda: la lista. Tocar elige, y tocar el elegido lo agranda
    ListView {
        id: listaGuardados
        visible: app.conLista
        width: app.width / 2
        height: app.height
        clip: true
        model: app.conLista ? app.guardados : []
        boundsBehavior: Flickable.StopAtBounds
        highlightMoveDuration: 0
        readonly property int cual: app.conLista ? app.guardados.indexOf(app.elegido) : -1
        function ubicar() { currentIndex = cual; if (cual >= 0) positionViewAtIndex(cual, ListView.Contain) }
        onCualChanged: ubicar()
        onCountChanged: Qt.callLater(ubicar)
        onModelChanged: Qt.callLater(ubicar)
        delegate: Rectangle {
            readonly property bool este: index === listaGuardados.cual
            width: listaGuardados.width
            height: tGuardado1.implicitHeight + app.fs * 0.5
            color: este ? 'white' : 'black'
            Accessible.role: Accessible.ListItem
            Accessible.name: tGuardado1.text
            Accessible.onPressAction: app.mostrarGuardado(modelData)
            Text {
                id: tGuardado1
                x: app.fs * 0.3
                width: parent.width - app.fs * 0.6
                anchors.verticalCenter: parent.verticalCenter
                text: app.enVideo ? app.nombreVideo(modelData) + '. ' + app.dondeEsta(modelData) : app.nombreFecha(modelData)
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: parent.este ? 'black' : 'white'
                font.pixelSize: app.fs * 0.65          // la mitad que en el menú
                font.bold: true
                Accessible.ignored: true
            }
            Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: '#777' }
            MouseArea { anchors.fill: parent; onClicked: if (parent.este) app.agrandar(); else app.mostrarGuardado(modelData) }
        }
    }
    Text {            // abajo del visor
        visible: app.conLista
        x: app.width / 2 + app.fs * 0.4
        y: marco.y + marco.height + app.fs * 0.4
        width: app.width / 2 - app.fs * 0.8
        height: app.height - y
        text: app.mensaje !== '' ? app.mensaje : app.elegido === '' ? app.contenido.texto : (app.enVideo ? app.textoVideo() : app.nombreGuardado()) + '\n\n' + app.contenido.texto
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        elide: Text.ElideRight
        color: 'white'
        font.pixelSize: app.fs * 0.65
        font.bold: true
    }
    // En grande: deslizar para los costados cambia de cámara, de foto o de video, con el dedo o con el mouse
    MouseArea {
        property real desde: 0
        x: marco.x
        y: marco.y
        width: marco.width
        height: marco.height
        visible: (app.pagina === 'ver' || app.conGuardado) && marco.visible
        enabled: visible && !app.explorar
        preventStealing: true
        onPressed: (m) => { desde = m.x }
        onReleased: (m) => {
            if (Math.abs(m.x - desde) > width * 0.12) app.pasar(m.x < desde ? 1 : -1)
            else if (app.conLista) app.agrandar()
            else if (app.pagina === 'video') app.verVideo()      // un toque: de nuevo
        }
    }
    // Las áreas de la cámara: se ven finitas mirando, y en 'areas' se dibujan y se eligen
    Repeater {
        model: app.enCamara && marco.visible && app.dondeGrande.width > 0 ? app.areasDe(app.actual) : []
        Rectangle {
            readonly property bool elegida: app.pagina === 'areas' && app.areaElegida === index
            x: marco.x + app.dondeGrande.x + modelData[0] * app.dondeGrande.width
            y: marco.y + app.dondeGrande.y + modelData[1] * app.dondeGrande.height
            width: modelData[2] * app.dondeGrande.width
            height: modelData[3] * app.dondeGrande.height
            color: elegida ? '#60ff0000' : app.pagina === 'areas' ? '#3000ffff' : 'transparent'
            border.color: elegida ? 'red' : 'cyan'
            border.width: app.pagina === 'areas' ? 5 : 2
            Text {
                anchors.centerIn: parent
                visible: app.pagina === 'areas'
                text: index + 1
                color: 'white'
                style: Text.Outline
                styleColor: 'black'
                font.pixelSize: app.fs * 1.4
                font.bold: true
                Accessible.ignored: true
            }
        }
    }
    Rectangle {       // arriba, en el medio: verde si el servidor de la PC está prendido, rojo si no
        visible: app.pagina === 'inicio' || app.enCamara
        anchors.horizontalCenter: parent.horizontalCenter
        y: app.fs * 0.15
        width: app.fs * 0.5
        height: width
        radius: width / 2
        color: app.pcPrendida ? '#00d000' : 'red'
        border.color: 'white'
        border.width: 2
        Accessible.role: Accessible.Indicator
        Accessible.name: app.pcPrendida ? 'PC encendida' : 'PC apagada'
    }
    MouseArea {       // arrastrar dibuja un área, tocar una la elige
        id: dibujo
        property real x0: 0
        property real y0: 0
        property real x1: 0
        property real y1: 0
        property bool activo: false
        x: marco.x + app.dondeGrande.x
        y: marco.y + app.dondeGrande.y
        width: app.dondeGrande.width
        height: app.dondeGrande.height
        visible: app.pagina === 'areas' && marco.visible
        enabled: visible && !app.explorar
        preventStealing: true
        function dentro(v, tope) { return Math.max(0, Math.min(tope, v)) }
        onPressed: (m) => { x0 = x1 = dentro(m.x, width); y0 = y1 = dentro(m.y, height); activo = true }
        onPositionChanged: (m) => { x1 = dentro(m.x, width); y1 = dentro(m.y, height) }
        onCanceled: activo = false
        onReleased: {
            activo = false
            const w = Math.abs(x1 - x0) / width, h = Math.abs(y1 - y0) / height
            if (w > 0.04 && h > 0.04) { app.agregarArea([Math.min(x0, x1) / width, Math.min(y0, y1) / height, w, h]); return }
            // Un toque: la más chica que haya ahí
            const L = app.areasDe(app.actual), px = x1 / width, py = y1 / height
            let k = -1
            for (let i = 0; i < L.length; i++)
                if (px >= L[i][0] && px <= L[i][0] + L[i][2] && py >= L[i][1] && py <= L[i][1] + L[i][3] && (k < 0 || L[i][2] * L[i][3] < L[k][2] * L[k][3])) k = i
            app.areaElegida = k === app.areaElegida ? -1 : k
        }
        Rectangle {
            visible: dibujo.activo
            x: Math.min(dibujo.x0, dibujo.x1)
            y: Math.min(dibujo.y0, dibujo.y1)
            width: Math.abs(dibujo.x1 - dibujo.x0)
            height: Math.abs(dibujo.y1 - dibujo.y0)
            color: '#3000ffff'
            border.color: 'cyan'
            border.width: 5
        }
    }
    component BotonVista: Rectangle {
        id: boton
        property string leyenda: ''
        signal activado()
        visible: app.pagina === 'ver' && marco.visible
        width: app.fb * 2.2
        height: app.fb * 2
        color: 'black'
        opacity: toque.pressed ? 0.5 : 1
        border.color: 'white'
        border.width: 2
        radius: app.fb * 0.3
        Accessible.role: Accessible.Button
        Accessible.name: leyenda
        Accessible.onPressAction: activado()
        MouseArea { id: toque; anchors.fill: parent; anchors.margins: -app.fb * 0.5; enabled: !app.explorar; onClicked: boton.activado() }
    }
    BotonVista {      // arriba a la izquierda: volver
        x: marco.x
        y: marco.y
        visible: (app.enCamara || app.conGuardado) && marco.visible
        leyenda: app.pagina === 'areas' ? 'Listo, volver a la cámara' : app.conLista ? 'Volver al menú' : app.conArchivo ? 'Volver a la lista' : 'Volver a todas las cámaras'
        onActivado: app.atras()
        Rectangle { color: 'white'; width: app.fb * 1.2; height: app.fb * 0.22; anchors.centerIn: parent }
        Rectangle { color: 'white'; width: app.fb * 0.75; height: app.fb * 0.22; x: app.fb * 0.45; y: app.fb * 0.65; rotation: -45 }
        Rectangle { color: 'white'; width: app.fb * 0.75; height: app.fb * 0.22; x: app.fb * 0.45; y: app.fb * 1.13; rotation: 45 }
    }
    BotonVista {      // en una foto o un video, arriba a la derecha: compartir
        id: bCompartir
        visible: app.conGuardado && marco.visible
        x: marco.x + marco.width - width
        y: marco.y
        leyenda: 'Compartir'
        onActivado: app.compartir()
        Rectangle { color: 'white'; width: app.fb; height: app.fb * 0.14; x: app.fb * 0.6; y: app.fb * 0.68; rotation: -29 }
        Rectangle { color: 'white'; width: app.fb; height: app.fb * 0.14; x: app.fb * 0.6; y: app.fb * 1.18; rotation: 29 }
        Repeater {
            model: [[0.65, 1], [1.55, 0.5], [1.55, 1.5]]
            Rectangle { color: 'white'; width: app.fb * 0.48; height: width; radius: width / 2; x: app.fb * (modelData[0] - 0.24); y: app.fb * (modelData[1] - 0.24) }
        }
    }
    BotonVista {      // al lado: borrar. También el área elegida
        visible: bCompartir.visible || app.pagina === 'areas' && app.areaElegida >= 0
        x: marco.x + marco.width - width - (bCompartir.visible ? bCompartir.width + app.fb * 0.3 : 0)
        y: marco.y
        leyenda: 'Borrar'
        onActivado: { if (app.pagina === 'areas') app.borrarArea(); else app.preguntarBorrar(false) }
        Rectangle { color: 'white'; width: app.fb * 0.4; height: app.fb * 0.14; x: app.fb * 0.9; y: app.fb * 0.34 }
        Rectangle { color: 'white'; width: app.fb * 1.1; height: app.fb * 0.16; x: app.fb * 0.55; y: app.fb * 0.5 }
        Rectangle { color: 'white'; width: app.fb * 0.8; height: app.fb * 0.9; x: app.fb * 0.7; y: app.fb * 0.74; radius: app.fb * 0.1 }
    }
    BotonVista {      // sobre AUTO: las áreas de esta cámara
        x: marco.x + marco.width - width
        y: bAuto.y - height - app.fb * 0.3
        width: tAreas.implicitWidth + app.fb
        leyenda: 'Áreas de detección: ' + app.textoAreas(app.actual)
        onActivado: app.ir('areas')
        Text {
            id: tAreas
            anchors.centerIn: parent
            text: 'ÁREAS: ' + (app.areasDe(app.actual).length || 'NO')
            color: 'white'
            font.pixelSize: app.fb
            font.bold: true
            Accessible.ignored: true
        }
    }
    Rectangle {       // acostado no hay título: el nombre va abajo
        visible: (app.conArchivo || app.pagina === 'areas') && app.soloImagen
        x: marco.x
        y: marco.y + marco.height - height
        width: Math.min(tGuardado.implicitWidth + app.fb, marco.width)
        height: tGuardado.implicitHeight + app.fb * 0.4
        color: 'black'
        Text {
            id: tGuardado
            anchors.verticalCenter: parent.verticalCenter
            x: app.fb * 0.5
            width: parent.width - app.fb
            text: app.conArchivo || app.pagina === 'areas' ? app.textoArriba() : ''
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: 'white'
            font.pixelSize: app.fb
            font.bold: true
            Accessible.role: Accessible.StaticText
            Accessible.name: text
        }
    }
    BotonVista {      // arriba a la derecha: grabar
        id: bGrabar
        readonly property string paso: app.camActual ? app.camActual.estadoGrabar : ''
        readonly property int segundos: paso !== '' ? app.camActual.grabador.segundos : 0
        x: marco.x + marco.width - width
        y: marco.y
        width: tGrabar.visible ? tGrabar.implicitWidth + app.fb * 2.4 : app.fb * 2.2
        leyenda: paso === '' ? 'Grabar' : 'Dejar de grabar'
        onActivado: app.alternarGrabar()
        Rectangle {       // redondo: grabar. Cuadrado: detener
            x: app.fb * 0.5
            anchors.verticalCenter: parent.verticalCenter
            width: app.fb * 1.2
            height: width
            radius: bGrabar.paso === '' ? width / 2 : 0
            color: 'red'
        }
        Text {
            id: tGrabar
            visible: bGrabar.paso !== ''
            x: app.fb * 1.9
            anchors.verticalCenter: parent.verticalCenter
            text: bGrabar.paso === 'grabando' ? Math.floor(bGrabar.segundos / 60) + ':' + ('0' + bGrabar.segundos % 60).slice(-2) : bGrabar.paso === 'abriendo' ? 'Abriendo' : 'Guardando'
            color: 'white'
            font.pixelSize: app.fb
            font.bold: true
            Accessible.ignored: true
        }
    }
    BotonVista {      // abajo a la derecha: que grabe sola o no
        id: bAuto
        readonly property bool puesto: app.grabaSola(app.actual)
        x: marco.x + marco.width - width
        y: marco.y + marco.height - height
        width: tAuto.implicitWidth + app.fb
        color: puesto ? 'white' : 'black'
        leyenda: 'Grabar sola al detectar, en grande: ' + (puesto ? 'sí' : 'no')
        onActivado: app.alternarAuto()
        Text {
            id: tAuto
            anchors.centerIn: parent
            text: bAuto.puesto ? 'AUTO: SÍ' : 'AUTO: NO'
            color: bAuto.puesto ? 'black' : 'white'
            font.pixelSize: app.fb
            font.bold: true
            Accessible.ignored: true
        }
    }
    // El nombre de la cámara, abajo a la izquierda de la imagen. Al tocarlo se cambia
    Rectangle {
        visible: app.pagina === 'ver' && marco.visible
        x: marco.x
        y: marco.y + marco.height - height
        width: Math.min(tNombre.implicitWidth + app.fb, marco.width - bAuto.width - app.fb * 0.5)
        height: tNombre.implicitHeight + app.fb * 0.6
        color: aNombre.pressed ? 'white' : 'black'
        border.color: 'white'
        border.width: 2
        radius: app.fb * 0.3
        Accessible.role: Accessible.Button
        Accessible.name: app.nombreCam(app.actual) + '. Cambiar el nombre'
        Accessible.onPressAction: app.escribir('nombre')
        Text {
            id: tNombre
            anchors.verticalCenter: parent.verticalCenter
            x: app.fb * 0.5
            width: parent.width - app.fb
            text: app.nombreCam(app.actual)
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: aNombre.pressed ? 'black' : 'white'
            font.pixelSize: app.fb
            font.bold: true
            Accessible.ignored: true
        }
        MouseArea { id: aNombre; anchors.fill: parent; anchors.margins: -app.fb * 0.5; enabled: !app.explorar; onClicked: app.escribir('nombre') }
    }
    Rectangle {
        visible: app.soloImagen && app.pagina === 'inicio'
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        width: tMenu.implicitWidth + app.fs
        height: tMenu.implicitHeight + app.fs * 0.6
        color: 'black'
        border.color: 'white'
        border.width: 3
        radius: app.fs * 0.3
        Accessible.role: Accessible.Button
        Accessible.name: 'Menú'
        Accessible.onPressAction: app.menuAcostado = true
        Text {
            id: tMenu
            anchors.centerIn: parent
            text: 'MENÚ'
            color: 'white'
            font.pixelSize: app.fs
            font.bold: true
            Accessible.ignored: true
        }
        MouseArea { anchors.fill: parent; onClicked: app.menuAcostado = true }
    }
    TextInput {
        id: entrada
        visible: app.pagina === 'escribir'
        x: app.fs * 0.5
        y: cabeza.y + cabeza.height + app.fs * 0.3
        width: app.width - app.fs
        height: visible ? implicitHeight + app.fs : 0
        color: 'white'
        font.pixelSize: app.fs * 1.4
        font.bold: true
        clip: true
        verticalAlignment: TextInput.AlignVCenter
        inputMethodHints: (app.campo === 'puerto' ? Qt.ImhDigitsOnly : app.campo === 'nombre' ? Qt.ImhNone : Qt.ImhNoAutoUppercase)
                          | (app.campo === 'nombre' ? Qt.ImhNone : Qt.ImhNoPredictiveText | Qt.ImhSensitiveData)
        Accessible.role: Accessible.EditableText
        Accessible.name: app.campos[app.campo] || ''
        // Por Keys y no por onAccepted: si no, el Enter sigue y elige una opción
        Keys.onReturnPressed: app.guardarCampo(text)
        Keys.onEnterPressed: app.guardarCampo(text)
        onVisibleChanged: if (!visible) { focus = false; Qt.inputMethod.hide() }
        function empezar() {
            text = app.campo === 'nombre' ? app.nombreCam(app.actual) : '' + cfg[app.campo]
            forceActiveFocus()
            if (app.campo === 'nombre') selectAll()      // al escribir se reemplaza el anterior
            Qt.inputMethod.show()
        }
        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 4; color: 'white' }
    }
    Flow {            // acostado, en dos columnas: los botones quedan más grandes
        id: col
        readonly property int columnas: app.acostado && rep.count > 1 ? 2 : 1
        readonly property int renglones: Math.ceil(rep.count / columnas)
        visible: !app.soloImagen
        x: app.fs * 0.5
        y: Math.max(marco.visible ? marco.y + marco.height : 0, entrada.visible ? entrada.y + entrada.height : 0, cabeza.y + cabeza.height) + app.fs * 0.4
        width: app.width - app.fs
        height: app.height - y - app.fs * 0.5
        spacing: app.fs * 0.4
        Repeater {
            id: rep
            model: app.soloImagen || app.conLista ? 0 : app.filas.length
            Rectangle {
                id: fila
                readonly property string nombre: app.filas[index] ? app.filas[index].t : ''
                readonly property bool esta: app.explorar && app.marcada === index + 1 || zona.pressed
                // Si queda uno solo en el último renglón, lo ocupa todo
                width: col.columnas === 1 || index === rep.count - 1 && index % 2 === 0 ? col.width : Math.floor((col.width - col.spacing) / 2)
                height: Math.min(app.fs * 6, Math.max(0, (col.height - col.spacing * (col.renglones - 1)) / Math.max(1, col.renglones)))
                color: esta ? 'white' : 'black'
                border.color: 'white'
                border.width: 4
                radius: app.fs * 0.3
                Accessible.role: Accessible.Button
                Accessible.name: nombre
                Accessible.focusable: true
                Accessible.onPressAction: app.elegir(index + 1)
                Text {
                    anchors.fill: parent
                    anchors.margins: app.fs * 0.3
                    text: fila.nombre
                    textFormat: Text.PlainText
                    color: fila.esta ? 'black' : 'white'
                    font.pixelSize: app.fs * 1.3
                    fontSizeMode: Text.Fit
                    minimumPixelSize: 12
                    font.bold: true
                    wrapMode: Text.Wrap
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    Accessible.ignored: true
                }
                MouseArea { id: zona; anchors.fill: parent; enabled: !app.explorar; onClicked: app.elegir(index + 1) }
            }
        }
    }
    ToqueNV {
        anchors.fill: parent
        enabled: app.explorar
        visible: enabled
        queHay: function (x, y) { return app.queHay(x, y) }
        onTocado: (n) => {
            app.marcada = n
            app.leer(n === 0 ? app.textoArriba() : app.filas[n - 1].t)
        }
        onElegido: (n) => app.elegir(n)
    }
}
