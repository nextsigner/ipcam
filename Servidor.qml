import QtQuick

// Conexión con wsrun por HTTP: en la red de casa (http://IP:8766) o desde
// internet con ngrok (https://....ngrok-free.dev). Prueba las dos y usa la que
// contesta. Cada pedido va firmado: la clave nunca viaja (ver README de wsrun).

Item {
    id: s
    property var red: null              // Transferencia, del plugin
    property string local: ""           // dirección en la red de casa
    property string internet: ""        // dirección de ngrok
    property string clave: ""

    property bool conectado: false
    property bool probando: false
    property string base: ""            // la que contestó
    property string pc: ""
    property string error: ""
    property string nonce: ""
    property var pedidos: ({})          // número de pedido -> {fin, avance}
    property int intento: 0
    readonly property bool porInternet: conectado && base === limpiar(internet, false)

    function limpiar(t, esLocal) {
        t = String(t).trim().replace(/\/+$/, "")
        if (t === "") return ""
        if (esLocal) {                  // se acepta la IP sola o la dirección de jsonwss
            let host = t.replace(/^\w+:\/\//, "").split("/")[0]
            let puerto = /^https?:/.test(t) && /:\d+$/.test(host) ? "" : ":8766"
            return "http://" + (puerto !== "" ? host.replace(/:\d+$/, "") : host) + puerto
        }
        t = t.replace(/^wss:/, "https:").replace(/^ws:/, "http:")
        return /^https?:\/\//.test(t) ? t : "https://" + t
    }

    Connections {
        target: s.red
        function onTerminado(pedido, estado, cuerpo, error) {
            let p = s.pedidos[pedido]
            delete s.pedidos[pedido]
            if (p) p.fin(estado, cuerpo, error)
        }
        function onProgreso(pedido, parte) {
            let p = s.pedidos[pedido]
            if (p && p.avance) p.avance(parte)
        }
    }
    function leer(t) { try { return JSON.parse(t) } catch (e) { return null } }

    function mandar(metodo, url, cab, subir, bajar, fin, avance) {
        cab["ngrok-skip-browser-warning"] = "1"
        let n = red.pedir(metodo, url, cab, subir, bajar)
        pedidos[n] = { fin: fin, avance: avance }
    }

    // ---------- Conectar ----------
    Timer { id: tope; interval: 8000; onTriggered: s.cerrarIntento("La PC no contesta") }
    property var esperando: []
    function cerrarIntento(e) {
        tope.stop()
        intento++
        probando = false
        conectado = e === ""
        error = e
        let L = esperando
        esperando = []
        for (let f of L) f(e === "")
    }
    function conectar(listo) {
        if (listo) esperando.push(listo)
        if (probando || !red) return
        let urls = [limpiar(local, true), limpiar(internet, false)].filter(u => u !== "")
        if (urls.length === 0) { cerrarIntento("Falta la dirección de la PC (Ajustes)"); return }
        if (clave.trim() === "") { cerrarIntento("Falta la clave de wsrun (Ajustes)"); return }
        probando = true
        let este = ++intento
        let faltan = urls.length
        let vieja = false
        tope.restart()
        for (let u of urls) {
            mandar("GET", u + "/mix/estado", {}, "", "", function (estado, cuerpo) {
                if (este !== s.intento) return
                let o = estado === 200 ? s.leer(cuerpo) : null
                if (o && o.nonce) {
                    s.base = u; s.nonce = o.nonce; s.pc = o.host || ""
                    s.cerrarIntento("")
                    return
                }
                if (estado > 0) vieja = true
                if (--faltan === 0)
                    s.cerrarIntento(vieja ? "La PC contesta, pero no es wsrun 1.4 o más nuevo" : "La PC no contesta")
            }, null)
        }
    }

    // ---------- Pedidos firmados ----------
    // fin(ok, datos, error): datos = la respuesta JSON, si no se bajó a un archivo
    function pedir(metodo, ruta, opciones, fin) {
        if (!conectado) {
            conectar(function (ok) { if (ok) s.firmado(metodo, ruta, opciones, fin, true); else fin(false, null, s.error) })
            return
        }
        firmado(metodo, ruta, opciones, fin, true)
    }
    function firmado(metodo, ruta, opciones, fin, reintentar) {
        opciones = opciones || {}
        let id = Date.now().toString(36) + Math.floor(Math.random() * 1e9).toString(36) + "xxxx"
        let firma = Qt.md5([clave.trim(), nonce, id, "mix", metodo, ruta].join("|"))
        let url = base + ruta.split("/").map(encodeURIComponent).join("/")
        mandar(metodo, url, { "X-Id": id, "X-Firma": firma }, opciones.subir || "", opciones.bajar || "",
            function (estado, cuerpo, error) {
                let o = s.leer(cuerpo)
                if (estado >= 200 && estado < 300) { fin(true, o, ""); return }
                if (estado === 403 && o && o.nonce && o.nonce !== s.nonce && reintentar) {
                    s.nonce = o.nonce         // wsrun se reinició: se firma de nuevo
                    s.firmado(metodo, ruta, opciones, fin, false)
                    return
                }
                if (estado === 0) {
                    s.conectado = false
                    if (reintentar) {         // por si cambió de red
                        s.conectar(function (ok) {
                            if (ok) s.firmado(metodo, ruta, opciones, fin, false)
                            else fin(false, null, s.error)
                        })
                        return
                    }
                }
                fin(false, null, o && o.error ? o.error : estado === 404 ? "No está en la PC" : (error || "Error " + estado))
            }, opciones.avance || null)
    }
}
