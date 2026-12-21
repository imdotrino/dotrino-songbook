// Estado de las versiones en App Store Connect: dotrino-env run --ns claude -- node scripts/asc-status.mjs 6843470942
import crypto from 'node:crypto'
const { NOTARY_KEY_ID: kid, NOTARY_ISSUER_ID: iss, NOTARY_KEY_P8_B64: p8 } = process.env
if (!kid || !iss || !p8) throw new Error('missing key env')
const key = crypto.createPrivateKey(Buffer.from(p8, 'base64').toString())
const b64 = (o) => Buffer.from(JSON.stringify(o)).toString('base64url')
const now = Math.floor(Date.now() / 1000)
const head = b64({ alg: 'ES256', kid, typ: 'JWT' })
const body = b64({ iss, iat: now, exp: now + 600, aud: 'appstoreconnect-v1' })
const sig = crypto.sign('sha256', Buffer.from(`${head}.${body}`), { key, dsaEncoding: 'ieee-p1363' }).toString('base64url')
const jwt = `${head}.${body}.${sig}`
const get = async (p) => {
  const r = await fetch('https://api.appstoreconnect.apple.com' + p, { headers: { Authorization: `Bearer ${jwt}` } })
  const j = await r.json()
  if (!r.ok) throw new Error(`${r.status} ${JSON.stringify(j.errors)}`)
  return j
}
const app = process.argv[2]
const v = await get(`/v1/apps/${app}/appStoreVersions?limit=10&include=build`)
const builds = Object.fromEntries((v.included || []).map((b) => [b.id, b.attributes.version]))
for (const x of v.data) {
  const a = x.attributes
  console.log(a.platform, a.versionString, 'build', builds[x.relationships?.build?.data?.id] ?? '-', a.appStoreState, a.appVersionState ?? '', 'created', a.createdDate)
}
try {
  const s = await get(`/v1/reviewSubmissions?filter[app]=${app}&limit=10`)
  for (const x of s.data) console.log('submission', x.attributes.state, x.attributes.submittedDate)
} catch (e) { console.log('reviewSubmissions:', e.message) }
