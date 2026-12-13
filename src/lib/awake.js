// La pantalla no se apaga mientras alguien lo pida: el ajuste «Pantalla siempre encendida» y el
// desplazamiento de una canción. El navegador suelta el permiso al ocultar la página y puede negarlo
// sin un gesto del usuario: se vuelve a pedir al volver y en el siguiente toque.

export const canStayAwake = typeof navigator !== 'undefined' && 'wakeLock' in navigator

/** @type {Set<'setting' | 'scroll'>} */
const reasons = new Set()
/** @type {WakeLockSentinel | null} */
let lock = null
let asking = false

async function sync () {
  if (!canStayAwake || asking) return
  if (!reasons.size) {
    const l = lock
    lock = null
    await l?.release()
    return
  }
  if ((lock && !lock.released) || document.visibilityState !== 'visible') return
  asking = true
  try {
    lock = await navigator.wakeLock.request('screen')
  } catch (e) {
    console.warn('[songbook] screen wake lock:', e)
    addEventListener('pointerup', sync, { once: true })
    return
  } finally { asking = false }
  // Si mientras se pedía dejó de hacer falta, se suelta.
  if (!reasons.size) await sync()
}

/** @param {'setting' | 'scroll'} reason @param {boolean} on */
export function stayAwake (reason, on) {
  if (on) reasons.add(reason)
  else reasons.delete(reason)
  return sync()
}

if (canStayAwake) document.addEventListener('visibilitychange', sync)
