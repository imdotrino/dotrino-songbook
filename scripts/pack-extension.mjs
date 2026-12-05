// Empaqueta extension/ en public/extension/songbook-extension-<versión>.zip (la versión en el
// nombre, CONVENCIONES §11.5). Zip sin comprimir y sin dependencias: lo lee cualquier navegador.
import { readFileSync, writeFileSync, mkdirSync, readdirSync, statSync, rmSync } from 'node:fs'
import { join, relative } from 'node:path'

const root = new URL('..', import.meta.url).pathname
const src = join(root, 'extension')
const version = JSON.parse(readFileSync(join(src, 'manifest.json'), 'utf8')).version
const outDir = join(root, 'public', 'extension')

/** @param {string} dir @returns {string[]} */
function walk (dir) {
  return readdirSync(dir).flatMap((n) => {
    const p = join(dir, n)
    return statSync(p).isDirectory() ? walk(p) : [p]
  }).sort()
}

const CRC = new Uint32Array(256).map((_, n) => {
  let c = n
  for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1
  return c >>> 0
})
/** @param {Buffer} b */
function crc32 (b) {
  let c = 0xffffffff
  for (const x of b) c = CRC[(c ^ x) & 0xff] ^ (c >>> 8)
  return (c ^ 0xffffffff) >>> 0
}

const locals = []
const centrals = []
let offset = 0
for (const file of walk(src)) {
  const name = Buffer.from(relative(src, file).split('\\').join('/'))
  const data = readFileSync(file)
  const crc = crc32(data)
  const local = Buffer.alloc(30)
  local.writeUInt32LE(0x04034b50, 0); local.writeUInt16LE(20, 4); local.writeUInt16LE(0x800, 6)
  local.writeUInt16LE(0, 8); local.writeUInt32LE(0x00210000, 10) // fecha fija: el zip sale igual en cada build
  local.writeUInt32LE(crc, 14); local.writeUInt32LE(data.length, 18); local.writeUInt32LE(data.length, 22)
  local.writeUInt16LE(name.length, 26); local.writeUInt16LE(0, 28)
  locals.push(local, name, data)
  const central = Buffer.alloc(46)
  central.writeUInt32LE(0x02014b50, 0); central.writeUInt16LE(20, 4); central.writeUInt16LE(20, 6)
  central.writeUInt16LE(0x800, 8); central.writeUInt16LE(0, 10); central.writeUInt32LE(0x00210000, 12)
  central.writeUInt32LE(crc, 16); central.writeUInt32LE(data.length, 20); central.writeUInt32LE(data.length, 24)
  central.writeUInt16LE(name.length, 28); central.writeUInt32LE(offset, 42)
  centrals.push(central, name)
  offset += 30 + name.length + data.length
}
const cd = Buffer.concat(centrals)
const end = Buffer.alloc(22)
end.writeUInt32LE(0x06054b50, 0)
end.writeUInt16LE(centrals.length / 2, 8); end.writeUInt16LE(centrals.length / 2, 10)
end.writeUInt32LE(cd.length, 12); end.writeUInt32LE(offset, 16)

rmSync(outDir, { recursive: true, force: true })
mkdirSync(outDir, { recursive: true })
const out = join(outDir, `songbook-extension-${version}.zip`)
writeFileSync(out, Buffer.concat([...locals, cd, end]))
console.log(`pack-extension: ${relative(root, out)} (${centrals.length / 2} files)`)
