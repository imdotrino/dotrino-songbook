// Compartir cerca: la conexión con el transporte del ecosistema (@dotrino/proxy-client), abierta
// SOLO mientras «Recibir» o «Compartir» están en pantalla.
//
// Todo va SELLADO (CONVENCIONES §4.1): la llave privada de cifrado vive en la bóveda, así que
// sellar y abrir se le delegan (`identitySealing`). El pilar elige el camino: directo en la misma
// red (WebRTC) o Bluetooth en las nativas; el proxio solo para lo pequeño. Lo grande sin camino
// directo falla con `needs-direct-or-config` y la pantalla lo explica.
import { WebSocketProxyClient, identitySealing, encodeContact, decodeContact } from '@dotrino/proxy-client'
import { getIdentity } from './identity.js'
import { readShare } from '../lib/share.js'
import { codeError } from '../lib/errors.js'

const PROXY = 'wss://proxy.dotrino.com'
/** La marca de la app en los sobres y en el ruteo del proxio: lo que no es del cancionero no se abre aquí. */
export const APP = 'songbook'

/** @typedef {import('@dotrino/proxy-client').WebSocketProxyClient} Client */

/** @type {Promise<Client> | null} */
let opening = null
let users = 0

/**
 * Abre la conexión (o reusa la abierta) identificada con tu perfil. Cada `openLink` se cierra
 * con su `closeLink`; al cerrar el último, se desconecta.
 * @returns {Promise<Client>}
 */
export function openLink () {
  users++
  if (!opening) {
    opening = connect().catch((e) => {
      opening = null
      users = 0
      throw e
    })
  }
  return opening
}

/** @returns {Promise<Client>} */
async function connect () {
  const id = await getIdentity()
  const publickey = id.me?.publickey
  if (!publickey) throw codeError('share-no-identity', 'the identity has no publickey: nothing can be sealed')
  // Una conexión nueva cada vez: al cerrar se apaga entera (y sin reintentos), y la siguiente
  // apertura empieza limpia.
  const client = new WebSocketProxyClient({
    url: PROXY,
    app: APP,
    requireSealed: true,
    myEncPub: await id.getEncryptionPubkey(),
    sealing: identitySealing(id, { app: APP }),
  })
  await client.connect()
  // El TURN y el buzón del perfil, si los tiene (docs/transporte-del-perfil.md del pilar).
  client.setTransport(id.transport)
  await client.identifyAs({ publickey, sign: (/** @type {any} */ d) => id.signData(d) })
  return client
}

export function closeLink () {
  users = Math.max(0, users - 1)
  if (users > 0 || !opening) return
  const p = opening
  opening = null
  p.then((c) => c.disconnect()).catch(() => {})
}

/**
 * Tu tarjeta para que te encuentren: la del pilar (`to=<llave>&nick=<nombre>`), la misma que se
 * anuncia por Bluetooth y red local en las apps nativas (kind `songbook`).
 */
export async function myCard () {
  const id = await getIdentity()
  const publickey = id.me?.publickey
  if (!publickey) throw codeError('share-no-identity', 'the identity has no publickey')
  let name = ''
  try { name = (await id.currentProfile())?.name || '' } catch (e) { console.warn('[songbook] profile name:', e) }
  return encodeContact({ publickey, nickname: name || id.me?.nickname || '' })
}

/** @param {string} text */
export function readCard (text) {
  const t = text.trim()
  // El QR puede traer la tarjeta sola o dentro de un enlace (`…#to=…`).
  const i = t.indexOf('to=')
  return i < 0 ? null : decodeContact(t.slice(i))
}

/**
 * Escucha lo que llega mientras «Recibir» está abierto.
 * @param {Client} client
 * @param {{ onShare: (share: import('../lib/share.js').SharePayload, fromPubkey: string) => void, onProgress?: (got: number, of: number) => void }} h
 * @returns {() => void} deja de escuchar
 */
export function listen (client, { onShare, onProgress }) {
  const offMsg = client.on('message', (/** @type {string} */ _from, /** @type {unknown} */ payload, /** @type {any} */ meta) => {
    if (!meta?.sealed) return
    const share = readShare(payload)
    if (share) onShare(share, meta.fromPubkey || '')
  })
  const offPart = client.on('incoming', (/** @type {string} */ _from, /** @type {{ got: number, of: number, done?: boolean }} */ p) => {
    if (onProgress && !p.done) onProgress(p.got, p.of)
  })
  return () => { offMsg(); offPart() }
}

/**
 * Manda lo compartido a quien tiene «Recibir» abierto. Primero se le busca CONECTADO (si no está,
 * no se deja en ninguna cola: se dice), y se le manda por su dirección, que es lo único que puede
 * subir a un camino directo.
 * @param {Client} client
 * @param {string} pubkey la del que recibe (de su tarjeta)
 * @param {import('../lib/share.js').SharePayload} payload
 */
export async function sendShare (client, pubkey, payload) {
  const token = await client.locate(pubkey, { app: APP, timeoutMs: 8000 })
  if (!token) throw codeError('share-not-receiving', 'the other device is not connected with «Receive» open')
  await client.sendSealedTo(token, payload, { peerPubkey: pubkey })
}
