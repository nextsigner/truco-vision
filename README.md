# truco-vision

**Truco Visión**: truco argentino para personas ciegas, para [Runik](https://github.com/nextsigner/runik).

Juega en **las mismas mesas** que el [Truco común](https://github.com/nextsigner/truco): mismas reglas
(`Truco.js`), mismos mensajes JSON, mismo [jsonwss](https://github.com/nextsigner/jsonwss) o servidor
en el celular. Una persona ciega con Truco Visión juega contra alguien que usa el Truco común, en
cualquiera de los dos papeles (crear la mesa o unirse).

## Una sola cosa por vez, a pantalla completa

La pantalla muestra **una carta, un canto o una opción**, ocupando toda la pantalla.
Siempre se usan los mismos gestos:

| Gesto | Qué hace |
|---|---|
| **Dos dedos a la izquierda / derecha** | Siguiente / anterior (carta, canto u opción) |
| **Doble toque** | Juega la carta o hace lo que dice la pantalla |
| **Un toque** (con TalkBack: apoyar el dedo) | Repite lo que hay en pantalla |
| **Dos dedos hacia arriba** | Cómo va la partida: puntos, malas o buenas, quién es mano, tus cartas y tu envido, lo que se jugó en la mesa, cuánto vale la mano y a quién le toca |
| **Dos dedos hacia abajo** | Repite lo último que pasó |
| **Atrás** | Vuelve (desde el menú, mentir, editar) o pregunta *¿Querés salir del juego?* |

Al llegar al final de la lista vuelve al principio y lo avisa ("Volviste al principio").
Arriba se ve chico el turno y la posición (por ejemplo `2/6`), para quien ve algo.

Con **TalkBack** prendido funciona igual: la app le pide a Runik `accesibilidad.exploracionPropia`
(la capa que le pasa el dedo de TalkBack a la app). En la PC: flechas, Intro y Espacio.

## En la partida

- La lista tiene **tus cartas**, después **los cantos que se pueden hacer en ese momento**
  (Envido, Truco, Quiero, Me voy al mazo…), y al final **Cómo va la partida**, **La mesa** y **Menú**.
- **Cuando te cantan algo**, la lista empieza por las respuestas y la voz te las dice:
  *"Juan cantó truco. ¿Querés? Opciones: Quiero, No quiero, Quiero retruco o Me voy al mazo"*.
- **Al repartir** dice tus tres cartas y tu envido (o tu flor), y pone la primera carta en pantalla.
- Todo lo que hace el rival se dice en voz alta ("Juan juega el 7 de espada", "¡Truco!").
- **Cuando te toca jugar o contestar, el celular vibra.**
- Doble toque en una carta cuando no es tu turno: te dice por qué no podés jugar.
- **Mentir**: abre una lista con los tantos que podés decir ("Tengo 27"); la primera opción es Cancelar.
- **Menú**: volver al juego, lo último que pasó (las últimas jugadas), cómo se usa, la IP de este
  celular (si es el servidor), empezar partida nueva (el que creó la mesa) y abandonar partida (con confirmación).
- En las preguntas de confirmación la primera opción siempre es **No** (no se sale ni se abandona sin querer).

## Inicio

### Búsqueda automática del servidor
Al tocar **Unirme a la mesa**, Truco Visión **busca solo el servidor de truco en tu red Wi-Fi**:
prueba todas las IPs de la red (de `x.x.x.1` a `x.x.x.254`) en el puerto 8765 a la vez, y después
espera unos segundos el estado de la mesa para elegir la mejor: primero una partida tuya (para
volver a entrar), después una mesa esperando rival, después cualquier mesa de truco. Sirve tanto
para un celular con *Crear servidor y mesa en este celular* (del Truco común o de Truco Visión)
como para jsonwss. La IP encontrada queda guardada como servidor. Tarda unos 5 a 10 segundos.
Se puede apagar con **Buscar el servidor solo: No** y escribir el servidor a mano.

Se recorre igual, con dos dedos: **Unirme a la mesa**, **Crear servidor y mesa en este celular**,
**Crear mesa en jsonwss**, **Tu nombre**, **Mesa**, **Buscar el servidor solo**, **Servidor**, puntos (30 o 15), flor, faltas y
**Cómo se usa**. Para cambiar nombre, mesa o servidor: doble toque, *Escribir* (abre el teclado),
y después *Listo* (o Intro del teclado). La IP y el servidor se dicen de a números
("192 punto 168 punto 0 punto 50").

## Archivos

- `main.qml`: lanzador mínimo (muestra el error de QML si algo falla) y el gesto Atrás.
- `TrucoApp.qml`: la interfaz de pantalla completa, la voz y la conexión (igual que el Truco común).
- `Truco.js`: las reglas, idénticas a las del Truco común. **Si se cambia en un repositorio hay que
  copiarlo al otro**, para que las dos apps sigan jugando en la misma mesa.
- `imgs/`: las cartas españolas.

La configuración se guarda aparte del Truco común (`runik-truco-vision`), así cada app tiene su
propio jugador aunque las dos estén en el mismo celular.
