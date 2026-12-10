import QtQuick
import QtQuick.Controls
import QtCore
import QtWebSockets
import "Truco.js" as T

// TRUCO VISIÓN: truco argentino para personas ciegas, para Runik.
//
// Juega en las mismas mesas que el Truco común (github.com/nextsigner/truco):
// mismas reglas (Truco.js), mismos mensajes JSON, mismo jsonwss o servidor en
// el celular. Un jugador ciego con Truco Visión puede jugar contra alguien que
// usa el Truco común, en cualquiera de los dos papeles (crear la mesa o unirse).
//
// LA PANTALLA MUESTRA UNA SOLA COSA POR VEZ, OCUPANDO TODA LA PANTALLA:
// una carta, un canto, una opción. Siempre con los mismos gestos:
//   - Deslizar con DOS DEDOS a la izquierda / derecha: siguiente / anterior.
//   - DOBLE TOQUE: juega la carta o hace lo que dice la pantalla.
//   - Un toque (con TalkBack: apoyar el dedo): repite lo que hay en pantalla.
//   - Dos dedos hacia ARRIBA: cómo va la partida (puntos, tus cartas, la mesa, el turno).
//   - Dos dedos hacia ABAJO: repite lo último que pasó.
//   - Gesto ATRÁS: vuelve (o pregunta si querés salir).
// Con TalkBack prendido funciona igual, gracias a accesibilidad.exploracionPropia
// de Runik (la capa que le pasa el dedo de TalkBack a la app).
//
// Mensajes (todos con "app":"truco"), iguales al Truco común:
//   invitado  -> {"t":"unirse", "uid", "nombre"}
//   invitado  -> {"t":"accion", "uid", "accion": {"accion":"jugar","carta":"7e"}}
//   anfitrión -> {"t":"estado", "host": uid, "estado": {...}}
//   anfitrión -> {"t":"error",  "para": uid, "texto": "No es tu turno"}

Item {
    id: r
    anchors.fill: parent

    property real fs: 16
    property real escala: 1.6
    readonly property real f: fs * escala
    readonly property real m: f * 0.4

    // ---------- Partida y conexión (igual que el Truco común) ----------
    property string rol: ""             // "" (inicio) | "anfitrion" | "invitado"
    property var est: null              // estado de trabajo (solo el anfitrión)
    property var estado: null           // estado que se muestra
    property string hostUid: ""
    property int ultimoAviso: -1
    property string error: ""
    property var voz: null
    property bool servidorPropio: false
    property var clientesSrv: []
    readonly property int puertoPropio: 8765

    readonly property bool conectado: ws.status === WebSocket.Open
    readonly property bool hayRunik: typeof accesibilidad !== "undefined"
    readonly property bool hayTalkback: hayRunik && accesibilidad.talkback === true
    readonly property int yo: estado ? T.indiceDe(estado, cfg.uid) : -1
    readonly property int vista: yo >= 0 ? yo : 0
    readonly property int rival: 1 - vista
    readonly property bool puedoJugar: estado !== null && yo >= 0 && T.puedeJugar(estado, yo)

    // ---------- Interfaz de pantalla completa ----------
    // pantalla: inicio | juego | menu | mentir | abandonar | salir | editar
    property string pantalla: "inicio"
    property string volverA: "inicio"   // a dónde vuelve menu / salir / editar
    property var items: []              // lo que se recorre con dos dedos
    property int indice: 0
    readonly property var actual: items.length > 0 && indice >= 0 && indice < items.length ? items[indice] : null
    property string ultimoDicho: ""
    property string turnoDicho: ""
    property int manoDicha: -1
    property bool habiaPendiente: false
    property string editando: ""        // nombre | mesa | servidor

    readonly property color cAmarillo: "#ffe14d"
    readonly property color cVerde: "#3ccf7a"
    readonly property color cRojo: "#ff6b6b"
    readonly property color cCeleste: "#6fc8ff"

    Settings {
        id: cfg
        category: "runik-truco-vision"   // aparte del Truco común: otro uid, por si están los dos en un celular
        property string servidor: "ws://192.168.1.12:8765"
        property string nombre: ""
        property string mesa: "1"
        property string uid: ""
        property int meta: 30
        property bool conFlor: false
        property int faltas: 2
        property bool imagenes: true
        property string guardado: ""
        property bool autoBuscar: true   // al unirse, busca solo el servidor de truco en la red
    }

    // ---------- Servidor propio (hace lo mismo que jsonwss) ----------
    WebSocketServer {
        id: srv
        host: "0.0.0.0"
        port: r.puertoPropio
        listen: r.servidorPropio
        accept: true
        onClientConnected: (c) => {
            r.clientesSrv = r.clientesSrv.concat([c])
            c.textMessageReceived.connect((msg) => {
                let sala = r.salaDe(c)
                for (let o of r.clientesSrv)
                    if (o !== c && r.salaDe(o) === sala && o.status === WebSocket.Open) o.sendTextMessage(msg)
            })
            c.statusChanged.connect(() => {
                if (c.status === WebSocket.Closed || c.status === WebSocket.Error)
                    r.clientesSrv = r.clientesSrv.filter(o => o !== c)
            })
        }
        onErrorStringChanged: if (errorString !== "") r.mostrarError("No se pudo crear el servidor: " + errorString)
    }

    // ---------- Conexión ----------
    WebSocket {
        id: ws
        active: false
        onStatusChanged: {
            if (status === WebSocket.Open) {
                r.error = ""
                if (r.rol === "anfitrion") r.publicar()
                else r.pedirLugar()
                r.armar(false)
            } else if (status === WebSocket.Error) {
                r.mostrarError("Error de conexión")
                r.armar(false)
            }
        }
        onTextMessageReceived: (msg) => r.recibir(msg)
    }
    Timer {
        interval: 4000
        repeat: true
        running: r.rol !== "" && !r.conectado && ws.status !== WebSocket.Connecting
        onTriggered: { ws.active = false; ws.active = true }
    }
    Timer {
        interval: 10000
        running: ws.status === WebSocket.Connecting
        onTriggered: {
            r.mostrarError("El servidor no responde. Fijate que la mesa esté creada y que los dos celulares estén en la misma Wi-Fi")
            ws.active = false
        }
    }
    Timer {
        interval: 5000
        repeat: true
        running: r.rol === "anfitrion" && r.conectado
        onTriggered: r.enviar({ t: "estado", host: cfg.uid, estado: r.est })
    }
    Timer {
        interval: 3000
        repeat: true
        running: r.rol === "invitado" && r.conectado && r.yo < 0
                 && !(r.estado && r.estado.jugadores.length >= 2)
        onTriggered: r.pedirLugar()
    }
    Timer { id: tSalir; interval: 700; onTriggered: r.salir() }

    function urlSala() {
        let s = cfg.servidor.trim().replace(/\/+$/, "")
        if (servidorPropio) s = "ws://127.0.0.1:" + puertoPropio
        if (s.indexOf("ws://") !== 0 && s.indexOf("wss://") !== 0) s = "ws://" + s
        if (s.indexOf("ws://") === 0 && !/:\d+$/.test(s)) s += ":" + puertoPropio
        return s + "/truco-" + nombreMesa()
    }
    function salaDe(c) {
        try {
            let u = String(c.url)
            let k = u.indexOf("/", u.indexOf("//") + 2)
            return k >= 0 ? u.slice(k) : ""
        } catch (e) { return "" }
    }
    function misIps() {
        try {
            let L = unik.getLocalIps()
            let a = []
            for (let i = 0; i < L.length; i++) a.push(String(L[i]))
            return a
        } catch (e) { return [] }
    }
    function textoIps() {
        let a = misIps()
        return a.length ? a.join(" o ") : "no se encontró la IP, fijate que esté prendido el Wi-Fi"
    }
    // La IP dicha de a números: "192 punto 168 punto 0 punto 50"
    function ipsHabladas() {
        let a = misIps()
        if (!a.length) return textoIps()
        return a.map(ip => ip.split(".").join(" punto ")).join(", o ")
    }
    function nombreMesa() {
        let n = cfg.mesa.trim().toLowerCase().replace(/[^a-z0-9]+/g, "-")
        return n !== "" ? n : "1"
    }
    function miNombre() {
        let n = cfg.nombre.trim()
        return (n !== "" ? n : (Qt.platform.os === "android" ? "Android" : "PC")).slice(0, 20)
    }
    function servidorHablado() {
        let s = cfg.servidor.trim().replace(/^wss?:\/\//, "")
        return s.replace(/\./g, " punto ").replace(/:/g, " puerto ")
    }

    // ---------- Búsqueda automática del servidor de truco en la red ----------
    // Prueba todas las IPs de la red Wi-Fi (x.x.x.1 a x.x.x.254) en el puerto 8765,
    // todas a la vez. Las que contestan son servidores (otro celular con "Crear
    // servidor y mesa" o jsonwss). Después espera unos segundos el estado de la
    // mesa (el que creó la mesa lo repite cada 5 s) para elegir la mejor:
    //   1) una partida tuya (para volver a entrar), 2) una mesa esperando rival,
    //   3) cualquier mesa de truco, 4) cualquier servidor que contestó.
    property bool buscando: false
    property var sondas: []
    property var alEncontrar: null
    function ipsDeRed() {
        let mias = misIps()
        let redes = []
        for (let ip of mias) {
            let m = /^(\d+)\.(\d+)\.(\d+)\.(\d+)$/.exec(ip)
            if (m && m[1] !== "127") {
                let base = m[1] + "." + m[2] + "." + m[3]
                if (redes.indexOf(base) < 0) redes.push(base)
            }
        }
        let L = []
        for (let b of redes.slice(0, 2))
            for (let i = 1; i < 255; i++) {
                let ip = b + "." + i
                if (mias.indexOf(ip) < 0) L.push(ip)
            }
        return L
    }
    function ipHablada(ip) { return String(ip).split(".").join(" punto ") }
    function buscarServidor(luego) {
        if (buscando) { hablar("Ya estoy buscando el servidor. Esperá un momento"); return }
        let L = ipsDeRed()
        if (!L.length) {
            hablar("No encontré la red Wi-Fi de este celular. Fijate que esté prendido el Wi-Fi")
            if (luego) luego(null)
            return
        }
        buscando = true
        alEncontrar = luego
        armar(false)
        hablar("Buscando un servidor de truco en tu red. Esperá unos segundos")
        let S = []
        for (let ip of L) {
            try {
                let so = Qt.createQmlObject("import QtWebSockets; WebSocket { property string ip: \"\"; property var est: null; property bool abierto: false }", r, "sonda")
                so.ip = ip
                so.statusChanged.connect(() => {
                    if (so.status === WebSocket.Open) so.abierto = true
                })
                so.textMessageReceived.connect((msg) => {
                    try {
                        let d = JSON.parse(msg)
                        if (d && d.app === "truco" && d.t === "estado" && d.estado && d.estado.jugadores) {
                            so.est = d.estado
                            tEsperaEstado.interval = 300      // ya hay una mesa: termina enseguida
                            tEsperaEstado.restart()
                        }
                    } catch (e) {}
                })
                so.url = "ws://" + ip + ":" + puertoPropio + "/truco-" + nombreMesa()
                so.active = true
                S.push(so)
            } catch (e) {}
        }
        sondas = S
        tConectarSondas.restart()
    }
    Timer {     // 1) 4 s para que contesten los servidores
        id: tConectarSondas
        interval: 4000
        onTriggered: {
            let abiertas = r.sondas.filter(so => so.abierto)
            for (let so of r.sondas) if (!so.abierto) { try { so.active = false; so.destroy() } catch (e) {} }
            r.sondas = abiertas
            if (!abiertas.length) { r.terminarBusqueda(); return }
            r.hablar(abiertas.length === 1 ? "Encontré un servidor. Buscando la mesa " + r.cfgMesa()
                                           : "Encontré " + abiertas.length + " servidores. Buscando la mesa " + r.cfgMesa())
            tEsperaEstado.interval = 6000
            tEsperaEstado.restart()
        }
    }
    Timer {     // 2) hasta 6 s esperando el estado de la mesa
        id: tEsperaEstado
        interval: 6000
        onTriggered: r.terminarBusqueda()
    }
    function cfgMesa() { return cfg.mesa }
    function terminarBusqueda() {
        tConectarSondas.stop()
        tEsperaEstado.stop()
        let S = sondas
        let elegir = (f) => { for (let so of S) if (f(so)) return so; return null }
        let mia = elegir(so => so.est && T.indiceDe(so.est, cfg.uid) >= 0)
        let libre = elegir(so => so.est && so.est.jugadores.length < 2)
        let conMesa = elegir(so => so.est !== null)
        let so = mia || libre || conMesa || (S.length ? S[0] : null)
        let ip = so ? so.ip : ""
        let t
        if (!so) t = "No encontré ningún servidor de truco en tu red. Fijate que la otra persona haya creado la mesa y que estén en la misma Wi-Fi"
        else if (mia) t = "Encontré tu partida en " + ipHablada(ip)
        else if (libre) t = "Encontré la mesa " + cfg.mesa + " esperando rival, en " + ipHablada(ip)
        else if (conMesa) t = "Encontré la mesa " + cfg.mesa + " en " + ipHablada(ip) + ", pero ya tiene dos jugadores"
        else t = "Encontré un servidor en " + ipHablada(ip) + ", pero todavía no tiene la mesa " + cfg.mesa
        for (let x of S) { try { x.active = false; x.destroy() } catch (e) {} }
        sondas = []
        buscando = false
        armar(false)
        let f = alEncontrar
        alEncontrar = null
        if (f) f(so ? ip : null, t)
        else hablar(t)
    }
    // Unirse buscando antes el servidor (si está activada la búsqueda automática)
    function unirmeBuscando() {
        if (!cfg.autoBuscar) { unirme(); return }
        buscarServidor((ip, t) => {
            if (ip) { cfg.servidor = "ws://" + ip + ":" + puertoPropio; unirme(); hablar(t + ". Entrando a la mesa") }
            else hablar(t + ". Podés volver a buscar, o apagar la búsqueda automática y escribir el servidor a mano")
        })
    }

    function conectar() {
        ws.active = false
        ws.url = urlSala()
        ws.active = true
    }
    function enviar(obj) {
        if (!conectado) return
        obj.app = "truco"
        obj.mesa = nombreMesa()
        ws.sendTextMessage(JSON.stringify(obj))
    }
    function pedirLugar() { enviar({ t: "unirse", uid: cfg.uid, nombre: miNombre() }) }

    function crearServidor() { crearMesa(true) }
    function crearMesa(propio) {
        servidorPropio = propio === true
        let g = null
        try { g = JSON.parse(cfg.guardado) } catch (e) {}
        if (g && g.mesa === nombreMesa() && g.estado && g.estado.fase !== "finPartida" && g.estado.fase !== "abandonada"
                && g.estado.jugadores && g.estado.flor && g.estado.envido && g.estado.envido.dicho && T.indiceDe(g.estado, cfg.uid) === 0) {
            est = g.estado
        } else {
            est = T.nuevaPartida(cfg.meta, cfg.conFlor, cfg.faltas)
        }
        T.agregarJugador(est, cfg.uid, miNombre())
        rol = "anfitrion"
        hostUid = cfg.uid
        irA("juego")
        publicar()
        conectar()
    }
    function unirme() {
        servidorPropio = false
        estado = null
        rol = "invitado"
        irA("juego")
        conectar()
    }
    function salir() {
        tSalir.stop()
        rol = ""
        ws.active = false
        for (let c of clientesSrv) { try { c.active = false } catch (e) {} }
        clientesSrv = []
        servidorPropio = false
        estado = null
        est = null
        ultimoAviso = -1
        turnoDicho = ""
        manoDicha = -1
        habiaPendiente = false
        irA("inicio")
    }
    function abandonarPartida() {
        if (estado && yo >= 0 && estado.fase !== "abandonada" && estado.jugadores.length >= 2) {
            hacer({ accion: "abandonar" })
            hablar("Abandonaste la partida")
            tSalir.restart()
        } else {
            salir()
        }
    }
    function partidaNueva() {
        if (rol !== "anfitrion") return
        est = T.nuevaPartida(cfg.meta, cfg.conFlor, cfg.faltas)
        T.agregarJugador(est, cfg.uid, miNombre())
        manoDicha = -1
        irA("juego")
        publicar()
    }
    function publicar() {
        if (!est) return
        estado = JSON.parse(JSON.stringify(est))
        cfg.guardado = JSON.stringify({ mesa: nombreMesa(), estado: est })
        enviar({ t: "estado", host: cfg.uid, estado: est })
    }
    function hacer(accion) {
        if (rol === "anfitrion") {
            let err = T.aplicar(est, yo, accion)
            if (err !== "") mostrarError(err)
            publicar()
        } else {
            enviar({ t: "accion", uid: cfg.uid, accion: accion })
        }
    }
    function recibir(msg) {
        let d
        try { d = JSON.parse(msg) } catch (e) { return }
        if (!d || typeof d !== "object" || d.app !== "truco") return
        if (rol === "anfitrion") {
            if (d.t === "unirse" && typeof d.uid === "string" && d.uid !== cfg.uid) {
                T.agregarJugador(est, d.uid, String(d.nombre || "Rival").slice(0, 20))
                publicar()
            } else if (d.t === "accion" && typeof d.uid === "string") {
                let i = T.indiceDe(est, d.uid)
                if (i < 0) return
                let err = T.aplicar(est, i, d.accion)
                if (err !== "") enviar({ t: "error", para: d.uid, texto: err })
                publicar()
            } else if (d.t === "estado" && d.host !== cfg.uid) {
                mostrarError("Otra persona ya abrió la mesa " + nombreMesa() + ". Salí y usá otro nombre de mesa, o unite a esa")
            }
        } else if (rol === "invitado") {
            if (d.t === "estado" && d.estado && d.estado.jugadores) {
                hostUid = d.host
                if (!estado || d.estado.partida !== estado.partida || d.estado.version !== estado.version)
                    estado = d.estado
            } else if (d.t === "error" && d.para === cfg.uid) {
                mostrarError(d.texto)
            }
        }
    }
    function mostrarError(t) {
        error = t
        hablar(t)
    }

    // ---------- Voz ----------
    function crearVoz() {
        try {
            voz = Qt.createQmlObject("import QtQuick; import QtTextToSpeech; TextToSpeech { }", r, "voz")
            try { voz.locale = Qt.locale("es_AR") } catch (e) {}
        } catch (e) { voz = null }
    }
    // Habla por el mejor medio: TalkBack, la voz de Runik o Qt Text to Speech
    function hablar(t) {
        if (!t) return
        ultimoDicho = t
        console.log("Voz: " + t)
        if (hayTalkback) { try { accesibilidad.anunciar(t); return } catch (e) {} }
        if (hayRunik && typeof accesibilidad.decir === "function") { try { accesibilidad.decir(t); return } catch (e) {} }
        if (voz) { try { voz.stop(); voz.say(t); return } catch (e) {} }
        try { r.Accessible.announce(t) } catch (e) {}
    }
    function vibrar(ms) {
        try { if (typeof dispositivo !== "undefined") dispositivo.vibrar(ms) } catch (e) {}
    }

    // ---------- Textos ----------
    function nombreLado(i) {
        if (!estado) return ""
        return i === yo ? "Vos" : T.nombre(estado, i)
    }
    function listaCartas(L) {
        let n = L.map(T.nombreCarta)
        if (n.length <= 1) return n.join("")
        return n.slice(0, -1).join(", ") + " y " + n[n.length - 1]
    }
    function listaTextos(L) {
        if (L.length <= 1) return L.join("")
        return L.slice(0, -1).join(", ") + " o " + L[L.length - 1]
    }
    function textoTurno() {
        if (!estado) return conectado ? "Buscando la mesa " + nombreMesa() : "Conectando"
        if (estado.fase === "esperando")
            return servidorPropio ? "Esperando rival. Que ponga de servidor " + ipsHabladas() : "Esperando rival"
        if (estado.fase === "finPartida" || estado.fase === "abandonada") return estado.resumen
        if (estado.fase === "finMano") {
            if (estado.envido.estado !== "porMostrar") return estado.resumen
            return estado.resumen + (estado.envido.ganador === yo
                   ? ". Tenés que mostrar los tantos"
                   : ". Esperando que " + T.nombre(estado, estado.envido.ganador) + " muestre los tantos")
        }
        if (estado.pendiente && estado.pendiente.tipo === "tantos") {
            let pt = T.textoPendiente(estado)
            if (estado.pendiente.a !== yo) return pt
            return yo === estado.manoDe ? "Envido querido: cantá tus tantos" : pt + ". ¿Son buenas?"
        }
        if (estado.pendiente) {
            let p = T.textoPendiente(estado)
            return estado.pendiente.a === yo ? p + ". ¿Querés?" : p + ". Esperando respuesta"
        }
        if (yo < 0) return "Le toca a " + T.nombre(estado, estado.turno)
        return estado.turno === yo ? "Te toca jugar" : "Le toca a " + T.nombre(estado, estado.turno)
    }
    function textoMisCartas() {
        if (!estado || yo < 0) return ""
        let c = estado.cartas[yo]
        let t = c.length === 0 ? "No te quedan cartas"
              : (c.length === 1 ? "Te queda el " : "Tus cartas: ") + listaCartas(c)
        if (estado.iniciales[yo].length === 3)
            t += T.tieneFlor(estado, yo) ? ". Tenés flor de " + T.valorFlor(estado.iniciales[yo])
                                         : ". Tu envido: " + T.envidoDe(estado.iniciales[yo])
        return t
    }
    function textoBaza(i) {
        let cr = estado.jugadas[rival].length > i ? estado.jugadas[rival][i] : ""
        let cy = estado.jugadas[vista].length > i ? estado.jugadas[vista][i] : ""
        let g = estado.bazas.length > i ? estado.bazas[i] : -2
        let t = ["Primera", "Segunda", "Tercera"][i] + ": "
        t += (cy !== "" ? nombreLado(vista) + " " + T.nombreCarta(cy) : nombreLado(vista) + " todavía no jugó")
           + ", " + (cr !== "" ? nombreLado(rival) + " " + T.nombreCarta(cr) : nombreLado(rival) + " todavía no jugó")
        if (g === -1) t += ", parda"
        else if (g >= 0) t += (g === yo ? ", la ganaste vos" : ", la ganó " + nombreLado(g))
        return t
    }
    function textoMesa() {
        if (!estado || estado.jugadores.length < 2 || estado.fase === "esperando") return textoTurno()
        let p = []
        for (let i = 0; i < 3; i++)
            if (estado.jugadas[0].length > i || estado.jugadas[1].length > i) p.push(textoBaza(i))
        let n = estado.cartas[rival].length
        let t = p.length ? p.join(". ") : "Todavía no se jugó ninguna carta"
        t += ". A " + nombreLado(rival) + (n === 1 ? " le queda 1 carta" : " le quedan " + n + " cartas")
        return t
    }
    function textoPuntos() {
        if (!estado || estado.jugadores.length < 2) return ""
        let pv = estado.puntos[vista], pr = estado.puntos[rival]
        let malas = (x) => estado.meta === 30 ? (x < 15 ? " en las malas" : " en las buenas") : ""
        return nombreLado(vista) + " " + pv + malas(pv) + ", " + nombreLado(rival) + " " + pr + malas(pr)
               + ". Partida a " + estado.meta + (estado.conFlor ? ", con flor" : ", sin flor")
    }
    function resumenEstado() {
        if (!estado) return textoTurno()
        if (estado.jugadores.length < 2 || estado.fase === "esperando") return textoTurno()
        let t = textoPuntos() + ". "
        if (estado.fase === "jugando") {
            t += (estado.manoDe === yo ? "Sos mano. " : "Es mano " + nombreLado(estado.manoDe) + ". ")
            if (yo >= 0) t += textoMisCartas() + ". "
            t += textoMesa() + ". "
            if (estado.truco.valor > 1) t += "La mano vale " + estado.truco.valor + ". "
        }
        return t + textoTurno()
    }
    function textoAyuda() {
        return "Truco Visión. En la pantalla hay una sola cosa por vez: una carta, un canto o una opción. "
             + "Deslizá con dos dedos a la izquierda o a la derecha para pasar a la siguiente o a la anterior. "
             + "Tocá dos veces para jugar la carta o hacer lo que dice la pantalla. "
             + "Un toque repite lo que hay en pantalla. "
             + "Con dos dedos hacia arriba escuchás cómo va la partida, y hacia abajo lo último que pasó. "
             + "Con el gesto Atrás volvés, o salís del juego. "
             + "Cuando te cantan algo, primero aparecen las respuestas. Cuando te toca, el celular vibra."
    }

    // ---------- Lo que se recorre en cada pantalla ----------
    // Cada elemento: { clave, tipo: carta|canto|opcion|info, texto, voz, carta, ir }
    function op(clave, texto, voz, ir, tipo) {
        return { clave: clave, tipo: tipo || "opcion", texto: texto, voz: voz || texto, ir: ir || null, carta: "" }
    }
    function itemsInicio() {
        return [
            buscando ? op("unirme", "Buscando servidor…", "Buscando un servidor de truco en tu red. Esperá unos segundos",
                          () => hablar("Ya estoy buscando el servidor. Esperá un momento"))
            : op("unirme", "Unirme a la mesa " + cfg.mesa,
                 "Unirme a la mesa " + cfg.mesa + (cfg.autoBuscar ? ". Busca solo el servidor en tu red"
                                                                  : ", en el servidor " + servidorHablado()) + ". Tocá dos veces para entrar",
                 () => unirmeBuscando()),
            op("propio", "Crear servidor y mesa en este celular",
               "Crear servidor y mesa en este celular. Tu rival tiene que poner la IP de este celular", () => crearServidor()),
            op("json", "Crear mesa en jsonwss", "Crear mesa en el servidor jsonwss", () => crearMesa(false)),
            op("nombre", "Tu nombre: " + miNombre(), "Tu nombre: " + miNombre() + ". Tocá dos veces para cambiarlo", () => editar("nombre")),
            op("mesa", "Mesa: " + cfg.mesa, "Nombre de la mesa: " + cfg.mesa + ". Tocá dos veces para cambiarlo", () => editar("mesa")),
            op("auto", "Buscar el servidor solo: " + (cfg.autoBuscar ? "Sí" : "No"),
               "Buscar el servidor solo en la red: " + (cfg.autoBuscar ? "activado" : "desactivado") + ". Tocá dos veces para cambiar",
               () => { cfg.autoBuscar = !cfg.autoBuscar; refrescarYDecir() }),
            op("servidor", "Servidor: " + cfg.servidor, "Servidor: " + servidorHablado() + ". Tocá dos veces para cambiarlo", () => editar("servidor")),
            op("meta", "Partida a " + cfg.meta + " puntos", "Partida a " + cfg.meta + " puntos. Tocá dos veces para cambiar a " + (cfg.meta === 30 ? 15 : 30),
               () => { cfg.meta = cfg.meta === 30 ? 15 : 30; refrescarYDecir() }),
            op("flor", cfg.conFlor ? "Con flor" : "Sin flor", (cfg.conFlor ? "Con flor" : "Sin flor") + ". Tocá dos veces para cambiar",
               () => { cfg.conFlor = !cfg.conFlor; refrescarYDecir() }),
            op("faltas", cfg.faltas === 1 ? "A una falta" : "A dos faltas",
               "Falta envido " + (cfg.faltas === 1 ? "a una falta" : "a dos faltas") + ". Tocá dos veces para cambiar",
               () => { cfg.faltas = cfg.faltas === 1 ? 2 : 1; refrescarYDecir() }),
            op("ayuda", "Cómo se usa", "Cómo se usa. Tocá dos veces para escuchar la ayuda", () => hablar(textoAyuda()), "info")
        ]
    }
    function itemsJuego() {
        let info = [
            op("estado", "Cómo va la partida", "Cómo va la partida. Tocá dos veces para escucharlo", () => hablar(resumenEstado()), "info"),
            op("lamesa", "La mesa", "La mesa: lo que se jugó. Tocá dos veces para escucharlo", () => hablar(textoMesa()), "info"),
            op("menu", "Menú", "Menú. Tocá dos veces para abrirlo", () => irA("menu"), "info")
        ]
        if (!estado || estado.fase === "esperando") {
            let t = !conectado ? (ws.status === WebSocket.Connecting ? "Conectando" : "Sin conexión. Reintentando")
                  : !estado ? "Buscando la mesa " + nombreMesa()
                  : servidorPropio ? "Esperando rival. Tu IP: " + textoIps()
                  : "Mesa " + nombreMesa() + ". Esperando rival"
            let v = !conectado || !estado ? t
                  : servidorPropio ? "Esperando rival. Tu rival tiene que poner de servidor " + ipsHabladas() + ", y la mesa " + cfg.mesa
                  : "Mesa " + cfg.mesa + " creada. Esperando rival"
            return [op("espera", t, v + ". Tocá dos veces para repetirlo", () => hablar(v), "info"),
                    op("salirmesa", "Salir de la mesa", "Salir de la mesa y volver al inicio", () => salir())]
        }
        if (estado.fase === "abandonada") {
            let t = estado.abandono === yo ? "Abandonaste la partida"
                  : T.nombre(estado, estado.abandono) + " abandonó la partida" + (estado.ganador === yo ? ". Ganaste vos" : "")
            let L = [op("aband", t, t, () => hablar(t), "info")]
            if (rol === "anfitrion" && estado.abandono !== yo)
                L.push(op("otro", "Esperar otro rival", "Esperar otro rival en esta mesa", () => partidaNueva()))
            L.push(op("volver", "Volver al inicio", "Volver al inicio", () => salir()))
            return L
        }
        let cartas = []
        if (yo >= 0 && estado.fase === "jugando") {
            let c = estado.cartas[yo]
            for (let i = 0; i < c.length; i++) {
                let k = c[i]
                cartas.push({ clave: "c" + k, tipo: "carta", carta: k, texto: T.nombreCarta(k),
                              voz: T.nombreCarta(k) + (c.length > 1 ? ". Carta " + (i + 1) + " de " + c.length : ""),
                              ir: () => jugarCarta(k) })
            }
        }
        let cantos = []
        let A = yo >= 0 ? T.accionesPosibles(estado, yo) : []
        for (let a of A) {
            let ac = a
            cantos.push({ clave: "a" + ac.accion + (ac.canto || ""), tipo: "canto", carta: "", texto: ac.texto,
                          voz: ac.texto, ir: () => hacerAccion(ac) })
        }
        let L
        if (estado.pendiente && estado.pendiente.a === yo) L = cantos.concat(cartas)   // primero las respuestas
        else if (estado.fase !== "jugando") L = cantos
        else L = cartas.concat(cantos)
        if (estado.fase !== "jugando" && estado.resumen)
            L.unshift(op("resumen", estado.resumen, estado.resumen, () => hablar(estado.resumen), "info"))
        return L.concat(info)
    }
    function itemsMenu() {
        let L = [op("volver", "Volver al juego", "Volver al juego", () => irA("juego")),
                 op("historial", "Lo último que pasó", "Lo último que pasó. Tocá dos veces para escuchar las últimas jugadas",
                    () => hablar(estado && estado.historial.length ? estado.historial.slice(-6).join(". ") : "Todavía no pasó nada"), "info"),
                 op("ayuda", "Cómo se usa", "Cómo se usa. Tocá dos veces para escuchar la ayuda", () => hablar(textoAyuda()), "info")]
        if (servidorPropio)
            L.push(op("ip", "Mi IP: " + textoIps(), "La IP de este celular es " + ipsHabladas(), () => hablar("La IP de este celular es " + ipsHabladas()), "info"))
        if (rol === "anfitrion") L.push(op("nueva", "Empezar partida nueva", "Empezar partida nueva. Se pierden los puntos de esta", () => partidaNueva()))
        L.push(op("abandonar", "Abandonar partida", "Abandonar partida. Te va a pedir confirmación", () => irA("abandonar")))
        return L
    }
    function itemsMentir() {
        let a = null
        if (estado && yo >= 0) for (let x of T.accionesPosibles(estado, yo)) if (x.accion === "mentir") a = x
        let L = [op("cancelar", "Cancelar", "Cancelar, no mentir", () => irA("juego"))]
        if (!a) return L
        for (let v of a.valores) {
            let n = v
            let t = a.mano ? "Tengo " + n : n + " son mejores"
            L.push({ clave: "m" + n, tipo: "canto", carta: "", texto: t, voz: t,
                     ir: () => { irA("juego"); hacer({ accion: "tantos", valor: n }) } })
        }
        return L
    }
    function itemsConfirmar(pregunta, si, accionSi) {
        return [op("no", "No, seguir jugando", pregunta + " No, seguir jugando", () => irA(volverA)),
                op("si", si, pregunta + " " + si, accionSi)]
    }
    function itemsEditar() {
        let nombres = { nombre: "tu nombre", mesa: "el nombre de la mesa", servidor: "el servidor" }
        return [op("escribir", "Escribir " + nombres[editando],
                   "Escribir " + nombres[editando] + ". Ahora dice: " + (campo.text !== "" ? campo.text : "nada") + ". Tocá dos veces para abrir el teclado",
                   () => abrirTeclado()),
                op("listo", "Listo", "Listo, guardar " + nombres[editando], () => guardarEdicion()),
                op("cancelar", "Cancelar", "Cancelar, no cambiar " + nombres[editando], () => irA("inicio"))]
    }

    // Arma la lista de la pantalla actual. alPrincipio: vuelve al primer elemento.
    function armar(alPrincipio) {
        let L = pantalla === "inicio" ? itemsInicio()
              : pantalla === "juego" ? itemsJuego()
              : pantalla === "menu" ? itemsMenu()
              : pantalla === "mentir" ? itemsMentir()
              : pantalla === "abandonar" ? itemsConfirmar("¿Abandonás la partida? Tu rival gana.", "Sí, abandonar", () => abandonarPartida())
              : pantalla === "salir" ? itemsConfirmar("¿Querés salir del juego?", "Sí, salir", () => salirConfirmado())
              : pantalla === "editar" ? itemsEditar() : []
        let clave = actual ? actual.clave : ""
        items = L
        let i = alPrincipio ? 0 : L.findIndex(x => x.clave === clave)
        indice = i >= 0 ? i : Math.max(0, Math.min(indice, L.length - 1))
    }
    function refrescarYDecir() { armar(false); decirActual() }
    function decirActual() { if (actual) hablar(actual.voz) }

    function irA(p) {
        if (p === "menu" || p === "salir" || p === "abandonar") volverA = (pantalla === "inicio" ? "inicio" : "juego")
        if (p === "juego" && rol === "") p = "inicio"
        pantalla = p
        armar(true)
        let titulo = { inicio: "Inicio", juego: "", menu: "Menú", mentir: "Mentir. Elegí cuántos tantos decir",
                       abandonar: "¿Abandonás la partida? Tu rival gana", salir: "¿Querés salir del juego?", editar: "" }[p]
        hablar((titulo ? titulo + ". " : "") + (actual ? actual.voz : ""))
    }

    // ---------- Gestos ----------
    function mover(n) {
        if (items.length === 0) return
        let i = indice + n
        let vuelta = ""
        if (i >= items.length) { i = 0; vuelta = "Volviste al principio. " }
        if (i < 0) { i = items.length - 1; vuelta = "Último. " }
        indice = i
        hablar(vuelta + actual.voz)
    }
    function activar() {
        if (!actual) return
        if (typeof actual.ir === "function") actual.ir()
        else decirActual()
    }
    function arriba() {
        if (pantalla === "inicio") hablar(textoAyuda())
        else hablar(resumenEstado())
    }
    function abajo() {
        if (pantalla === "inicio") { decirActual(); return }
        hablar(estado && estado.mensaje ? estado.mensaje : (ultimoDicho || "Todavía no pasó nada"))
    }
    // dx, dy: desplazamiento del gesto de dos dedos
    function gesto(dx, dy) {
        if (Math.abs(dx) >= Math.abs(dy)) mover(dx < 0 ? 1 : -1)    // hacia la izquierda: siguiente
        else if (dy < 0) arriba()
        else abajo()
    }

    function jugarCarta(c) {
        if (puedoJugar) { hacer({ accion: "jugar", carta: c }); return }
        hablar("Todavía no podés jugar. " + textoTurno())
    }
    function hacerAccion(a) {
        if (a.accion === "mentir") { irA("mentir"); return }
        hacer({ accion: a.accion, canto: a.canto })
    }

    // Edición de nombre, mesa y servidor
    function editar(que) {
        editando = que
        campo.text = que === "nombre" ? cfg.nombre : (que === "mesa" ? cfg.mesa : cfg.servidor)
        irA("editar")
    }
    function abrirTeclado() {
        campo.forceActiveFocus()
        campo.cursorPosition = campo.text.length
        Qt.inputMethod.show()
        hablar("Teclado abierto. Escribí y tocá Listo o Intro del teclado")
    }
    function guardarEdicion() {
        let t = campo.text.trim()
        if (editando === "nombre") cfg.nombre = t.slice(0, 20)
        else if (editando === "mesa") cfg.mesa = t !== "" ? t : "1"
        else if (editando === "servidor" && t !== "") cfg.servidor = t
        Qt.inputMethod.hide()
        gestos.forceActiveFocus()
        irA("inicio")
    }

    // Atrás (lo llama main.qml)
    signal salirConfirmado()
    function pedirSalir() {
        if (pantalla === "mentir") { irA("juego"); return }
        if (pantalla === "salir" || pantalla === "abandonar" || pantalla === "menu") { irA(volverA); return }
        if (pantalla === "editar") { Qt.inputMethod.hide(); gestos.forceActiveFocus(); irA("inicio"); return }
        irA("salir")
    }

    // ---------- Lo que se avisa solo ----------
    onEstadoChanged: Qt.callLater(r.hablarCambios)
    function hablarCambios() {
        let partes = []
        let alPrincipio = false
        if (estado && estado.aviso && estado.aviso.n !== ultimoAviso) {
            let primera = ultimoAviso < 0
            ultimoAviso = estado.aviso.n
            if (!primera || rol === "invitado") partes.push(estado.aviso.texto)
        }
        let meToca = false
        if (estado && yo >= 0) {
            if (estado.fase === "jugando" && estado.numeroMano !== manoDicha) {
                manoDicha = estado.numeroMano
                alPrincipio = true
                partes.push(textoMisCartas())
            }
            let pend = estado.pendiente !== null && estado.pendiente.a === yo
            if (pend && !habiaPendiente) alPrincipio = true      // te cantaron: primero las respuestas
            habiaPendiente = pend
            let t = textoTurno()
            if (t !== turnoDicho) {
                turnoDicho = t
                meToca = pend || t === "Te toca jugar" || estado.fase === "finMano" || estado.fase === "finPartida"
                if (meToca) partes.push(t)
            }
        }
        if (pantalla === "juego") {
            armar(alPrincipio)
            // al cantar te dice qué podés contestar
            if (estado && estado.pendiente && estado.pendiente.a === yo && meToca && items.length)
                partes.push("Opciones: " + listaTextos(items.filter(x => x.tipo === "canto").map(x => x.texto)))
            else if (alPrincipio && actual) partes.push("En pantalla: " + actual.voz)
        } else if (pantalla === "mentir") {
            armar(false)
        }
        if (meToca) vibrar(estado.pendiente ? 400 : 150)
        if (partes.length) hablar(partes.join(". "))
    }

    // ======================================================================
    Rectangle { anchors.fill: parent; color: "#000000" }

    // Lo que hay en pantalla: UNA cosa, ocupando todo
    Item {
        id: vistaPantalla
        anchors.fill: parent
        anchors.topMargin: r.SafeArea.margins.top
        anchors.bottomMargin: r.SafeArea.margins.bottom

        // Arriba: turno (o el nombre de la pantalla) y la posición, para los que ven algo
        Rectangle {
            id: cabecera
            width: parent.width
            height: txtCab.implicitHeight + r.m * 2
            color: r.puedoJugar || (r.estado && r.estado.pendiente && r.estado.pendiente.a === r.yo) ? "#3a2a00" : "#141414"
            Text {
                id: txtCab
                x: r.m; y: r.m
                width: parent.width - r.m * 2 - txtPos.width
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
                color: "#ffffff"
                font.pixelSize: r.f * 0.9
                font.bold: true
                text: r.pantalla === "inicio" ? "TRUCO VISIÓN"
                      : r.pantalla === "menu" ? "MENÚ"
                      : r.pantalla === "mentir" ? "MENTIR"
                      : r.pantalla === "salir" ? "¿SALIR?"
                      : r.pantalla === "abandonar" ? "¿ABANDONAR?"
                      : r.pantalla === "editar" ? "EDITAR"
                      : (r.estado && r.estado.jugadores.length >= 2 ? r.nombreLado(r.vista) + " " + r.estado.puntos[r.vista] + " · "
                         + r.nombreLado(r.rival) + " " + r.estado.puntos[r.rival] + "\n" : "") + r.textoTurno()
            }
            Text {
                id: txtPos
                anchors.right: parent.right
                anchors.rightMargin: r.m
                anchors.verticalCenter: parent.verticalCenter
                color: r.cAmarillo
                font.pixelSize: r.f
                font.bold: true
                text: r.items.length ? (r.indice + 1) + "/" + r.items.length : ""
            }
        }

        // Campo para escribir (solo en la pantalla de editar)
        TextField {
            id: campo
            visible: r.pantalla === "editar"
            anchors.top: cabecera.bottom
            anchors.topMargin: r.m
            x: r.m
            width: parent.width - r.m * 2
            color: "#ffffff"
            font.pixelSize: r.f * 1.2
            font.bold: true
            inputMethodHints: r.editando === "servidor" ? (Qt.ImhUrlCharactersOnly | Qt.ImhNoAutoUppercase | Qt.ImhNoPredictiveText)
                                                       : Qt.ImhNoPredictiveText
            maximumLength: r.editando === "nombre" ? 20 : 60
            background: Rectangle {
                implicitHeight: r.f * 2.6
                color: "#000000"
                border.color: campo.activeFocus ? r.cAmarillo : "#ffffff"
                border.width: Math.max(3, r.f * 0.15)
                radius: r.f * 0.25
            }
            onTextChanged: if (r.pantalla === "editar") r.armar(false)
            onAccepted: r.guardarEdicion()
            Accessible.name: "Campo de texto"
        }

        // El elemento actual, a pantalla completa
        Rectangle {
            id: tarjeta
            anchors.top: campo.visible ? campo.bottom : cabecera.bottom
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: r.m
            radius: r.f * 0.5
            readonly property var it: r.actual
            readonly property bool esCarta: it !== null && it.tipo === "carta"
            color: "#000000"
            border.width: Math.max(4, r.f * 0.25)
            border.color: !it ? "#404040"
                          : esCarta ? (r.puedoJugar ? r.cAmarillo : "#ffffff")
                          : it.tipo === "canto" ? (["quiero", "mostrar"].some(x => it.clave.indexOf("a" + x) === 0) ? r.cVerde
                                                   : (["anoquiero", "amazo", "anomostrar"].some(x => it.clave.indexOf(x) === 0) ? r.cRojo : r.cAmarillo))
                          : it.tipo === "info" ? r.cCeleste : "#ffffff"
            Accessible.role: Accessible.Button
            Accessible.name: it ? it.voz : ""
            Accessible.onPressAction: r.activar()

            // Carta: el dibujo ocupando todo, con el número y el palo enormes
            Item {
                id: zonaCarta
                visible: tarjeta.esCarta
                anchors.fill: parent
                anchors.margins: tarjeta.border.width + r.m
                readonly property string c: tarjeta.esCarta ? tarjeta.it.carta : ""
                readonly property string p: c !== "" ? T.palo(c) : ""
                readonly property color tinta: ({ e: "#6f9bff", b: "#5fd36f", o: "#ffcc33", c: "#ff6060" })[p] || "#ffffff"
                Image {
                    id: imgCarta
                    anchors.top: parent.top
                    anchors.bottom: rotulo.top
                    anchors.bottomMargin: r.m
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: parent.width
                    fillMode: Image.PreserveAspectFit
                    source: cfg.imagenes && zonaCarta.c !== "" ? Qt.resolvedUrl("imgs/" + zonaCarta.c + ".png") : ""
                    visible: status === Image.Ready
                    smooth: true
                    mipmap: true
                    Accessible.ignored: true
                }
                Text {      // si no hay imagen: número gigante
                    visible: !imgCarta.visible
                    anchors.centerIn: imgCarta
                    text: zonaCarta.c !== "" ? T.numero(zonaCarta.c) : ""
                    color: zonaCarta.tinta
                    font.pixelSize: Math.min(imgCarta.height * 0.8, parent.width * 0.6)
                    font.bold: true
                    Accessible.ignored: true
                }
                Text {
                    id: rotulo
                    anchors.bottom: parent.bottom
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    color: zonaCarta.tinta
                    font.pixelSize: r.f * 2
                    font.bold: true
                    text: zonaCarta.c !== "" ? T.numero(zonaCarta.c) + " de " + T.NOMBRE_PALO[zonaCarta.p].toUpperCase() : ""
                    Accessible.ignored: true
                }
            }

            // Canto u opción: el texto lo más grande posible
            Text {
                visible: !tarjeta.esCarta
                anchors.fill: parent
                anchors.margins: tarjeta.border.width + r.m
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                wrapMode: Text.WordWrap
                fontSizeMode: Text.Fit
                minimumPixelSize: r.f
                font.pixelSize: r.f * 4
                font.bold: true
                color: "#ffffff"
                text: tarjeta.it ? tarjeta.it.texto : ""
                Accessible.ignored: true
            }
        }
    }

    // ---------- Capa de gestos (encima de todo) ----------
    Item {
        id: gestos
        anchors.fill: parent
        anchors.topMargin: r.pantalla === "editar" ? campo.y + campo.height + r.SafeArea.margins.top : 0   // deja tocar el campo
        z: 50
        focus: true
        readonly property real minimo: Math.min(r.width, r.height) * 0.12

        MouseArea {
            id: area
            anchors.fill: parent
            property real x0: 0
            property real y0: 0
            property double t0: 0
            onPressed: (m) => { x0 = m.x; y0 = m.y; t0 = Date.now() }
            onReleased: (m) => {
                let dx = m.x - x0, dy = m.y - y0
                if (Math.max(Math.abs(dx), Math.abs(dy)) < gestos.minimo) return
                // Con TalkBack, el arrastre con dos dedos llega como arrastre de un dedo
                if (r.hayTalkback) r.gesto(dx, dy)
                else r.hablar("Deslizá con dos dedos")
            }
            onClicked: (m) => {
                if (Math.abs(m.x - x0) + Math.abs(m.y - y0) > r.f) return
                // Con TalkBack (sin la capa de Runik) el doble toque llega como un toque
                if (r.hayTalkback) r.activar()
                else r.decirActual()
            }
            onDoubleClicked: if (!r.hayTalkback) r.activar()
        }
        // Sin TalkBack: deslizar con dos dedos
        DragHandler {
            target: null
            minimumPointCount: 2
            maximumPointCount: 2
            enabled: !r.hayTalkback
            property real ultDx: 0
            property real ultDy: 0
            onActiveTranslationChanged: { ultDx = activeTranslation.x; ultDy = activeTranslation.y }
            onActiveChanged: {
                if (active) { ultDx = 0; ultDy = 0 }
                else if (Math.max(Math.abs(ultDx), Math.abs(ultDy)) > gestos.minimo * 0.6) r.gesto(ultDx, ultDy)
            }
        }
        // Teclado (para probar en la PC): flechas, Intro, Espacio
        Keys.onPressed: (e) => {
            if (e.key === Qt.Key_Right) { r.mover(1); e.accepted = true }
            else if (e.key === Qt.Key_Left) { r.mover(-1); e.accepted = true }
            else if (e.key === Qt.Key_Up) { r.arriba(); e.accepted = true }
            else if (e.key === Qt.Key_Down) { r.abajo(); e.accepted = true }
            else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) { r.activar(); e.accepted = true }
            else if (e.key === Qt.Key_Space) { r.decirActual(); e.accepted = true }
        }
    }

    // ---------- Con TalkBack: el dedo llega por Runik (accesibilidad.exploracionPropia) ----------
    readonly property bool runikPasaElDedo: hayRunik && typeof accesibilidad.exploracionPropia !== "undefined"
    Connections {
        target: r.runikPasaElDedo ? accesibilidad : null
        ignoreUnknownSignals: true
        function onExplorado(x, y, fase) { if (fase === 0) r.decirActual() }   // apoyar el dedo: repite
        function onDobleToque() { r.activar() }
        function onAjustado(direccion) { r.mover(direccion > 0 ? -1 : 1) }
    }

    Component.onCompleted: {
        if (cfg.uid === "") cfg.uid = Date.now().toString(36) + Math.random().toString(36).slice(2, 10)
        crearVoz()
        if (runikPasaElDedo) accesibilidad.exploracionPropia = true
        armar(true)
        gestos.forceActiveFocus()
        Qt.callLater(() => hablar("Truco Visión. Deslizá con dos dedos a los costados para recorrer y tocá dos veces para elegir. "
                                  + "Con dos dedos hacia arriba, la ayuda. En pantalla: " + (actual ? actual.voz : "")))
    }
    Component.onDestruction: if (runikPasaElDedo) accesibilidad.exploracionPropia = false
}
