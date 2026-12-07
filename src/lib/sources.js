// Buscar canciones en otros sitios y convertir su página a texto de acordes.
//
// La app no puede leer otra web (el navegador lo impide). Lo que descarga es la extensión de
// Songbook (ver extension.js), y solo de los sitios de esta lista. Aquí vive todo lo que
// depende de cómo está hecho cada sitio: si un sitio cambia, se arregla publicando la app,
// sin tocar la extensión. Nada pasa por un servidor de Dotrino.

import { normalize, isChordLine } from './song.js'
import { stripUgTags, splitName } from './importers.js'

/**
 * @typedef {object} Hit
 * @property {string} source   id del sitio
 * @property {string} title
 * @property {string} artist
 * @property {string} url
 * @property {string} [detail]  «4.8 ★ · 770 votos», «versión 2»…
 */

/**
 * @typedef {object} Fetched
 * @property {string} title
 * @property {string} artist
 * @property {string} body
 * @property {string} [key]
 * @property {string} url
 */

/**
 * @typedef {object} Source
 * @property {string} id
 * @property {string} name
 * @property {string[]} domains  el sitio y sus subdominios (Ultimate Guitar manda a es., de., …)
 * @property {(q: string) => string} searchUrl
 * @property {(html: string, q: string) => Hit[]} parseSearch
 * @property {(html: string, url: string) => Fetched | null} parseSong
 */

/** @param {string} html */
function doc (html) {
  return new DOMParser().parseFromString(html, 'text/html')
}

/**
 * El primer elemento del PRIMER selector que encuentre algo. Con una lista separada por comas,
 * querySelector devuelve el primero en el documento que cumpla cualquiera: en LaCuerda eso es
 * `<pre id="tCode">` (el código de la canción), que va antes que la letra.
 * @param {ParentNode} root @param {string[]} selectors
 */
function pick (root, selectors) {
  for (const sel of selectors) {
    const el = root.querySelector(sel)
    if (el) return el
  }
  return null
}

/** @param {string} s */
function decodeEntities (s) {
  const t = document.createElement('textarea')
  t.innerHTML = s
  return t.value
}

/**
 * Ultimate Guitar mete todos los datos de la página en un JSON dentro de `.js-store`.
 * @param {Document} d
 */
function ugStore (d) {
  const el = d.querySelector('.js-store')
  const raw = el?.getAttribute('data-content')
  if (!raw) return null
  try { return JSON.parse(raw) } catch { return null }
}

/** @type {Source} */
const ultimateGuitar = {
  id: 'ug',
  name: 'Ultimate Guitar',
  domains: ['ultimate-guitar.com'],
  searchUrl: (q) => `https://www.ultimate-guitar.com/search.php?search_type=title&value=${encodeURIComponent(q)}`,
  parseSearch (html) {
    const data = ugStore(doc(html))?.store?.page?.data
    /** @type {any[]} */
    const results = Array.isArray(data?.results) ? data.results : []
    return results
      .filter((r) => /chords/i.test(r.type || '') && typeof r.tab_url === 'string' && r.tab_url.includes('/tab/'))
      .map((r) => ({
        source: 'ug',
        title: String(r.song_name || ''),
        artist: String(r.artist_name || ''),
        url: r.tab_url,
        detail: [r.type, r.version ? `v${r.version}` : '', r.rating ? `${Number(r.rating).toFixed(1)} ★` : '', r.votes ? `${r.votes}` : ''].filter(Boolean).join(' · '),
      }))
  },
  parseSong (html, url) {
    const data = ugStore(doc(html))?.store?.page?.data
    const content = data?.tab_view?.wiki_tab?.content
    if (typeof content !== 'string') return null
    return {
      title: String(data?.tab?.song_name || ''),
      artist: String(data?.tab?.artist_name || ''),
      key: data?.tab?.tonality_name || undefined,
      body: normalize(stripUgTags(content)).trim(),
      url,
    }
  },
}

/**
 * Cifra Club busca con un servicio aparte que contesta JSONP: «suggest_callback({...})».
 * @param {string} text
 */
function unwrapJsonp (text) {
  const a = text.indexOf('(')
  const b = text.lastIndexOf(')')
  const json = a >= 0 && b > a ? text.slice(a + 1, b) : text
  try { return JSON.parse(json) } catch { return null }
}

/** @type {Source} */
const cifraClub = {
  id: 'cifraclub',
  name: 'Cifra Club',
  domains: ['cifraclub.com', 'cifraclub.com.br', 'solr.sscdn.co'],
  searchUrl: (q) => `https://solr.sscdn.co/cc/h2/?q=${encodeURIComponent(q)}&limit=20`,
  parseSearch (text) {
    const data = unwrapJsonp(text)
    /** @type {any[]} */
    const docs = data?.response?.docs || []
    // t = 2: canción (t = 1 es un artista). d = artista en la URL, u = canción en la URL.
    return docs
      .filter((x) => String(x.t) === '2' && x.d && x.u)
      .map((x) => ({
        source: 'cifraclub',
        title: String(x.m || x.txt || ''),
        artist: String(x.a || x.art || ''),
        url: `https://www.cifraclub.com/${x.d}/${x.u}/`,
      }))
  },
  parseSong (html, url) {
    const d = doc(html)
    const pre = pick(d, ['.cifra_cnt pre', '.cifra pre', 'pre'])
    if (!pre) return null
    // La página nueva (2026) dice canción y artista en su JSON-LD; la vieja, en h1.t1 y h2.t3.
    const rec = ccRecording(d)
    return {
      title: rec?.title || d.querySelector('h1.t1')?.textContent?.trim() || '',
      artist: rec?.artist || pick(d, ['h2.t3 a', 'h2.t3'])?.textContent?.trim() || '',
      key: (d.querySelector('[data-anchor="--chord-tone"]') || d.querySelector('#cifra_tom a'))?.textContent?.trim() || undefined,
      body: preText(pre),
      url,
    }
  },
}

/**
 * Canción y artista del JSON-LD MusicRecording de Cifra Club («Artista - Canción» en name).
 * @param {Document} d
 * @returns {{ title: string, artist: string } | null}
 */
function ccRecording (d) {
  for (const s of d.querySelectorAll('script[type="application/ld+json"]')) {
    let data
    try { data = JSON.parse(s.textContent || '') } catch { continue }
    const type = [].concat(data?.['@type'] || [])
    if (!type.includes('MusicRecording')) continue
    const artist = String(data.byArtist?.name || '').trim()
    let title = String(data.name || '').trim()
    if (artist && title.startsWith(artist + ' - ')) title = title.slice(artist.length + 3).trim()
    if (title) return { title, artist }
  }
  return null
}

/**
 * Nombre de canción → cómo lo escribe LaCuerda en la URL («Hotel California» → hotel_california).
 * @param {string} s
 */
function lcSlug (s) {
  return s.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase()
    .replace(/[^a-z0-9]+/g, '_').replace(/^_+|_+$/g, '')
}

/** @type {Source} */
const laCuerda = {
  id: 'lacuerda',
  name: 'LaCuerda',
  domains: ['lacuerda.net'],
  searchUrl: (q) => `https://acordes.lacuerda.net/busca.php?exp=${encodeURIComponent(q)}`,
  parseSearch (html) {
    const d = doc(html)
    /** @type {Hit[]} */
    const out = []
    for (const row of d.querySelectorAll('#s_main tr')) {
      const a = row.querySelector('td a[href^="/"]')
      const href = a?.getAttribute('href')
      if (!a || !href) continue
      const artist = a.textContent?.trim() || ''
      for (const li of row.querySelectorAll('li')) {
        const title = li.textContent?.trim() || ''
        if (!title) continue
        out.push({ source: 'lacuerda', title, artist, url: `https://acordes.lacuerda.net${href}${lcSlug(title)}.shtml` })
      }
    }
    return out
  },
  parseSong (html, url) {
    const d = doc(html)
    const pre = pick(d, ['#t_body pre', 'pre'])
    if (!pre) return null
    const name = splitName(d.querySelector('h1')?.textContent || d.title || '')
    return {
      title: pick(d, ['#tH1 h1', 'h1'])?.textContent?.trim() || name.title,
      artist: pick(d, ['#tH1 h2 a', 'h2 a'])?.textContent?.trim() || name.artist,
      body: preText(pre),
      url,
    }
  },
}

export const SOURCES = [cifraClub, ultimateGuitar, laCuerda]

/**
 * ¿El host es el dominio o uno de sus subdominios?
 * @param {string} host @param {string} domain
 */
export function hostIn (host, domain) {
  return host === domain || host.endsWith('.' + domain)
}

/** @param {string} url */
export function sourceForUrl (url) {
  let host = ''
  try { host = new URL(url).hostname } catch { return null }
  return SOURCES.find((s) => s.domains.some((d) => hostIn(host, d))) || null
}

/**
 * Texto de un <pre>: los acordes vienen en <b>, <a>, <span>; los saltos, en <br> o \n.
 * @param {Element} pre
 */
function preText (pre) {
  const clone = /** @type {Element} */ (pre.cloneNode(true))
  for (const br of clone.querySelectorAll('br')) br.replaceWith('\n')
  // Cifra Club pone las tablaturas en un <span class="tablatura"> con su propio formato: van igual.
  return normalize(clone.textContent || '').replace(/\n{3,}/g, '\n\n').trim()
}

/**
 * Cualquier página (la que el usuario manda desde la extensión): busca el bloque con más
 * líneas de acordes. Primero los <pre>; si no hay, el texto de la página.
 * @param {string} html
 * @param {string} url
 * @returns {Fetched | null}
 */
export function parseAnyPage (html, url) {
  const known = sourceForUrl(url)
  if (known) {
    const r = known.parseSong(html, url)
    if (r && r.body) return r
  }
  const d = doc(html)
  const titleText = d.querySelector('meta[property="og:title"]')?.getAttribute('content') || d.querySelector('h1')?.textContent || d.title || ''
  const name = splitName(decodeEntities(titleText).replace(/\s*[|·].*$/, ''))
  let best = ''
  let bestScore = 0
  for (const pre of d.querySelectorAll('pre')) {
    const text = preText(pre)
    const score = text.split('\n').filter(isChordLine).length
    if (score > bestScore) { best = text; bestScore = score }
  }
  if (bestScore < 2) {
    // Sin <pre>: el texto visible, desde la primera línea de acordes hasta la última.
    const lines = normalize(d.body?.innerText || d.body?.textContent || '').split('\n')
    const first = lines.findIndex(isChordLine)
    let last = -1
    for (let i = lines.length - 1; i >= 0; i--) if (isChordLine(lines[i])) { last = i; break }
    if (first >= 0 && last > first) {
      const block = lines.slice(first, Math.min(lines.length, last + 2)).join('\n')
      const score = block.split('\n').filter(isChordLine).length
      if (score > bestScore) { best = block.trim(); bestScore = score }
    }
  }
  if (bestScore < 2) return null
  return { title: name.title, artist: name.artist, body: best, url }
}
