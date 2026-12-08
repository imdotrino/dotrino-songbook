# Compartir cerca

Una canción, una lista (o «★») o el cancionero entero pasan de un aparato a otro. Lo mandado no
toca ningún servidor en claro: va **sellado** para la llave del que recibe, y el pilar del transporte
(`@dotrino/proxy-client`, `dotrino-native` en las apps) elige el camino más directo.

## Cómo se encuentran

1. El que **recibe** abre «Recibir». Su aparato se conecta al transporte identificado con su
   perfil (`app: "songbook"`) y enseña su **tarjeta** como QR: la tarjeta de contacto del pilar,
   `to=<base64url de la publickey>&nick=<nombre del perfil>` (`encodeContact` /
   `decodeContact`, `BleWire` en `dotrino-native`).
   Las apps nativas, además, la **anuncian cerca** con `Nearby` (Bluetooth y red local),
   kind **`songbook`**. El navegador no puede anunciarse ni buscar: en la web solo hay QR.
2. El que **envía** abre «Compartir cerca» (en una canción, en la biblioteca con una lista o «★»
   elegida, o sin filtro para todo) y escanea el QR, o en las nativas elige a quien ve cerca
   (`Nearby.discover("songbook")`).
3. Lo busca **conectado**: `locate(pubkey, { app: "songbook" })`. Si no contesta, no se deja nada
   en ninguna cola: se dice (`share-not-receiving`).
4. Se lo manda por su dirección: `sendSealedTo(token, mensaje, { peerPubkey })`. Lo pequeño sale
   ya; lo que no cabe en una parte del proxio (768 KB) espera al canal directo (misma red, o
   Bluetooth en las nativas) o al buzón del perfil, y si no hay ninguno falla con
   `needs-direct-or-config`, que la app explica como «conéctense a la misma red wifi».
5. El que recibe ve «<nick> te manda N canciones (y M listas)» y **acepta o rechaza**.

La conexión con el transporte solo está abierta mientras «Recibir» o «Compartir cerca» están en
pantalla.

## El mensaje

```json
{
  "t": "songbook.share",
  "v": 1,
  "nick": "Ana",
  "songs": [
    { "id": "…", "title": "…", "artist": "…", "body": "…", "key": "G", "transpose": 0, "speed": 3,
      "instrument": "guitar", "grips": [], "shapes": {}, "source": "…", "created": 0, "ts": 0 }
  ],
  "lists": [ { "id": "…", "name": "Misa", "order": ["<id de canción>", "…"] } ]
}
```

- Las canciones llevan los campos del hilo `songbook.songs` **menos `star` y `lists`**, que son
  de cada uno. Lo vacío no va.
- El `order` de cada lista dice qué canciones van en ella y en qué orden; solo ids de canciones
  que viajan en el mismo mensaje. El registro `starred` (el orden de «★») nunca viaja: «★» se
  comparte como canciones sueltas.
- `readShare` rechaza lo que no es exactamente esto (otro `t`, otro `v`, una canción sin `id`,
  `title` o `body`, una lista sin nombre o con id `starred`) y descarta los campos que sobran.

## La mezcla: no se borra nada

`mergeShare(local, entrante, { newId, now })` (`src/lib/share.js`):

| Llega | Qué pasa |
|---|---|
| canción con la misma **huella** que una tuya | no entra; se usa la tuya |
| canción con un **id que ya tienes** y distinta | entra como **copia** con un id nuevo («se guardan las dos») |
| canción nueva | entra con su id, sin estrella, `ts = now` |
| lista con un id que ya tienes, o con el **mismo nombre** | suma al final de su orden las canciones que le falten |
| lista nueva | se crea con su id y su orden |
| una canción tuya que entra en una lista | solo gana esa lista (`patchSongs`) |

**Huella** (`songPrint`): `título.trim() + "\0" + artista.trim() + "\0" + letra` con los saltos de
línea como `\n` y sin espacios en los extremos. Distingue mayúsculas. Por eso compartir lo mismo
dos veces no añade nada la segunda.

**Nombre de lista** (`listKey`): sin acentos (NFD sin marcas), en minúsculas y sin espacios en los
extremos.

Devuelve `{ addSongs, addLists, updateLists, patchSongs, skipped, copies }`. Tu estrella, tus
listas y tus canciones nunca cambian; lo único que se escribe sobre algo tuyo es añadir canciones
al final de una lista y añadir esa lista a una canción.

Las apps nativas siguen las mismas reglas: los vectores de oro (`shareCases`, `shareRead`,
`sharePrints`, `listKeys` en `test-vectors/vectors.json`, generados por
`scripts/native-vectors.mjs`) dicen exactamente qué tiene que salir.
