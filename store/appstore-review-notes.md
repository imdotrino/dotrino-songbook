# Notas para App Review — Dotrino Cancionero (iOS)

Texto del campo **Notes** de «App Review Information» en App Store Connect (app `6843470942`).
Responde de antemano a la *Guideline 2.1 — Information Needed* (regla: `tiendas-reglas` en la
memoria). El vídeo va en «Attachment»; sale de `ios/SongbookUITests/ReviewRecordingUITests.swift`.
Decisión del dueño (2026-12-06): en «Content Rights» se marca que la app **no** contiene, muestra ni
accede a contenido de terceros; la búsqueda la hace el iPhone del usuario.

```
1. SCREEN RECORDING
Attached. It was captured on a physical iPhone 11 (iOS 27.2.1) running version 0.1.13 of the app,
in English. It starts at the app's loading screen and shows, in this order:
- The library, with one sample song.
- The profile menu in the top bar (the Dotrino profiles stored on the phone; no account, email or
  password).
- "New": a song is typed with its chords above the lyrics and saved.
- The song opened: key up and down, a chord shown large, the guitar, ukulele and cuatro diagrams,
  bigger and smaller text, and auto-scroll.
- "Search the web": a search shows a list of results. Nothing is imported.
- The song is deleted ("Yes, delete").
The app has no in-app purchases and no paid content.

2. PURPOSE AND AUDIENCE
Dotrino Songbook keeps the user's own songs with the chords above the lyrics. It is for people who
play guitar, ukulele or cuatro. It solves a common problem: having your songs in one place, in the
key you sing them, with the chord shapes at hand, and the song scrolling by itself while you play.
It is part of Dotrino, a set of open-source (MIT) apps built around the privacy of the user's data.

3. HOW TO ACCESS THE MAIN FEATURES
No sign-in is needed. Open the app and tap "New" to add a song: type or paste any song with chords
above the lyrics and tap Save. Tap a song to open it: the key buttons transpose it, the chord strip shows the
diagrams (tap the instrument to switch), the play button scrolls the song by itself.
The app uses the Dotrino profile already on the phone (a key pair created on the device, no email or
password). If there is none, the profile button in the top bar creates one; it asks for a name only.

4. EXTERNAL SERVICES
- proxy.dotrino.com, our own open-source message relay, only when the user links the phone to their
  own Dotrino vault to keep a backup. The backup is end-to-end encrypted; the relay cannot read it.
- Song search: when the user searches, the iPhone itself asks cifraclub.com, ultimate-guitar.com and
  lacuerda.net for the results, the same way a browser would, and shows the song the user picks so
  they can check it before saving it in their own library. Nothing goes through our servers, and the
  app does not host, list or promote any song.
No third-party analytics, advertising, payment or AI services. No tracking.

5. REGIONAL DIFFERENCES
None. The app works the same in every region, in Spanish and English.

6. REGULATED INDUSTRY / THIRD-PARTY MATERIAL
Not applicable. The app is not in a regulated industry. The app ships no songs: the library starts
empty and holds only what the user adds. All code is our own and published under the MIT license.
```
