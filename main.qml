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
    readonly property bool hayTalkback: typeof accesibilidad !== 'undefined' && accesibilidad.talkback === true
    readonly property bool explorar: runik.noVidente && !hayTalkback
    readonly property bool conVozSiempre: runik.noVidente || hayTalkback
    readonly property bool acostado: width > height
    readonly property bool enFrente: Qt.application.state === Qt.ApplicationActive
    readonly property bool hayDvr: cfg.ip !== ''
    readonly property bool conArchivo: pagina === 'foto' || pagina === 'video'      // mirando algo guardado
    readonly property bool soloImagen: acostado && !conVozSiempre && (conArchivo || hayDvr && acceso !== 'mal' && (pagina === 'ver' || pagina === 'inicio' && !menuAcostado))

    property bool listo: false                    // ya se sabe qué plugins hay: se pueden abrir las cámaras
    property bool conVision: false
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
        property string autoGrabar: ','           // cámaras que se graban solas al detectar: ",2,5,"
    }
    // Mirando una cámara en grande, avisa solo esa. Con el celular bloqueado o en otra app, vuelven a avisar todas
    readonly property int soloEsta: enFrente && (pagina === 'ver' || pagina === 'escribir' && campo === 'nombre') ? actual : -1
    onSoloEstaChanged: if (soloEsta >= 0) {       // lo de las otras que faltaba decir ya no interesa
        cola = []
        tCola.stop()
        if (vigilando && typeof accesibilidad !== 'undefined') accesibilidad.callar()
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
        nombre: 'Nombre de la cámara, por ejemplo Vereda' })

    Component.onCompleted: Qt.callLater(cargar)
    Component.onDestruction: if (typeof dispositivo !== 'undefined') { dispositivo.segundoPlano(false); dispositivo.pantallaEncendida = false }
    // El Escape del teclado hace lo mismo que el botón atrás de Android
    Shortcut { sequence: 'Escape'; onActivated: app.close() }
    Shortcut { sequence: 'Right'; enabled: app.pagina === 'ver' || app.conArchivo; onActivated: app.pasar(1) }
    Shortcut { sequence: 'Left'; enabled: app.pagina === 'ver' || app.conArchivo; onActivated: app.pasar(-1) }
    Shortcut { sequence: 'Space'; enabled: app.pagina === 'ver'; autoRepeat: false; onActivated: app.alternarGrabar() }
    onClosing: (c) => { if (pagina !== 'inicio') { c.accepted = false; atras() } }

    // ---------- Plugins ----------
    function cargar() {
        if (typeof plugins === 'undefined') { listo = true; avisar("Esta versión de Runik no carga plugins: se ven las cámaras, pero no avisa."); return }
        hayVideo = plugins.descargado(pluginVideo)
        plugins.instalado.connect(function (nombre, ok, error) {
            bajando = false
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
        ir(campo === 'nombre' ? 'ver' : 'dvr')
    }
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
    readonly property bool editando: pagina === 'dvr' || pagina === 'escribir' && campo !== 'nombre'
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
    readonly property bool mirando: enFrente && hayDvr && (pagina === 'inicio' || pagina === 'ver')
    onMirandoChanged: if (typeof dispositivo !== 'undefined') dispositivo.pantallaEncendida = mirando
    function limpiar(L) {
        const r = []
        for (let i = 0; i < L.length; i++) {
            const o = L[i]
            if (o.ancho * o.alto > 0.7 && o.grupo !== 'persona') continue      // "ve" un vehículo en toda la imagen: es un error
            if (o.nombre === 'avión' || o.nombre === 'barco') continue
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
    readonly property bool verGrande: pagina === 'ver' && enFrente && acceso === 'ok'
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
        m.visible = Qt.binding(function () { return app.pagina === 'ver' && !app.mpvFallo })
        m.poner('cache', 'no')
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
    readonly property var camActual: pagina === 'ver' && camaras.count > actual ? camaras.itemAt(actual) : null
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
        const empezar = si && !vigilando              // sin vigilar no detecta nada
        if (empezar) { vigilando = true; ultimaAlerta = '' }
        mensaje = ''
        hablar(!si ? 'No graba sola' : !seVigila(actual) ? 'Graba sola al detectar, pero esta cámara tiene los avisos apagados: prendelos en Avisos'
                                     : 'Graba sola al detectar' + (empezar ? '. Empieza a vigilar' : ''))
    }
    function nombreVideo(archivo) {     // grabacion_2026-12-19_01-45-10_auto_Vereda.mp4
        const m = /^grabacion_\d+-(\d+)-(\d+)_(\d+)-(\d+)-\d+_(manual|auto)_(.+)\.mp4$/.exec(archivo)
        return m ? m[6].replace(/-/g, ' ') + ', ' + parseInt(m[2]) + '/' + parseInt(m[1]) + ' a las ' + m[3] + ':' + m[4] + (m[5] === 'auto' ? ', automática' : '') : archivo
    }
    property string video: ''                     // el que se está mirando
    function verVideo() { grande = ''; Qt.callLater(function () { if (pagina === 'video') grande = video }) }
    // ---------- Fotos y videos guardados ----------
    function pasar(paso) { if (conArchivo) cambiarArchivo(paso); else cambiarCamara(paso) }
    readonly property string guardado: pagina === 'video' || pagina === 'borrar' && borrar === 'video' ? video : foto
    property string borrar: 'video'               // qué se va a borrar: 'foto' o 'video'
    function nombreGuardado() {
        const n = guardado.substring(guardado.lastIndexOf('/') + 1)
        return guardado === video && video !== '' ? nombreVideo(n) : nombreFecha(n)
    }
    // Van del más nuevo al más viejo, como en las listas
    function cambiarArchivo(paso) {
        const L = pagina === 'video' ? videos : fotos
        const n = guardado.substring(guardado.lastIndexOf('/') + 1)
        let k = -1
        for (let i = 0; i < L.count && k < 0; i++) if (L.get(i, 'fileName') === n) k = i
        const otro = k < 0 ? 0 : k + paso
        if (otro < 0 || otro >= L.count) {
            hablar(L.count === 0 ? 'No hay más' : (paso > 0 ? 'Es el más viejo' : 'Es el más nuevo'))
            return
        }
        const ruta = carpetaFotos + '/' + L.get(otro, 'fileName')
        mensaje = ''
        if (pagina === 'video') { video = ruta; verVideo() } else foto = ruta
        hablar(nombreGuardado())
    }
    function compartir() {
        const si = typeof AndroidShare !== 'undefined' && AndroidShare.compartirArchivo(guardado, pagina === 'video' ? 'video/mp4' : 'image/jpeg', nombreGuardado())
        if (!si) { mensaje = 'No se pudo compartir'; hablar(mensaje) }
    }
    function borrarGuardado() {
        if (typeof unik !== 'undefined') unik.deleteFile(decodeURIComponent(guardado.replace(/^file:\/\//, '')))
        ir(borrar === 'video' ? 'videos' : 'alertas')
        leer('Borrado')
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
        if (pagina === 'video') verVideo()
        else if (pagina !== 'ver') grande = ''
        tDecir.restart()
    }
    onAcostadoChanged: menuAcostado = false
    function atras() { const f = contenido.volver; if (f) f() }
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
            for (let i = 0; i < cfg.cantidad; i++) mas(nombreCam(i), function () { actual = i; ir('ver') })
            return { texto: '¿Cuál querés ver?', opciones: o, volver: a('inicio') }
        }
        if (pagina === 'ver') {
            if (conVision) mas('¿Qué hay?', function () {
                const c = camaras.itemAt(actual)
                const t = c && c.vision ? c.vision.describir().replace('tren', 'camioneta') : ''
                mensaje = t
                hablar(t)
            })
            if (cfg.cantidad > 1) {
                mas('La siguiente', function () { cambiarCamara(1) })
                mas('La anterior', function () { cambiarCamara(-1) })
            }
            mas(camActual && camActual.estadoGrabar !== '' ? 'Dejar de grabar' : 'Grabar', alternarGrabar)
            mas('Grabar sola al detectar: ' + siNo(grabaSola(actual)), alternarAuto)
            mas('Cambiarle el nombre', function () { escribir('nombre') })
            return { texto: nombreCam(actual) + (vigilando ? (seVigila(actual) ? '. Avisa solo esta' : '. Esta no avisa') : ''), opciones: o, volver: a('inicio') }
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
            for (let i = 0; i < Math.min(videos.count, 100); i++) {
                const n = videos.get(i, 'fileName')
                mas(nombreVideo(n), function () { video = carpetaFotos + '/' + n; ir('video') })
            }
            return { texto: videos.count > 0 ? 'Videos, del más nuevo al más viejo' : 'No hay videos grabados', opciones: o, volver: a('avisos') }
        }
        if (conArchivo) {
            if (pagina === 'video') mas('Verlo de nuevo', verVideo)
            if (conVozSiempre) {          // a los demás les alcanza con deslizar y con los íconos
                mas('Siguiente', function () { cambiarArchivo(1) })
                mas('Anterior', function () { cambiarArchivo(-1) })
                mas('Compartir', compartir)
            }
            mas('Borrar', function () { borrar = pagina; ir('borrar') })
            return { texto: nombreGuardado(), opciones: o, volver: a(pagina === 'video' ? 'videos' : 'alertas') }
        }
        if (pagina === 'borrar') {
            mas('Sí, borrar', borrarGuardado)
            return { texto: '¿Borrar ' + (borrar === 'video' ? 'este video' : 'esta foto') + '? ' + nombreGuardado(), opciones: o, tVolver: 'No, dejar', volver: a(borrar) }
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
            return { texto: campos[campo] || '', opciones: o, volver: a(campo === 'nombre' ? 'ver' : 'dvr') }
        }
        if (pagina === 'ayuda') {
            return { texto: 'El celular tiene que estar en la misma red Wi-Fi que el DVR. Acostado se ven solo las cámaras: un toque agranda una. Ahí, la flecha o Escape vuelve, deslizar o las flechas del teclado cambia de cámara, y el botón rojo o la barra espaciadora graba. '
                          + 'Vigilar avisa cuando aparece una persona o un vehículo. Persona: vibra dos veces. Vehículo: una vibración larga. También dice qué cámara es, qué ve, dónde está y para dónde va. '
                          + 'Se puede apagar la pantalla, pero no cerrar Runik. Puede equivocarse o no ver algo, sobre todo de noche o de lejos: no reemplaza a una alarma.',
                     largo: true, opciones: o, volver: a('ajustes') }
        }
        if (!hayDvr) mas('Cargar los datos del DVR', a('dvr'))
        else {
            if (acostado && !conVozSiempre) mas('Ver las cámaras', function () { menuAcostado = false })
            if (acceso === 'mal') mas('Probar de nuevo', function () { probar(); leer('Probando') })
            mas('Vigilar: ' + siNo(vigilando), alternarVigilar)
            mas('Ver una cámara', a('lista'))
            mas('Avisos', a('avisos'))
        }
        mas('Ajustes', a('ajustes'))
        return { texto: !hayDvr ? 'Cámaras. Faltan los datos del DVR' : acceso === 'mal' ? motivo : acceso === 'probando' ? 'Entrando al DVR...' : ultimaAlerta !== '' ? ultimaAlerta : vigilando ? (revisadas > 0 ? 'Vigilando. Imágenes revisadas: ' + revisadas : 'Empezando a vigilar...') : 'Cámaras',
                 opciones: o, tVolver: 'Cerrar', volver: function () { Qt.quit() } }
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
    readonly property bool conImagen: hayDvr && acceso !== 'mal' && (pagina === 'inicio' || pagina === 'ver') || conArchivo
    Text {
        id: cabeza
        visible: !app.soloImagen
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
        x: app.soloImagen ? 0 : app.fs * 0.5
        y: app.soloImagen ? 0 : cabeza.y + cabeza.height + app.fs * 0.3
        width: app.width - x * 2
        height: app.soloImagen ? app.height : !visible ? 0 : app.height * (app.explorar ? 0.25 : app.pagina === 'inicio' ? 0.42 : 0.4)
        clip: true

        // La mejor cantidad de columnas para imágenes de 16:9
        readonly property int columnas: {
            let mejor = 1, ancho = 0
            for (let c = 1; c <= cfg.cantidad; c++) {
                const w = Math.min(width / c, height / Math.ceil(cfg.cantidad / c) * 16 / 9)
                if (w > ancho) { ancho = w; mejor = c }
            }
            return mejor
        }
        readonly property int renglones: Math.ceil(cfg.cantidad / columnas)

        Repeater {
            id: camaras
            model: app.listo ? cfg.cantidad : 0
            Rectangle {
                id: cam
                readonly property bool vigila: app.vigilando && app.seVigila(index) && (app.soloEsta < 0 || app.soloEsta === index)
                readonly property bool laGrande: app.pagina === 'ver' && app.actual === index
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
                readonly property bool conectada: !fallo && !(luz >= 0 && luz < 8) && (seVe || demora < 2)
                property var grabador: null
                property bool grabaAuto: false
                property double grabarHasta: 0
                readonly property string estadoGrabar: grabador !== null ? grabador.estado : ''
                readonly property bool ocupado: estadoGrabar !== ''
                onOcupadoChanged: app.grabaciones += ocupado ? 1 : -1
                visible: app.pagina === 'inicio'
                x: (index % marco.columnas) * width
                y: Math.floor(index / marco.columnas) * height
                width: marco.width / marco.columnas
                height: marco.height / marco.renglones
                color: 'black'

                onUrlChanged: { seVe = false; fallo = false; demora = 0; tConectar.interval = 100 + index * 300; tConectar.restart() }
                Component.onCompleted: {
                    // Menos demora entre lo que pasa y lo que se ve
                    try { mp.playbackOptions.playbackIntent = PlaybackOptions.PlaybackIntent.LowLatencyStreaming } catch (e) { console.log('ipcam: ' + e) }
                    tConectar.interval = 100 + index * 300
                    tConectar.restart()
                    crearVision()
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
                    alerta = true
                    tAlerta.restart()
                    app.alertar(index, o, todos, primeros[o.id])
                    if (app.grabaSola(index) && app.conGrabar) {
                        grabarHasta = ahora + 20000
                        // Hasta dos a la vez: cada una ocupa el procesador y el Wi-Fi
                        if (!ocupado && app.grabaciones < 2) grabar(true)
                    }
                }
                function grabar(sola) {
                    if (grabador === null) {
                        const g = Qt.createQmlObject('import runik.Vision; Grabador { }', cam, 'grabador')
                        g.terminado.connect(function () {
                            if (cam.grabaAuto) g.dejarUltimos(app.carpetaFotos, 'grabacion_*_auto_*.mp4', 100)
                            else app.hablar('Video guardado')
                        })
                        g.fallo.connect(function (e) {
                            app.ultimoError = app.nombreCam(index) + ': ' + e
                            if (!cam.grabaAuto) { app.mensaje = e; app.hablar(e) }
                        })
                        grabador = g
                    }
                    grabaAuto = sola
                    grabador.fuente = app.direccion(index, true)
                    grabador.grabar(app.carpetaFotos + '/grabacion_' + Qt.formatDateTime(new Date(), 'yyyy-MM-dd_HH-mm-ss') + (sola ? '_auto_' : '_manual_')
                                    + app.nombreCam(index).replace(/[^A-Za-z0-9ÁÉÍÓÚÜÑáéíóúüñ]+/g, '-') + '.mp4')
                }
                function pararGrabar() { if (grabador !== null) grabador.detener() }
                // La automática sigue mientras haya una persona, hasta tres minutos
                Timer {
                    interval: 1000
                    repeat: true
                    running: cam.grabaAuto && cam.estadoGrabar === 'grabando'
                    onTriggered: {
                        const ahora = Date.now()
                        if (cam.vistos.some(function (o) { return o.grupo === 'persona' })) cam.grabarHasta = Math.max(cam.grabarHasta, ahora + 10000)
                        if (ahora > cam.grabarHasta || cam.grabador.segundos >= 180) cam.pararGrabar()
                    }
                }
                function crearVision() {
                    if (!app.conVision) return
                    let v = null
                    try {
                        v = Qt.createQmlObject('import runik.Vision; Vision { activo: false; modelo: "rapido"; porSegundo: 3 }', cam, 'vision')
                    } catch (e) { app.avisar('No se pudo iniciar el plugin: ' + e); return }
                    v.carpetaFotos = app.carpetaFotos
                    v.etiqueta = Qt.binding(function () { return app.nombreCam(index) })
                    v.avisarPor = Qt.binding(function () { return app.avisos.find(function (x) { return x.n === cfg.avisar }).l })
                    v.ahorrar = Qt.binding(function () { return !cam.laGrande })
                    v.umbral = Qt.binding(function () { return cfg.certeza / 100 })
                    v.vigilar = Qt.binding(function () { return cam.vigila })
                    v.activo = Qt.binding(function () { return cam.vigila || cam.laGrande || app.conGrabar && cam.luz < 0 })
                    v.objetosChanged.connect(function () {
                        const L = app.limpiar(v.objetos)
                        cam.vistos = L
                        if (cam.vigila) cam.analizadas++
                        if (v.milisegundos > 5) cam.lee = true
                        if (typeof v.luz === 'number' && v.luz >= 0 && ++cam.medidas >= 5) cam.luz = v.luz
                        if (Object.keys(cam.primeros).length > 300) { cam.primeros = {}; cam.movidos = {} }
                        for (let i = 0; i < L.length; i++) {
                            const o = L[i]
                            if (o.grupo !== 'persona' && o.grupo !== 'vehículo') continue
                            app.ultimoVisto = o.nombre + ' ' + Math.round(o.confianza * 100) + ' % en ' + app.nombreCam(index) + ', ' + Qt.formatTime(new Date(), 'HH:mm:ss')
                            if (!cam.primeros[o.id]) { cam.primeros[o.id] = o; continue }      // dónde estaba al aparecer
                            if (!cam.vigila || o.grupo !== 'vehículo' || cfg.avisar === 'solo personas' || cam.movidos[o.id] > 1) continue
                            if (!app.seMovio(cam.primeros[o.id], o)) cam.movidos[o.id] = 0
                            else if ((cam.movidos[o.id] = (cam.movidos[o.id] || 0) + 1) === 2) cam.avisar(o, L)
                        }
                    })
                    v.alarma.connect(function (nombre, objeto) {
                        const L = app.limpiar([objeto])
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
                        else if (++cam.demora >= 3) cam.seVe = false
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
                    anchors.fill: parent
                    anchors.margins: 2
                    fillMode: VideoOutput.PreserveAspectFit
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
                        anchors.fill: parent
                        visible: (app.pagina === 'ver' || app.pagina === 'video') && app.grande !== ''
                        fillMode: VideoOutput.PreserveAspectFit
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
            anchors.fill: parent
            visible: app.pagina === 'foto'
            source: visible ? app.foto : ''
            fillMode: Image.PreserveAspectFit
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
        return medioGrande.item ? medioGrande.item.pantalla.contentRect : Qt.rect(0, 0, 0, 0)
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
    // En grande: deslizar para los costados cambia de cámara, de foto o de video, con el dedo o con el mouse
    MouseArea {
        property real desde: 0
        x: marco.x
        y: marco.y
        width: marco.width
        height: marco.height
        visible: (app.pagina === 'ver' || app.conArchivo) && marco.visible
        enabled: visible && !app.explorar
        preventStealing: true
        onPressed: (m) => { desde = m.x }
        onReleased: (m) => {
            if (Math.abs(m.x - desde) > width * 0.12) app.pasar(m.x < desde ? 1 : -1)
            else if (app.pagina === 'video') app.verVideo()      // un toque: de nuevo
        }
    }
    component BotonVista: Rectangle {
        id: boton
        property string leyenda: ''
        signal activado()
        visible: app.pagina === 'ver' && marco.visible
        width: app.fs * 2.2
        height: app.fs * 2
        color: 'black'
        opacity: toque.pressed ? 0.5 : 1
        border.color: 'white'
        border.width: 3
        radius: app.fs * 0.3
        Accessible.role: Accessible.Button
        Accessible.name: leyenda
        Accessible.onPressAction: activado()
        MouseArea { id: toque; anchors.fill: parent; enabled: !app.explorar; onClicked: boton.activado() }
    }
    BotonVista {      // arriba a la izquierda: volver
        x: marco.x
        y: marco.y
        visible: (app.pagina === 'ver' || app.conArchivo) && marco.visible
        leyenda: app.conArchivo ? 'Volver a la lista' : 'Volver a todas las cámaras'
        onActivado: app.atras()
        Rectangle { color: 'white'; width: app.fs * 1.2; height: app.fs * 0.22; anchors.centerIn: parent }
        Rectangle { color: 'white'; width: app.fs * 0.75; height: app.fs * 0.22; x: app.fs * 0.45; y: app.fs * 0.65; rotation: -45 }
        Rectangle { color: 'white'; width: app.fs * 0.75; height: app.fs * 0.22; x: app.fs * 0.45; y: app.fs * 1.13; rotation: 45 }
    }
    BotonVista {      // en una foto o un video, arriba a la derecha: compartir
        id: bCompartir
        visible: app.conArchivo && marco.visible
        x: marco.x + marco.width - width
        y: marco.y
        leyenda: 'Compartir'
        onActivado: app.compartir()
        Rectangle { color: 'white'; width: app.fs; height: app.fs * 0.14; x: app.fs * 0.6; y: app.fs * 0.68; rotation: -29 }
        Rectangle { color: 'white'; width: app.fs; height: app.fs * 0.14; x: app.fs * 0.6; y: app.fs * 1.18; rotation: 29 }
        Repeater {
            model: [[0.65, 1], [1.55, 0.5], [1.55, 1.5]]
            Rectangle { color: 'white'; width: app.fs * 0.48; height: width; radius: width / 2; x: app.fs * (modelData[0] - 0.24); y: app.fs * (modelData[1] - 0.24) }
        }
    }
    BotonVista {      // al lado: borrar
        visible: bCompartir.visible
        x: bCompartir.x - width - app.fs * 0.3
        y: marco.y
        leyenda: 'Borrar'
        onActivado: { app.borrar = app.pagina; app.ir('borrar') }
        Rectangle { color: 'white'; width: app.fs * 0.4; height: app.fs * 0.14; x: app.fs * 0.9; y: app.fs * 0.34 }
        Rectangle { color: 'white'; width: app.fs * 1.1; height: app.fs * 0.16; x: app.fs * 0.55; y: app.fs * 0.5 }
        Rectangle { color: 'white'; width: app.fs * 0.8; height: app.fs * 0.9; x: app.fs * 0.7; y: app.fs * 0.74; radius: app.fs * 0.1 }
    }
    Rectangle {       // acostado no hay título: el nombre va abajo
        visible: app.conArchivo && app.soloImagen
        x: marco.x
        y: marco.y + marco.height - height
        width: Math.min(tGuardado.implicitWidth + app.fs, marco.width)
        height: tGuardado.implicitHeight + app.fs * 0.4
        color: 'black'
        Text {
            id: tGuardado
            anchors.verticalCenter: parent.verticalCenter
            x: app.fs * 0.5
            width: parent.width - app.fs
            text: app.conArchivo ? app.textoArriba() : ''
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: 'white'
            font.pixelSize: app.fs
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
        width: tGrabar.visible ? tGrabar.implicitWidth + app.fs * 2.4 : app.fs * 2.2
        leyenda: paso === '' ? 'Grabar' : 'Dejar de grabar'
        onActivado: app.alternarGrabar()
        Rectangle {       // redondo: grabar. Cuadrado: detener
            x: app.fs * 0.5
            anchors.verticalCenter: parent.verticalCenter
            width: app.fs * 1.2
            height: width
            radius: bGrabar.paso === '' ? width / 2 : 0
            color: 'red'
        }
        Text {
            id: tGrabar
            visible: bGrabar.paso !== ''
            x: app.fs * 1.9
            anchors.verticalCenter: parent.verticalCenter
            text: bGrabar.paso === 'grabando' ? Math.floor(bGrabar.segundos / 60) + ':' + ('0' + bGrabar.segundos % 60).slice(-2) : bGrabar.paso === 'abriendo' ? 'Abriendo' : 'Guardando'
            color: 'white'
            font.pixelSize: app.fs
            font.bold: true
            Accessible.ignored: true
        }
    }
    BotonVista {      // abajo a la derecha: que grabe sola o no
        id: bAuto
        readonly property bool puesto: app.grabaSola(app.actual)
        x: marco.x + marco.width - width
        y: marco.y + marco.height - height
        width: tAuto.implicitWidth + app.fs
        color: puesto ? 'white' : 'black'
        leyenda: 'Grabar sola al detectar: ' + (puesto ? 'sí' : 'no')
        onActivado: app.alternarAuto()
        Text {
            id: tAuto
            anchors.centerIn: parent
            text: bAuto.puesto ? 'AUTO: SÍ' : 'AUTO: NO'
            color: bAuto.puesto ? 'black' : 'white'
            font.pixelSize: app.fs
            font.bold: true
            Accessible.ignored: true
        }
    }
    // El nombre de la cámara, abajo a la izquierda de la imagen. Al tocarlo se cambia
    Rectangle {
        visible: app.pagina === 'ver' && marco.visible
        x: marco.x
        y: marco.y + marco.height - height
        width: Math.min(tNombre.implicitWidth + app.fs, marco.width - bAuto.width - app.fs * 0.5)
        height: tNombre.implicitHeight + app.fs * 0.6
        color: aNombre.pressed ? 'white' : 'black'
        border.color: 'white'
        border.width: 3
        radius: app.fs * 0.3
        Accessible.role: Accessible.Button
        Accessible.name: app.nombreCam(app.actual) + '. Cambiar el nombre'
        Accessible.onPressAction: app.escribir('nombre')
        Text {
            id: tNombre
            anchors.verticalCenter: parent.verticalCenter
            x: app.fs * 0.5
            width: parent.width - app.fs
            text: app.nombreCam(app.actual)
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: aNombre.pressed ? 'black' : 'white'
            font.pixelSize: app.fs
            font.bold: true
            Accessible.ignored: true
        }
        MouseArea { id: aNombre; anchors.fill: parent; enabled: !app.explorar; onClicked: app.escribir('nombre') }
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
    Column {
        id: col
        visible: !app.soloImagen
        x: app.fs * 0.5
        y: Math.max(marco.visible ? marco.y + marco.height : 0, entrada.visible ? entrada.y + entrada.height : 0, cabeza.y + cabeza.height) + app.fs * 0.4
        width: app.width - app.fs
        height: app.height - y - app.fs * 0.5
        spacing: app.fs * 0.4
        Repeater {
            id: rep
            model: app.soloImagen ? 0 : app.filas.length
            Rectangle {
                id: fila
                readonly property string nombre: app.filas[index] ? app.filas[index].t : ''
                readonly property bool esta: app.explorar && app.marcada === index + 1 || zona.pressed
                width: col.width
                height: Math.min(app.fs * 6, Math.max(0, (col.height - col.spacing * (rep.count - 1)) / rep.count))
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
