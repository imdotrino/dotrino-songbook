// Textos es/en. Español neutro, con tuteo. El idioma lo decide el toggle de
// <dotrino-topbar> (clave común 'dotrino.lang'); aquí solo se sigue su evento.
import { ref } from 'vue'

export const messages = {
  es: {
    app: 'Cancionero',
    boot: { loading: 'Abriendo tu cancionero…', retry: 'Reintentar' },
    library: {
      filter: 'Buscar en tus canciones',
      new: 'Nueva',
      import: 'Importar',
      web: 'Buscar en internet',
      empty: 'Todavía no tienes canciones. Crea una, importa tus archivos o búscala en internet.',
      none: 'Ninguna canción coincide.',
      count: '{count} canciones',
      byTitle: 'Por título',
      byArtist: 'Por artista',
      byStar: 'Con estrella',
      star: 'Marcar con estrella',
      noArtist: 'Sin artista',
    },
    importer: {
      done: '{count} canciones importadas.',
      skipped: '{count} archivos no son canciones y se dejaron fuera.',
      nothing: 'No se encontró ninguna canción en esos archivos.',
      failed: 'No se pudieron leer los archivos: {message}',
    },
    song: {
      transpose: 'Transponer',
      down: 'Bajar un semitono',
      up: 'Subir un semitono',
      reset: 'Tono original',
      key: 'Tono',
      instrument: 'Instrumento',
      play: 'Desplazar solo',
      pause: 'Pausa',
      slower: 'Más lento',
      faster: 'Más rápido',
      speed: 'Velocidad {n}',
      auto: 'Auto',
      autoStart: 'Empezar a desplazar solo al oír los primeros acordes de la canción',
      autoListening: 'Esperando los primeros acordes…',
      autoHeard: 'Oigo {chord}…',
      smaller: 'Letra más pequeña',
      bigger: 'Letra más grande',
      diagrams: 'Diagramas',
      edit: 'Editar',
      remove: 'Eliminar',
      removeTitle: '¿Eliminar «{title}»?',
      removeBody: 'Se borra en todos tus aparatos. No se puede deshacer.',
      removeConfirm: 'Sí, eliminar',
      removed: 'Canción eliminada.',
      cancel: 'Cancelar',
      source: 'Origen',
      variants: 'Ver variantes',
      save: 'Guardar',
      variantsOf: 'Variantes de {chord}',
      useVariant: 'Usar esta',
      yourShape: 'Tu digitación',
      noShape: 'Sin digitación',
    },
    instruments: { guitar: 'Guitarra', ukulele: 'Ukelele', cuatro: 'Cuatro venezolano' },
    search: { clear: 'Borrar la búsqueda' },
    tuner: {
      open: 'Afinador',
      title: 'Afinador',
      close: 'Cerrar',
      start: 'Escuchar',
      stop: 'Parar',
      hint: 'Toca una cuerda cerca del micrófono.',
      string: 'Cuerda {n}',
      strings: 'Cuerdas',
      chromatic: 'Cromático',
      in: 'afinada',
      up: 'sube el tono',
      down: 'baja el tono',
      reference: 'Toca una cuerda de la lista para oír su nota y afinar solo esa.',
      lockedHint: 'Afinando solo esa cuerda. Tócala otra vez para volver a la que suene.',
      denied: 'No hay permiso para usar el micrófono. Dalo en los ajustes y vuelve a intentarlo.',
      noMic: 'No se pudo abrir el micrófono.',
      private: 'El sonido se analiza en este aparato. No se guarda ni se envía.',
    },
    editor: {
      newTitle: 'Nueva canción',
      title: 'Título',
      artist: 'Artista',
      key: 'Tono (opcional)',
      body: 'Letra y acordes',
      placeholder: 'Pega aquí la canción: los acordes en la línea de arriba de la letra, o entre corchetes [C] dentro de la letra.',
      save: 'Guardar',
      saved: 'Canción guardada.',
      cancel: 'Cancelar',
      needTitle: 'Ponle un título.',
      needBody: 'Falta la letra.',
      fromSource: 'Traída de {source}. Revísala antes de guardar.',
    },
    web: {
      title: 'Buscar en internet',
      placeholder: 'Canción o artista',
      search: 'Buscar',
      searching: 'Buscando…',
      opening: 'Trayendo la canción…',
      none: 'Sin resultados.',
      failed: 'No respondió ({code}).',
      needExtension: 'Para buscar en Cifra Club, Ultimate Guitar y LaCuerda desde aquí, instala la extensión de Songbook en el navegador de tu computadora o en Firefox para Android.',
      download: 'Descargar la extensión',
      orPaste: 'Sin la extensión: copia la canción de la página y pégala en una nueva.',
      pasteNew: 'Pegar una canción',
      cantRead: 'No se pudo leer la canción de esa página.',
      imported: 'Página recibida de la extensión. Revísala antes de guardar.',
    },
    share: {
      onlyUrl: 'Desde el teléfono no se puede leer esa página: copia la canción y pégala aquí.',
    },
    native: {
      noProfile: 'Este teléfono todavía no tiene un perfil de Dotrino. Créalo aquí mismo o adopta uno que ya tengas.',
      noIdentityApp: 'Tu perfil de Dotrino vive en la app «Identidad Dotrino». Instálala y vuelve aquí.',
      createProfile: 'Crear perfil',
      adoptProfile: 'Adoptar un perfil',
      back: 'Volver a tus canciones',
      searchHint: 'Busca a la vez en Cifra Club, Ultimate Guitar y LaCuerda. La canción la descarga este teléfono, sin pasar por Dotrino.',
      pageHint: '{source} no deja que la app descargue la canción. Aquí tienes su página: cuando cargue, pulsa «Traer esta canción».',
      bringPage: 'Traer esta canción',
    },
    errors: {
      'identity-unreachable': 'No se pudo abrir tu identidad. Revisa tu conexión y reintenta.',
      'store-unreachable': 'No se pudo abrir tu almacén. Revisa tu conexión y reintenta.',
      'store-no-profile': 'Este navegador no tiene un perfil abierto. Crea uno o entra con el botón de perfil.',
      'store-identity-mismatch': 'El almacén está abierto con otro perfil. Recarga la página.',
      'store-profile-mismatch': 'El almacén está abierto con otro perfil. Recarga la página.',
      'extension-missing': 'La extensión no está instalada.',
      'extension-timeout': 'La extensión no contestó.',
      'host-not-allowed': 'Ese sitio no está en la lista de la extensión.',
      http: 'El sitio contestó con un error.',
      network: 'No hay conexión con ese sitio.',
      other: 'Algo falló: {message}',
    },
  },
  en: {
    app: 'Songbook',
    boot: { loading: 'Opening your songbook…', retry: 'Retry' },
    library: {
      filter: 'Search your songs',
      new: 'New',
      import: 'Import',
      web: 'Search the web',
      empty: 'You have no songs yet. Create one, import your files or find it on the web.',
      none: 'No song matches.',
      count: '{count} songs',
      byTitle: 'By title',
      byArtist: 'By artist',
      byStar: 'Starred',
      star: 'Star',
      noArtist: 'No artist',
    },
    importer: {
      done: '{count} songs imported.',
      skipped: '{count} files are not songs and were left out.',
      nothing: 'No songs were found in those files.',
      failed: 'Could not read the files: {message}',
    },
    song: {
      transpose: 'Transpose',
      down: 'Down a semitone',
      up: 'Up a semitone',
      reset: 'Original key',
      key: 'Key',
      instrument: 'Instrument',
      play: 'Auto scroll',
      pause: 'Pause',
      slower: 'Slower',
      faster: 'Faster',
      speed: 'Speed {n}',
      auto: 'Auto',
      autoStart: 'Start scrolling on its own when the first chords of the song are heard',
      autoListening: 'Waiting for the first chords…',
      autoHeard: 'Hearing {chord}…',
      smaller: 'Smaller text',
      bigger: 'Bigger text',
      diagrams: 'Diagrams',
      edit: 'Edit',
      remove: 'Delete',
      removeTitle: 'Delete “{title}”?',
      removeBody: 'It is deleted on all your devices. This cannot be undone.',
      removeConfirm: 'Yes, delete',
      removed: 'Song deleted.',
      cancel: 'Cancel',
      source: 'Source',
      variants: 'See variants',
      save: 'Save',
      variantsOf: 'Variants of {chord}',
      useVariant: 'Use this one',
      yourShape: 'Your shape',
      noShape: 'No shape',
    },
    instruments: { guitar: 'Guitar', ukulele: 'Ukulele', cuatro: 'Venezuelan cuatro' },
    search: { clear: 'Clear the search' },
    tuner: {
      open: 'Tuner',
      title: 'Tuner',
      close: 'Close',
      start: 'Listen',
      stop: 'Stop',
      hint: 'Play a string near the microphone.',
      string: 'String {n}',
      strings: 'Strings',
      chromatic: 'Chromatic',
      in: 'in tune',
      up: 'tune up',
      down: 'tune down',
      reference: 'Tap a string in the list to hear its note and tune only that one.',
      lockedHint: 'Tuning only that string. Tap it again to go back to whichever string plays.',
      denied: 'There is no permission to use the microphone. Allow it in the settings and try again.',
      noMic: 'The microphone could not be opened.',
      private: 'The sound is analyzed on this device. It is not stored or sent.',
    },
    editor: {
      newTitle: 'New song',
      title: 'Title',
      artist: 'Artist',
      key: 'Key (optional)',
      body: 'Lyrics and chords',
      placeholder: 'Paste the song here: chords on the line above the lyrics, or in brackets [C] inside the lyrics.',
      save: 'Save',
      saved: 'Song saved.',
      cancel: 'Cancel',
      needTitle: 'Give it a title.',
      needBody: 'The lyrics are missing.',
      fromSource: 'Brought from {source}. Check it before saving.',
    },
    web: {
      title: 'Search the web',
      placeholder: 'Song or artist',
      search: 'Search',
      searching: 'Searching…',
      opening: 'Bringing the song…',
      none: 'No results.',
      failed: 'Did not answer ({code}).',
      needExtension: 'To search Cifra Club, Ultimate Guitar and LaCuerda from here, install the Songbook extension in your computer’s browser or in Firefox for Android.',
      download: 'Download the extension',
      orPaste: 'Without the extension: copy the song from the page and paste it into a new one.',
      pasteNew: 'Paste a song',
      cantRead: 'Could not read the song from that page.',
      imported: 'Page received from the extension. Check it before saving.',
    },
    share: {
      onlyUrl: 'That page cannot be read from the phone: copy the song and paste it here.',
    },
    native: {
      noProfile: 'This phone has no Dotrino profile yet. Create it right here, or adopt one you already have.',
      noIdentityApp: 'Your Dotrino profile lives in the «Dotrino Identity» app. Install it and come back here.',
      createProfile: 'Create profile',
      adoptProfile: 'Adopt a profile',
      back: 'Back to your songs',
      searchHint: 'Searches Cifra Club, Ultimate Guitar and LaCuerda at once. This phone downloads the song, without going through Dotrino.',
      pageHint: '{source} does not let the app download the song. Here is its page: when it loads, tap “Bring this song”.',
      bringPage: 'Bring this song',
    },
    errors: {
      'identity-unreachable': 'Could not open your identity. Check your connection and retry.',
      'store-unreachable': 'Could not open your storage. Check your connection and retry.',
      'store-no-profile': 'This browser has no open profile. Create one or sign in with the profile button.',
      'store-identity-mismatch': 'The storage is open with another profile. Reload the page.',
      'store-profile-mismatch': 'The storage is open with another profile. Reload the page.',
      'extension-missing': 'The extension is not installed.',
      'extension-timeout': 'The extension did not answer.',
      'host-not-allowed': 'That site is not on the extension’s list.',
      http: 'The site answered with an error.',
      network: 'No connection to that site.',
      other: 'Something failed: {message}',
    },
  },
}

/** @returns {'es' | 'en'} */
function initialLang () {
  try {
    const saved = localStorage.getItem('dotrino.lang')
    if (saved === 'es' || saved === 'en') return saved
  } catch { /* modo privado */ }
  return (navigator.language || 'es').toLowerCase().startsWith('es') ? 'es' : 'en'
}

export const lang = ref(initialLang())

/** @param {string} l */
export function setLang (l) {
  lang.value = l === 'en' ? 'en' : 'es'
  document.documentElement.lang = lang.value
}

/**
 * @param {string} key  «song.play»
 * @param {Record<string, string | number>} [vars]
 */
export function t (key, vars) {
  /** @type {any} */
  let cur = messages[lang.value]
  for (const k of key.split('.')) cur = cur?.[k]
  if (typeof cur !== 'string') return key
  return vars ? cur.replace(/\{(\w+)\}/g, (_, k) => String(vars[k] ?? '')) : cur
}

/** @param {unknown} e */
export function errorText (e) {
  const code = /** @type {{ code?: string }} */ (e)?.code
  const known = code && /** @type {any} */ (messages[lang.value].errors)[code]
  if (known) return known
  return t('errors.other', { message: e instanceof Error ? e.message : String(e) })
}
