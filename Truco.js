.pragma library
// Reglas del Truco argentino para 2 jugadores, con flor o sin flor.
//
// No depende de QML: la usa la app del ANFITRIÓN de la mesa, que es la que
// reparte, valida cada jugada y calcula los puntos. El resultado (el "estado")
// se manda a todos por jsonwss.
//
// Cartas: número + palo -> "1e" (1 de espada), "7o" (7 de oro), "12c", "3b".
// Palos: e = espada, b = basto, o = oro, c = copa.

var PALOS = ["e", "b", "o", "c"]
var NOMBRE_PALO = { e: "espada", b: "basto", o: "oro", c: "copa" }
var NUMEROS = [1, 2, 3, 4, 5, 6, 7, 10, 11, 12]
var NOMBRE_TRUCO = ["", "", "truco", "retruco", "vale cuatro"]   // por valor en puntos
var NOMBRE_CANTO = { envido: "envido", real: "real envido", falta: "falta envido" }
var PUNTOS_CANTO = { envido: 2, real: 3 }
var BAZA = ["primera", "segunda", "tercera"]
var NOMBRE_FLOR = { flor: "flor", contraflor: "contraflor", resto: "contraflor al resto" }

// ---------- Cartas ----------
function numero(c) { return parseInt(c, 10) }
function palo(c) { return c.charAt(c.length - 1) }
function nombreCarta(c) { return numero(c) + " de " + NOMBRE_PALO[palo(c)] }

// Más alto = gana. 1 espada > 1 basto > 7 espada > 7 oro > 3 > 2 > 1 falso > 12 > 11 > 10 > 7 falso > 6 > 5 > 4
function jerarquia(c) {
    if (c === "1e") return 14
    if (c === "1b") return 13
    if (c === "7e") return 12
    if (c === "7o") return 11
    switch (numero(c)) {
    case 3: return 10
    case 2: return 9
    case 1: return 8
    case 12: return 7
    case 11: return 6
    case 10: return 5
    case 7: return 4
    case 6: return 3
    case 5: return 2
    default: return 1     // 4
    }
}

function envidoCarta(c) { var n = numero(c); return n >= 10 ? 0 : n }

// Dos del mismo palo: 20 + sus valores (las figuras valen 0). Si no, la más alta.
function envidoDe(cartas) {
    var mejor = 0
    for (var i = 0; i < cartas.length; i++) {
        mejor = Math.max(mejor, envidoCarta(cartas[i]))
        for (var j = i + 1; j < cartas.length; j++)
            if (palo(cartas[i]) === palo(cartas[j]))
                mejor = Math.max(mejor, 20 + envidoCarta(cartas[i]) + envidoCarta(cartas[j]))
    }
    return mejor
}

// Flor: las tres del mismo palo. Vale 20 + los valores de envido de las tres.
function esFlor(cartas) {
    return cartas.length === 3 && palo(cartas[0]) === palo(cartas[1]) && palo(cartas[1]) === palo(cartas[2])
}
function valorFlor(cartas) {
    return 20 + envidoCarta(cartas[0]) + envidoCarta(cartas[1]) + envidoCarta(cartas[2])
}

// Las cartas que forman el tanto: el mejor par del mismo palo, o la carta más alta.
function cartasDelTanto(cartas) {
    var par = null, v = -1
    for (var i = 0; i < cartas.length; i++)
        for (var j = i + 1; j < cartas.length; j++)
            if (palo(cartas[i]) === palo(cartas[j]) && 20 + envidoCarta(cartas[i]) + envidoCarta(cartas[j]) > v) {
                v = 20 + envidoCarta(cartas[i]) + envidoCarta(cartas[j])
                par = [cartas[i], cartas[j]]
            }
    if (par) return par
    var alta = cartas[0]
    for (var k = 1; k < cartas.length; k++)
        if (envidoCarta(cartas[k]) > envidoCarta(alta)) alta = cartas[k]
    return [alta]
}

function mazo() {
    var m = []
    for (var p = 0; p < PALOS.length; p++)
        for (var n = 0; n < NUMEROS.length; n++)
            m.push(NUMEROS[n] + PALOS[p])
    return m
}

function mezclar(a) {
    for (var i = a.length - 1; i > 0; i--) {
        var j = Math.floor(Math.random() * (i + 1))
        var t = a[i]; a[i] = a[j]; a[j] = t
    }
    return a
}

function mayuscula(t) { return t.charAt(0).toUpperCase() + t.slice(1) }

// ---------- Estado ----------
function nuevaPartida(meta, conFlor, faltas) {
    return {
        partida: Math.floor(Math.random() * 1000000000),   // distingue una partida nueva
        version: 0,
        fase: "esperando",          // esperando | jugando | finMano | finPartida | abandonada
        meta: meta === 15 ? 15 : 30,
        conFlor: conFlor === true,
        faltas: faltas === 1 ? 1 : 2,   // falta envido: 1 falta (gana la partida) o 2 faltas
        jugadores: [],              // [{uid, nombre}]
        puntos: [0, 0],
        numeroMano: 0,
        manoDe: 0,                  // quién es mano en esta mano
        cartas: [[], []],           // cartas que le quedan en la mano a cada uno
        iniciales: [[], []],        // las 3 que recibió (para el envido)
        jugadas: [[], []],          // cartas tiradas, en orden
        bazas: [],                  // ganador de cada baza: 0, 1 o -1 (parda)
        lideres: [],                // quién empezó cada baza
        turno: 0,
        envido: nuevoEnvido(),
        flor: { estado: "libre", cantada: [false, false], valores: null, resultado: "" },
        truco: { valor: 1, puedeSubir: -1 },
        pendiente: null,            // {tipo: "envido"|"truco", de, a, valor}
        trucoEnEspera: null,        // truco cantado que quedó esperando por "el envido está primero"
        mensaje: "Esperando rival…",
        resumen: "",
        aviso: { n: 0, texto: "" }, // lo último que pasó (para anunciarlo en voz alta)
        historial: [],
        ganador: -1,
        abandono: -1                // quién abandonó la partida
    }
}

// estado: libre | cantado | tantos (se cantan los tantos) | porMostrar | cerrado
function nuevoEnvido() {
    return { estado: "libre", cantos: [], valores: null, resultado: "", ganador: -1, dicho: [-1, -1] }
}

// Puntos que vale el envido querido para quien se lo lleve
function puntosEnvido(e, quien) {
    var c = e.envido.cantos
    if (c.indexOf("falta") >= 0) return puntosFalta(e, quien)
    return c.reduce(function (s, x) { return s + PUNTOS_CANTO[x] }, 0)
}

function nombre(e, i) { return e.jugadores[i] ? e.jugadores[i].nombre : ("Jugador " + (i + 1)) }

function indiceDe(e, uid) {
    for (var i = 0; i < e.jugadores.length; i++)
        if (e.jugadores[i].uid === uid) return i
    return -1
}

function avisar(e, t) {
    if (e._buf) e._buf.push(t)
    e.historial.push(t)
    if (e.historial.length > 40) e.historial.splice(0, e.historial.length - 40)
}

function empezarCambio(e) { e._buf = [] }
function terminarCambio(e) {
    if (e._buf && e._buf.length) {
        e.version++
        e.mensaje = e._buf.join(". ")
        e.aviso = { n: e.version, texto: e.mensaje }
    }
    delete e._buf
}

// Sienta a un jugador (o lo reconoce si vuelve). Devuelve su lugar o -1 si la mesa está llena.
function agregarJugador(e, uid, nom) {
    var i = indiceDe(e, uid)
    if (i >= 0) {
        if (e.jugadores[i].nombre !== nom) { e.jugadores[i].nombre = nom; e.version++ }
        return i
    }
    if (e.jugadores.length >= 2) return -1
    empezarCambio(e)
    e.jugadores.push({ uid: uid, nombre: nom })
    avisar(e, nom + " se sentó a la mesa")
    if (e.jugadores.length === 2 && e.fase === "esperando") repartir(e)
    terminarCambio(e)
    return e.jugadores.length - 1
}

function repartir(e) {
    e.numeroMano++
    e.manoDe = e.numeroMano === 1 ? Math.floor(Math.random() * 2) : 1 - e.manoDe
    var m = mezclar(mazo())
    var pie = 1 - e.manoDe
    e.cartas = [[], []]
    for (var k = 0; k < 3; k++) {       // el que reparte (el pie) le da primero al mano
        e.cartas[e.manoDe].push(m.pop())
        e.cartas[pie].push(m.pop())
    }
    e.iniciales = [e.cartas[0].slice(), e.cartas[1].slice()]
    e.jugadas = [[], []]
    e.bazas = []
    e.lideres = [e.manoDe]
    e.turno = e.manoDe
    e.envido = nuevoEnvido()
    e.flor = { estado: "libre", cantada: [false, false], valores: null, resultado: "" }
    e.truco = { valor: 1, puedeSubir: -1 }
    e.pendiente = null
    e.trucoEnEspera = null
    e.resumen = ""
    e.fase = "jugando"
    avisar(e, "Mano " + e.numeroMano + ". Es mano " + nombre(e, e.manoDe))
}

// Suma puntos. Devuelve true si con eso se terminó la partida.
function sumar(e, j, pts) {
    e.puntos[j] = Math.min(e.meta, e.puntos[j] + pts)
    if (e.puntos[j] >= e.meta) {
        e.fase = "finPartida"
        e.ganador = j
        e.pendiente = null
        e.trucoEnEspera = null
        e.resumen = "¡" + nombre(e, j) + " ganó la partida " + e.puntos[j] + " a " + e.puntos[1 - j] + "!"
        avisar(e, e.resumen)
        return true
    }
    return false
}

// Falta envido (y contraflor al resto):
// - A una falta: el que la gana gana la partida, en cualquier momento.
// - A dos faltas: si los dos están en las malas (menos de 15 en un partido a 30),
//   la falta lleva al ganador a 15 (pasa a las buenas); si no, se lleva lo que
//   le falta al que va ganando.
function puntosFalta(e, gan) {
    if (e.faltas === 1) return e.meta - e.puntos[gan]
    if (e.meta === 30 && e.puntos[0] < 15 && e.puntos[1] < 15) return 15 - e.puntos[gan]
    return e.meta - Math.max(e.puntos[0], e.puntos[1])
}

// Las cartas del tanto del jugador i ya quedaron en la mesa: no hace falta mostrarlas
function tantoEnMesa(e, i) {
    return cartasDelTanto(e.iniciales[i]).every(function (c) { return e.jugadas[i].indexOf(c) >= 0 })
}

// Ganó el envido diciendo unos tantos que no tiene
function mintio(e, i) {
    return e.envido.dicho[i] !== envidoDe(e.iniciales[i])
}

// El que ganó el envido no puede mostrar los tantos: los puntos son para el otro.
function perderTantos(e, i, motivo) {
    var otro = 1 - i
    var po = puntosEnvido(e, otro)
    e.envido.estado = "cerrado"
    avisar(e, motivo + ": los " + po + " puntos del envido son para " + nombre(e, otro))
    return sumar(e, otro, po)
}

// Se anotan los puntos del envido al que lo ganó. Devuelve true si se terminó la partida.
function anotarTantos(e, i, enMesa) {
    var tanto = envidoDe(e.iniciales[i])
    var pm = puntosEnvido(e, i)
    e.envido.estado = "cerrado"
    e.envido.mostradas = cartasDelTanto(e.iniciales[i])
    var cartas = e.envido.mostradas.map(nombreCarta).join(" y ")
    avisar(e, (enMesa ? "Los tantos de " + nombre(e, i) + " están en la mesa (" + cartas + ")"
                      : nombre(e, i) + " muestra " + cartas)
              + ": " + tanto + ". Se lleva el envido: +" + pm)
    return sumar(e, i, pm)
}

// ---------- Qué se puede hacer ----------
function tieneFlor(e, i) {
    return e.conFlor === true && esFlor(e.iniciales[i])
}

// Tiene flor y todavía no la cantó: la tiene que cantar antes de tirar su primera carta.
function florSinCantar(e, i) {
    return tieneFlor(e, i) && e.flor.estado !== "cerrado" && !e.flor.cantada[i]
           && e.bazas.length === 0 && e.jugadas[i].length === 0
}

function puedeCantarFlor(e, i) {
    if (e.fase !== "jugando" || !florSinCantar(e, i)) return false
    var p = e.pendiente
    if (p === null) return e.turno === i
    // la flor está primero: se puede contestar el envido o el truco con flor
    return p.a === i && (p.tipo === "envido" || p.tipo === "truco")
}

function puedeJugar(e, i) {
    return e.fase === "jugando" && e.pendiente === null && e.turno === i && !florSinCantar(e, i)
}

function debeResponder(e, i) {
    return e.fase === "jugando" && e.pendiente !== null && e.pendiente.a === i
}

function cantosEnvido(e, i) {
    if (e.fase !== "jugando") return []
    if (florSinCantar(e, i) || e.flor.estado !== "libre") return []   // con flor no se canta envido
    var p = e.pendiente
    if (p && p.tipo === "envido") {
        if (p.a !== i) return []
        var c = e.envido.cantos, ult = c[c.length - 1]
        if (ult === "envido") {
            var nEnv = c.filter(function (x) { return x === "envido" }).length
            return (nEnv < 2 ? ["envido"] : []).concat(["real", "falta"])
        }
        if (ult === "real") return ["falta"]
        return []
    }
    // Solo en la primera baza, antes de tirar la primera carta y sin truco querido.
    if (e.envido.estado !== "libre" || e.bazas.length > 0 || e.jugadas[i].length > 0 || e.truco.valor > 1) return []
    if (p === null) return e.turno === i ? ["envido", "real", "falta"] : []
    // "El envido está primero": se puede contestar el truco con envido.
    if (p.tipo === "truco" && p.a === i && p.valor === 2) return ["envido", "real", "falta"]
    return []
}

// Valor del próximo canto de truco que puede hacer i (0 = ninguno)
function proximoTruco(e, i) {
    if (e.fase !== "jugando") return 0
    var p = e.pendiente
    if (p === null) {
        if (e.turno === i && e.truco.valor < 4 && (e.truco.puedeSubir === -1 || e.truco.puedeSubir === i))
            return e.truco.valor + 1
        return 0
    }
    if (p.tipo === "truco" && p.a === i && p.valor < 4) return p.valor + 1
    return 0
}

function puedeIrseAlMazo(e, i) {
    return e.fase === "jugando" && ((e.pendiente === null && e.turno === i)
                                    || (debeResponder(e, i) && e.pendiente.tipo !== "tantos"))
}

// El que ganó el envido y todavía tiene que mostrar los tantos
function debeMostrar(e, i) {
    return e.envido.estado === "porMostrar" && e.envido.ganador === i
}

// Botones que hay que mostrarle al jugador i (las cartas se manejan aparte)
function accionesPosibles(e, i) {
    var L = []
    if (i < 0) return L
    if (e.fase === "finMano") {
        // mientras el ganador del envido no muestre los tantos, nadie puede repartir
        if (e.envido.estado === "porMostrar") {
            if (debeMostrar(e, i)) {
                if (mintio(e, i))
                    L.push({ accion: "nomostrar", texto: "No muestro los tantos (dijiste " + e.envido.dicho[i] + ")" })
                else
                    L.push({ accion: "mostrar", texto: "Mostrar los tantos (" + envidoDe(e.iniciales[i]) + ")" })
            }
            return L
        }
        L.push({ accion: "siguiente", texto: "Repartir otra mano" })
        return L
    }
    if (e.fase === "finPartida") return [{ accion: "nueva", texto: "Jugar otra partida" }]
    if (e.fase !== "jugando") return L
    var p = e.pendiente
    if (debeResponder(e, i) && p.tipo === "tantos") {
        var mio = envidoDe(e.iniciales[i])
        var desde = 21                                   // se puede mentir de 21 a 33
        if (i === e.manoDe) L.push({ accion: "tantos", texto: "Tengo " + mio })
        else {
            if (mio > e.envido.dicho[e.manoDe]) L.push({ accion: "tantos", texto: mio + " son mejores" })
            L.push({ accion: "sonbuenas", texto: "Son buenas" })
            desde = Math.max(21, e.envido.dicho[e.manoDe] + 1)
        }
        var men = []
        for (var v = desde; v <= 33; v++) if (v !== mio) men.push(v)
        if (men.length) L.push({ accion: "mentir", texto: "Mentir", valores: men, mano: i === e.manoDe })
        return L
    }
    if (debeResponder(e, i)) {
        if (p.tipo === "flor") {
            if (p.nivel === "flor") {
                L.push({ accion: "contraflor", canto: "contraflor", texto: "Contraflor" })
                L.push({ accion: "contraflor", canto: "resto", texto: "Contraflor al resto" })
                L.push({ accion: "achico", texto: "Con flor me achico" })
            } else {
                L.push({ accion: "quiero", texto: "Quiero" })
                L.push({ accion: "noquiero", texto: "No quiero" })
                if (p.nivel === "contraflor") L.push({ accion: "contraflor", canto: "resto", texto: "Contraflor al resto" })
            }
        } else if (!(p.tipo === "envido" && florSinCantar(e, i))) {   // con flor, al envido se contesta con flor
            L.push({ accion: "quiero", texto: "Quiero" })
            L.push({ accion: "noquiero", texto: "No quiero" })
        }
    }
    if (puedeCantarFlor(e, i)) L.push({ accion: "flor", texto: "Flor" })
    var c = cantosEnvido(e, i)
    for (var k = 0; k < c.length; k++)
        L.push({ accion: "envido", canto: c[k], texto: mayuscula(NOMBRE_CANTO[c[k]]) })
    var t = proximoTruco(e, i)
    if (t) L.push({ accion: "truco", texto: (p && p.tipo === "truco" ? "Quiero " : "") + (p && p.tipo === "truco" ? NOMBRE_TRUCO[t] : mayuscula(NOMBRE_TRUCO[t])) })
    if (puedeIrseAlMazo(e, i)) L.push({ accion: "mazo", texto: "Me voy al mazo" })
    return L
}

// Texto de lo que está esperando respuesta, para mostrarlo grande
function textoPendiente(e) {
    var p = e.pendiente
    if (!p) return ""
    if (p.tipo === "truco") return nombre(e, p.de) + " cantó " + NOMBRE_TRUCO[p.valor].toUpperCase()
    if (p.tipo === "flor") return nombre(e, p.de) + " cantó " + NOMBRE_FLOR[p.nivel].toUpperCase()
    if (p.tipo === "tantos")
        return p.a === e.manoDe ? "Envido querido: " + nombre(e, p.a) + " canta los tantos"
                                : nombre(e, e.manoDe) + " tiene " + e.envido.dicho[e.manoDe]
    var c = e.envido.cantos.map(function (x) { return NOMBRE_CANTO[x] })
    return nombre(e, p.de) + " cantó " + c.join(", ").toUpperCase()
}

// ---------- Jugadas ----------
// Aplica la acción del jugador i. Devuelve "" si salió bien, o el motivo del error.
function aplicar(e, i, a) {
    if (!a || typeof a.accion !== "string") return "Acción inválida"
    if (a.accion === "abandonar") {                     // se puede en cualquier momento
        if (i < 0 || i >= e.jugadores.length) return "No estás en la mesa"
        if (e.fase === "abandonada") return ""
        empezarCambio(e)
        abandonar(e, i)
        terminarCambio(e)
        return ""
    }
    if (i < 0 || i > 1 || e.jugadores.length < 2) return "Todavía no hay dos jugadores"
    if (e.fase === "abandonada") return "La partida fue abandonada"
    empezarCambio(e)
    var err = aplicarSinAviso(e, i, a)
    terminarCambio(e)
    return err
}

function aplicarSinAviso(e, i, a) {
    var p = e.pendiente
    var yo = nombre(e, i)
    switch (a.accion) {
    case "jugar": {
        if (e.fase !== "jugando") return "La mano terminó"
        if (p) return "Primero hay que responder: " + textoPendiente(e)
        if (e.turno !== i) return "No es tu turno"
        if (florSinCantar(e, i)) return "Tenés flor: primero cantala"
        var pos = e.cartas[i].indexOf(a.carta)
        if (pos < 0) return "Esa carta no está en tu mano"
        e.cartas[i].splice(pos, 1)
        e.jugadas[i].push(a.carta)
        avisar(e, yo + " juega el " + nombreCarta(a.carta))
        if (e.jugadas[i].length === e.jugadas[1 - i].length) cerrarBaza(e, e.jugadas[i].length - 1)
        else e.turno = 1 - i
        return ""
    }
    case "envido": {
        if (cantosEnvido(e, i).indexOf(a.canto) < 0) return "Ahora no se puede cantar " + (NOMBRE_CANTO[a.canto] || "eso")
        if (p && p.tipo === "truco") { e.trucoEnEspera = p; avisar(e, "El envido está primero") }
        e.envido.cantos.push(a.canto)
        e.envido.estado = "cantado"
        e.pendiente = { tipo: "envido", de: i, a: 1 - i }
        avisar(e, yo + ": ¡" + mayuscula(NOMBRE_CANTO[a.canto]) + "!")
        return ""
    }
    case "truco": {
        var t = proximoTruco(e, i)
        if (!t) return "Ahora no se puede cantar truco"
        var conQuiero = p && p.tipo === "truco"
        if (conQuiero) e.truco.valor = p.valor          // subir es querer lo anterior
        e.pendiente = { tipo: "truco", de: i, a: 1 - i, valor: t }
        avisar(e, yo + ": ¡" + (conQuiero ? "Quiero " + NOMBRE_TRUCO[t] : mayuscula(NOMBRE_TRUCO[t])) + "!")
        return ""
    }
    case "flor": {
        if (!puedeCantarFlor(e, i)) return "Ahora no se puede cantar flor"
        if (p && p.tipo === "envido") {
            e.envido.cantos = []
            avisar(e, "La flor anula el envido")
        } else if (p && p.tipo === "truco") {
            e.trucoEnEspera = p
            avisar(e, "La flor está primero")
        }
        e.envido.estado = "cerrado"
        e.flor.estado = "cantado"
        e.flor.cantada[i] = true
        e.pendiente = null
        avisar(e, yo + ": ¡Flor!")
        if (florSinCantar(e, 1 - i))
            e.pendiente = { tipo: "flor", de: i, a: 1 - i, nivel: "flor" }
        else
            cerrarFlor(e, i, 3, yo + " se lleva 3 puntos de flor")
        return ""
    }
    case "contraflor": {
        var nivel = p && p.tipo === "flor" ? p.nivel : ""
        if (!debeResponder(e, i) || !((nivel === "flor" && (a.canto === "contraflor" || a.canto === "resto"))
                                      || (nivel === "contraflor" && a.canto === "resto")))
            return "Ahora no se puede cantar " + (NOMBRE_FLOR[a.canto] || "eso")
        e.flor.cantada[i] = true
        e.pendiente = { tipo: "flor", de: i, a: 1 - i, nivel: a.canto, previo: nivel }
        avisar(e, yo + ": ¡" + mayuscula(NOMBRE_FLOR[a.canto]) + "!")
        return ""
    }
    case "achico": {
        if (!debeResponder(e, i) || p.tipo !== "flor" || p.nivel !== "flor") return "Ahora no te podés achicar"
        e.flor.cantada[i] = true
        avisar(e, yo + ": Con flor me achico")
        cerrarFlor(e, p.de, 4, nombre(e, p.de) + " se lleva 4 puntos de flor")
        return ""
    }
    case "quiero": {
        if (!debeResponder(e, i) || (p.tipo === "flor" && p.nivel === "flor")) return "No hay nada que querer"
        if (p.tipo === "envido" && florSinCantar(e, i)) return "Tenés flor: cantala"
        avisar(e, yo + ": ¡Quiero!")
        if (p.tipo === "flor") resolverFlor(e, true)
        else if (p.tipo === "envido") resolverEnvido(e, true)
        else {
            e.truco.valor = p.valor
            e.truco.puedeSubir = i            // el que quiso es el único que puede subir
            e.pendiente = null
        }
        return ""
    }
    case "noquiero": {
        if (!debeResponder(e, i) || (p.tipo === "flor" && p.nivel === "flor")) return "No hay nada que rechazar"
        if (p.tipo === "envido" && florSinCantar(e, i)) return "Tenés flor: cantala"
        avisar(e, yo + ": No quiero")
        if (p.tipo === "flor") resolverFlor(e, false)
        else if (p.tipo === "envido") resolverEnvido(e, false)
        else finMano(e, p.de, e.truco.valor, nombre(e, p.de) + " gana la mano (no le quisieron el " + NOMBRE_TRUCO[p.valor] + ")")
        return ""
    }
    case "mazo": {
        if (!puedeIrseAlMazo(e, i)) return "Ahora no te podés ir al mazo"
        if (p && p.tipo === "envido") {
            avisar(e, yo + ": No quiero")
            resolverEnvido(e, false)
            if (e.fase !== "jugando") return ""
        } else if (p && p.tipo === "flor") {
            if (p.nivel === "flor") cerrarFlor(e, p.de, 4, nombre(e, p.de) + " se lleva 4 puntos de flor")
            else resolverFlor(e, false)
            if (e.fase !== "jugando") return ""
        }
        e.pendiente = null
        e.trucoEnEspera = null
        avisar(e, yo + " se va al mazo")
        finMano(e, 1 - i, e.truco.valor, nombre(e, 1 - i) + " gana la mano")
        return ""
    }
    case "tantos": {
        if (!debeResponder(e, i) || p.tipo !== "tantos") return "Ahora no se cantan los tantos"
        var v = envidoDe(e.iniciales[i])
        if (a.valor !== undefined) {                     // mentir: dice unos tantos que no tiene
            v = Number(a.valor)
            if (v !== Math.floor(v) || v < 21 || v > 33) return "Esos tantos no se pueden decir"
        }
        if (i === e.manoDe) {
            e.envido.dicho[i] = v
            avisar(e, yo + ": Tengo " + v)
            e.pendiente = { tipo: "tantos", de: i, a: 1 - i }
            return ""
        }
        if (v <= e.envido.dicho[e.manoDe]) return "Tienen que ser más de " + e.envido.dicho[e.manoDe] + ", o decí son buenas"
        e.envido.dicho[i] = v
        avisar(e, yo + ": " + v + " son mejores")
        cerrarTantos(e, i)
        return ""
    }
    case "sonbuenas": {
        if (!debeResponder(e, i) || p.tipo !== "tantos" || i === e.manoDe) return "Ahora no se dice son buenas"
        avisar(e, yo + ": Son buenas")
        cerrarTantos(e, e.manoDe)
        return ""
    }
    case "mostrar": {
        if (e.fase !== "finMano") return "Los tantos se muestran al final de la mano"
        if (!debeMostrar(e, i)) return "No tenés tantos para mostrar"
        if (mintio(e, i)) return "No tenés los " + e.envido.dicho[i] + " que dijiste"
        anotarTantos(e, i, false)
        return ""
    }
    case "nomostrar": {
        if (e.fase !== "finMano" || !debeMostrar(e, i)) return "No tenés tantos para mostrar"
        perderTantos(e, i, yo + " no muestra los tantos")
        return ""
    }
    case "siguiente":
        if (e.fase !== "finMano") return "La mano no terminó"
        if (e.envido.estado === "porMostrar")
            return "Primero " + nombre(e, e.envido.ganador) + " tiene que mostrar los tantos"
        repartir(e)
        return ""
    case "nueva":
        if (e.fase !== "finPartida") return "La partida no terminó"
        e.puntos = [0, 0]
        e.numeroMano = 0
        e.ganador = -1
        avisar(e, "Nueva partida")
        repartir(e)
        return ""
    }
    return "Acción desconocida: " + a.accion
}

// Un jugador abandona: la partida termina y los demás quedan avisados.
function abandonar(e, i) {
    e.fase = "abandonada"
    e.abandono = i
    e.pendiente = null
    e.trucoEnEspera = null
    e.ganador = e.jugadores.length === 2 ? 1 - i : -1
    e.resumen = nombre(e, i) + " abandonó la partida"
            + (e.ganador >= 0 ? ". Gana " + nombre(e, e.ganador) : "")
    avisar(e, e.resumen)
}

// Contraflor o contraflor al resto: querida gana la flor más alta (empate: el mano).
function resolverFlor(e, quiso) {
    var p = e.pendiente, gan, pts, txt
    if (quiso) {
        var v = [valorFlor(e.iniciales[0]), valorFlor(e.iniciales[1])]
        gan = v[0] > v[1] ? 0 : (v[1] > v[0] ? 1 : e.manoDe)
        pts = p.nivel === "resto" ? puntosFalta(e, gan) : 6
        e.flor.valores = v
        var m = e.manoDe
        txt = "Flor: " + nombre(e, m) + " tiene " + v[m] + ", " + nombre(e, 1 - m) + " tiene " + v[1 - m]
              + ". " + nombre(e, gan) + " gana la flor: +" + pts
    } else {
        gan = p.de
        pts = p.previo === "contraflor" ? 6 : 4
        txt = nombre(e, gan) + " se lleva " + pts + " puntos de flor"
    }
    cerrarFlor(e, gan, pts, txt)
}

function cerrarFlor(e, gan, pts, txt) {
    e.flor.estado = "cerrado"
    e.envido.estado = "cerrado"
    e.flor.resultado = txt
    e.pendiente = e.trucoEnEspera
    e.trucoEnEspera = null
    avisar(e, txt)
    sumar(e, gan, pts)
}

function resolverEnvido(e, quiso) {
    var c = e.envido.cantos, p = e.pendiente, gan, pts, txt
    if (quiso) {
        // Se cantan los tantos: primero el mano, después el otro dice "son buenas" o los suyos
        e.envido.estado = "tantos"
        e.pendiente = { tipo: "tantos", de: 1 - e.manoDe, a: e.manoDe }
        avisar(e, "Canta los tantos " + nombre(e, e.manoDe))
        return
    } else {
        gan = p.de
        pts = 1
        if (c.length > 1) pts = c.slice(0, c.length - 1).reduce(function (s, x) { return s + PUNTOS_CANTO[x] }, 0)
        txt = nombre(e, gan) + " se lleva " + pts + (pts === 1 ? " punto" : " puntos") + " del envido"
    }
    e.envido.estado = "cerrado"
    e.envido.resultado = txt
    e.pendiente = e.trucoEnEspera
    e.trucoEnEspera = null
    avisar(e, txt)
    sumar(e, gan, pts)
}

// Terminó el canto de los tantos: el ganador los muestra al final de la mano
function cerrarTantos(e, gan) {
    e.envido.ganador = gan
    e.envido.estado = "porMostrar"
    e.envido.resultado = nombre(e, gan) + " gana el envido"
    e.pendiente = e.trucoEnEspera
    e.trucoEnEspera = null
    avisar(e, e.envido.resultado + ": al final de la mano tiene que mostrar los tantos")
}

// Quién gana la mano según las bazas (null = todavía no se sabe)
function ganadorMano(b, mano) {
    var n = b.length
    if (n < 2) return null
    if (b[0] === -1) {                                   // primera parda: define la que sigue
        if (b[1] !== -1) return b[1]
        if (n === 3) return b[2] !== -1 ? b[2] : mano
        return null
    }
    if (b[1] === b[0] || b[1] === -1) return b[0]        // ganó las dos, o parda después de ganar
    if (n === 3) return b[2] === -1 ? b[0] : b[2]        // una y una: define la tercera
    return null
}

function cerrarBaza(e, k) {
    var j0 = jerarquia(e.jugadas[0][k]), j1 = jerarquia(e.jugadas[1][k])
    var g = j0 > j1 ? 0 : (j1 > j0 ? 1 : -1)
    e.bazas.push(g)
    avisar(e, g < 0 ? "Parda la " + BAZA[k] : nombre(e, g) + " gana la " + BAZA[k])
    var gm = ganadorMano(e.bazas, e.manoDe)
    if (gm !== null) {
        finMano(e, gm, e.truco.valor, nombre(e, gm) + " gana la mano")
        return
    }
    var lider = g >= 0 ? g : e.lideres[k]                // en parda empieza el mismo
    e.lideres.push(lider)
    e.turno = lider
}

function finMano(e, gan, pts, txt) {
    e.pendiente = null
    e.trucoEnEspera = null
    e.resumen = txt + ": +" + pts + (pts === 1 ? " punto" : " puntos")
    avisar(e, e.resumen)
    e.fase = "finMano"
    // El envido se anota primero. Si las cartas del tanto ya están en la mesa, no hace
    // falta mostrarlas; si los puntos de la mano terminan la partida, tampoco.
    if (e.envido.estado === "porMostrar") {
        var g = e.envido.ganador, enMesa = tantoEnMesa(e, g)
        if (enMesa || e.puntos[gan] + pts >= e.meta) {
            var fin
            if (!mintio(e, g)) fin = anotarTantos(e, g, enMesa)
            else if (enMesa) fin = perderTantos(e, g, "En la mesa se ve que " + nombre(e, g) + " tenía "
                                                + envidoDe(e.iniciales[g]) + ", no " + e.envido.dicho[g])
            else fin = perderTantos(e, g, nombre(e, g) + " no mostró los tantos")
            if (fin) return
        }
    }
    sumar(e, gan, pts)
}
