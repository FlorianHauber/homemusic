# homemusic

A music, video and AI-assistant app for a self-hosted home server, built with Flutter
for Android, iPhone, Linux and the web.

- Music from [Navidrome](https://www.navidrome.org): library, playlists (create, rename,
  reorder, delete), favorites, radio, lyrics, ReplayGain, equalizer, crossfade, sleep timer.
- Offline: keep albums and playlists on the phone, plus a smart cache of what you play.
- Connect: see your other devices, control them, move playback between them.
- Downloads on the server: search torrent sites (qBittorrent search plugins) for albums,
  movies and shows. Albums land in the library and, if you pick one, in a playlist.
- Spotify and YouTube playlists the server keeps in sync.
- Videos with subtitles and resume.
- Accounts: everyone can change their password; admins add and edit accounts.
- Homie, the server's AI assistant (chat, voice, WhatsApp, reminders), for the owner.
- Share links for songs, albums and playlists.

The server side (Navidrome, the homemusic API, Caddy, Cloudflare Tunnel) runs in Docker on
the home server. The app talks to one address, `https://hauber.beer` by default; any other
server address works on the login screen.

## Same features everywhere

Rule for every change: a feature ships on Android, iPhone, Linux and the web player in the
same release. One Flutter codebase builds all four, so a feature is only left out where the
platform itself cannot do it. Those cases are listed here; keep the list current.

| Feature | Android | iPhone | Linux | Web |
|---|---|---|---|---|
| Music, playlists, search, radio, lyrics, Connect, videos, torrents, accounts, Homie | yes | yes | yes | yes |
| Offline songs and videos | yes | yes | yes | no: a browser tab has no file storage |
| Equalizer, loudness boost | yes | no | no | no: only Android's audio effects API offers them |
| "Keep music playing" (battery) | yes | n/a | n/a | n/a: Android power saving only |
| Update from inside the app | yes | no: AltStore/Sideloadly refresh it | yes | always the newest version |
| Share a link or file into the app | yes | no: needs an iOS share extension | no | no |
| Homie camera button | yes | yes | no camera API | no camera API |

## Install

| Device | How |
|---|---|
| Android | Download [homemusic.apk](https://github.com/FlorianHauber/homemusic/releases/latest/download/homemusic.apk) on the phone and open it. Updates come from inside the app. |
| Linux (x86_64) | `curl -fsSL https://raw.githubusercontent.com/FlorianHauber/homemusic/main/install.sh \| bash`. It installs missing system libraries itself (GTK 3, libmpv 2, OpenGL ES, fonts) with apt, pacman, dnf, zypper or xbps. Systems too old for the native app (Ubuntu 22.04, Mint 21) get the web player as an app window. |
| iPhone | Get `homemusic.ipa` from the [latest release](https://github.com/FlorianHauber/homemusic/releases/latest) and install it with [AltStore](https://altstore.io) or [Sideloadly](https://sideloadly.io) (both sign it with your free Apple ID). |
| Browser | Open `https://hauber.beer/player/` |

Android over USB: `scripts/install-android.sh` (needs `adb`).
Remove the Linux app: `curl -fsSL https://raw.githubusercontent.com/FlorianHauber/homemusic/main/install.sh | bash -s remove`.

The iPhone build is unsigned. A free Apple ID signs apps for 7 days, so AltStore or
Sideloadly refresh it once a week (AltStore does it on its own while the phone is on Wi-Fi
with the computer). A paid Apple developer account removes that limit.

## Code

- `lib/core/` server API client, settings, offline downloads, Connect, lyrics, updater
- `lib/audio/player.dart` queue, shuffle and repeat, ReplayGain, fades, EQ, sleep timer
- `lib/ui/` screens, `lib/ui/get.dart` torrent search, `lib/ui/accounts.dart` accounts
- `lib/homie/` Homie chat and settings
- `third_party/media_kit` media_kit 1.2.6 with mpv's Lua scripts turned off: they crash the Linux app
- `packaging/linux/` installer and icon inside the Linux tarball
- `.github/workflows/ios.yml` builds the iPhone app on GitHub's macOS machines for each `v*` tag

## Build

Flutter 3.50, Android SDK, JDK 21. Android release builds need the signing key in
`android/keystore/` and `android/key.properties` (not in this repository; without them
the APK is signed with the debug key and can't update an installed app).

```sh
flutter pub get
flutter build apk --release      # Android
flutter build linux --release    # Linux
flutter build web --release --base-href /player/
./build.sh all release           # build, publish to the home server, GitHub release
```

Bump `version:` in `pubspec.yaml` first; the number after `+` decides which installs see an update.
