# kham's lil world

A personal, offline music app for iPhone 13: floating songs, an AI DJ, lyrics, chords, a DJ deck and your own Wrapped.

## What it does

- Floating home screen, spinning records, lyrics, guitar chords, karaoke, DJ deck, smooth mixing and an AI DJ with five voices
- The DJ deck bends songs on the beat: warps, scratching by hand, loops, 12 effects, drum beats, and blending in a second song by hand
- Your own silent video plays behind the song screen (add `KhamsLilWorld/clip.mp4` on your own computer, git ignores it), with a view that shows only the video
- Lyrics for every song are looked up by themselves when there's internet. Only titles and artists are sent
- Library with playlists, liked songs, artists, search, queue, shuffle, repeat and a sleep timer
- Every listen is saved for your own Wrapped, any day of the year
- Songs get tidied when they come in: "Artist - Title (Official Audio)" becomes a proper name, and bars around the cover are cut off
- **Look after my songs** (the wand in the library): fetches lyrics and genres on Wi-Fi, and saves or brings back a backup of your history

## Getting songs on from your PC (no extra software)

1. Plug your iPhone into the PC.
2. Open the **Apple Devices** app (free from the Microsoft Store).
3. Click your iPhone, then **Files**.
4. Drag songs onto **kham's lil world**.
5. Open the app. The songs appear on their own.

## Building it for free (no Mac needed)

The code is built by GitHub's free Mac machines:

1. Push this folder to a GitHub repository.
2. GitHub Actions runs `.github/workflows/build.yml` and produces **KhamsLilWorld.ipa**
   (repo → Actions → latest run → Artifacts).
3. Install the .ipa with **SideStore** (on the iPhone) or **AltStore** (AltServer on Windows), signed with your free Apple ID.
   Free Apple IDs need a refresh every 7 days, which SideStore/AltStore do for you.

## Project layout

```
project.yml                 XcodeGen recipe (GitHub turns it into an Xcode project)
KhamsLilWorld/
  App/                      App entry
  Models/                   Song and PlayEvent (SwiftData)
  Library/                  Importing and tidying songs, lyrics, lookups, backup
  DJ/                       AI DJ, and the deck: Tape (sound maths), DeckTools (what the buttons do)
  Audio/                    Player engine (AVAudioEngine), lock screen, boost
  Views/                    Home, mini player, Now Playing, Library, theme
  Support/                  Folders and the debug log
```

## Debug log

The app writes `kham-log.txt`. In Apple Devices → Files → kham's lil world, drag it to your PC to send it over.
