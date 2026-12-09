# Notas para App Review — Dotrino Cancionero (iOS)

Texto del campo **Notes** de «App Review Information» en App Store Connect (app `6843470942`).
Responde de antemano a la *Guideline 2.1 — Information Needed* (regla: `tiendas-reglas` en la
memoria). El vídeo va en «Attachment»; sale de `ios/SongbookUITests/ReviewRecordingUITests.swift`.
Decisión del dueño (2026-12-06): en «Content Rights» se marca que la app **no** contiene, muestra ni
accede a contenido de terceros; la búsqueda la hace el iPhone del usuario.

```
1. SCREEN RECORDING
Attached. It was captured on a physical iPhone 11 running the app in English. It starts at the
loading screen and shows: the library with one sample song; the profile menu in the top bar (the
Dotrino profiles stored on the phone; no account, email or password); "New": a song typed with its
chords above the lyrics and saved; the song opened (key up and down, a chord shown large, guitar,
ukulele and cuatro diagrams, text size, auto-scroll); "Search the web": a list of results, nothing
imported; the song deleted.

2. PURPOSE AND AUDIENCE
Dotrino Songbook keeps the user's own songs with the chords above the lyrics, for people who play
guitar, ukulele or cuatro: their songs in one place, in the key they sing them, with the chord shapes
at hand and the song scrolling by itself. Part of Dotrino, open-source (MIT) apps built around the
privacy of the user's data.

3. HOW TO ACCESS THE MAIN FEATURES
No sign-in is needed. "New" adds a song (type or paste it). Tap a song to open it: key buttons,
chord diagrams, play button to scroll. Lists: the list chips above the library filter by list; the
star marks favourites. The tick boxes select several songs to share, delete or add to a list.
Microphone, only on the phone and never recorded or sent: "Tuner" in a song, and "Auto", which
starts scrolling when it hears the song's first chords.
Share nearby: "Share" sends songs to someone who has "Receive" open next to you, over Bluetooth or the
same Wi-Fi, or by scanning their QR code with the camera. Nothing goes through a store or account.
The button with two speech bubbles in the top bar opens "Share and feedback": our Discord, report a
bug, share the app.

4. EXTERNAL SERVICES
- proxy.dotrino.com, our own open-source relay, only to link the phone to the user's own Dotrino
  vault (encrypted backup) or to send shared songs when the two phones are not on the same network.
  End-to-end encrypted: the relay cannot read it.
- Song search: the iPhone itself asks cifraclub.com, ultimate-guitar.com and lacuerda.net, the same
  way a browser would, and shows the song so the user can check it before saving it. If a site
  refuses, the app loads that one page with everything else blocked and shows only the song's title
  and text (no site menus, offers, ads or links).
No third-party analytics, advertising, payment or AI services. No tracking.

5. PAYMENTS
None. No in-app purchases, no subscriptions, no donations, and no links to any. The app only opens
our own profile pages, which show no payment options inside the app.

6. REGIONAL DIFFERENCES
None. Same in every region, in Spanish and English.

7. REGULATED INDUSTRY / THIRD-PARTY MATERIAL
Not applicable. The app ships no songs: the library starts empty and holds only what the user adds.
All code is our own (MIT).
```

## Respuesta a App Review (rechazo 2.5.19 de 0.1.13, 2026-12-09)

Va en «Reply to App Review» de la entrega, al reenviar con 0.1.25 (13):

```
Thank you for the review. The payment option you found came from one of our web pages (the user
profile) shown inside the app: it displayed a donation link. We have removed it:
- The app no longer contains any donation, payment or subscription option, link or text. The top bar
  button is now "Share and feedback" (Discord, report a bug, share).
- The in-app web view only opens our own profile pages, which show no payment options inside the
  app; any other page is blocked.
- Song pages from third-party sites now show only the song's title and text, with everything else
  blocked.
Build 0.1.25 (13) includes these changes and the features listed in the notes. There are no hidden
or undocumented features: everything is described in the review notes.
```
