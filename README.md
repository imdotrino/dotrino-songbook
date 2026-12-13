# Songbook (Cancionero)

> **Parte del ecosistema [Dotrino](https://dotrino.com).** Dotrino es un ecosistema de aplicaciones centradas en la privacidad de los datos: tu información es tuya, y las decisiones sobre ella también — qué compartes, con quién, cuándo y por qué. Sin anuncios, sin cookies, sin rastreo de datos, sin vender tu identidad a nadie.

Uso: [wiki.dotrino.com/apps/cancionero](https://wiki.dotrino.com/apps/cancionero/).

Cancionero en `https://songbook.dotrino.com/`: acordes sobre la letra, transposición, diagramas
para guitarra, ukelele y cuatro venezolano, tablaturas que se muestran u ocultan (los instrumentos que se ven valen para todas las
canciones y se guardan en el aparato), afinador con el micrófono, desplazamiento automático (con
la pantalla encendida, que también se puede dejar siempre encendida, y que puede arrancar solo al oír los acordes de la canción), listas (las tuyas y las de estrella, ordenables arrastrando, con filtro y canción anterior y siguiente), casillas para compartir, meter o sacar de una lista o eliminar varias canciones a la vez, compartir cerca una canción, una lista o todo el cancionero (el que recibe acepta y se mezcla sin borrar nada; [`docs/compartir.md`](docs/compartir.md)), importación de smartChord (`.sccrd` sueltos o su zip de respaldo) y ChordPro, y
búsqueda en Cifra Club, Ultimate Guitar y LaCuerda mediante una extensión del navegador.

## Piezas

- **App** (Vite + Vue): `src/`. Las canciones viven en el almacén del usuario
  (`@dotrino/store`, hilos `songbook.songs` y `songbook.lists`), con respaldo cifrado en su bóveda.
- **Núcleo sin dependencias** (`src/lib/`): `chords.js` (leer y transponer acordes, también
  Do-Re-Mi y notación brasileña), `song.js` (texto → líneas, acordes sobre su sílaba),
  `voicing.js` (digitaciones calculadas por búsqueda en el mástil, sin tablas copiadas),
  `importers.js` (smartChord, ChordPro, zip), `sources.js` (búsqueda y lectura de cada sitio),
  `tuner.js` (frecuencia por el método de McLeod, nota y cuerda; el sonido no sale del aparato),
  `listen.js` (croma y plantillas de acordes para arrancar el desplazamiento al oír la canción),
  `share.js` (el mensaje de compartir cerca y la mezcla sin borrar nada).
- **Compartir cerca** (`src/services/share.js`): sellado con `@dotrino/proxy-client` y la
  tarjeta como QR con `@dotrino/qr`; la conexión solo mientras la ventana está abierta.
- **Extensión** (`extension/`, MV3, el mismo paquete para Chrome y Firefox, también Android):
  descarga páginas **solo** de los sitios de su lista y le pasa el HTML a la app; el botón
  «Enviar esta página a Songbook» manda la pestaña abierta (cualquier sitio). Lo que depende de
  cómo está hecho cada sitio vive en la app (`src/lib/sources.js`): si un sitio cambia, se
  arregla publicando la app, sin una versión nueva de la extensión. No hay servidor en medio.
  El build la empaqueta en `public/extension/songbook-extension-<versión>.zip`.

## Desarrollo

```bash
npm install
npm run dev      # https://localhost:3170
npm test         # núcleo: acordes, conversor, digitaciones, importación
npm run build
```

Para probar la extensión: `chrome://extensions` → modo desarrollador → «Cargar sin empaquetar»
→ carpeta `extension/` (en Firefox: `about:debugging` → «Cargar complemento temporal»).
La extensión solo atiende a `https://songbook.dotrino.com`: para probarla contra `npm run dev`,
añade `https://localhost/*` a `content_scripts.matches` y a `APP_ORIGINS` de `bg.js` sin commitearlo.

## Despliegue

Forja de Dotrino (`dotrino-forge`): `git push forge main` construye y sube a S3 + CloudFront
(`"dotrino": { "site": "songbook" }` en `package.json`).

Licencia MIT.
