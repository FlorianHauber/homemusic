# homemusic app (v2)

Flutter app for the homeserver: music (Navidrome), offline songs, Connect
(control and move playback between devices), videos, torrents, synced
Spotify/YouTube playlists and Homie (the AI assistant).

Rewritten from scratch in December 2026: the 1.x source was lost. Version 2
talks to one address, `https://hauber.beer`, so no Tailscale is needed.

## How the server is reached

Cloudflare Tunnel → `cloudflared` on the homeserver → Caddy on `127.0.0.1:4540`
(`~/music/web/Caddyfile`):

| Path | Goes to |
|---|---|
| `/rest/*`, `/share/*` | Navidrome :4533 (Subsonic API, public share pages) |
| `/api/*` | homemusic API :4534 (`~/music/api/api.py`) |
| `/homie/*` | Homie :4535, after `api.py /api/auth/homie` checks the login (owner only) |
| `/dl/*` | `~/music/apk` (APK, Linux tarball, version files) |
| `/player/` | this app's web build |
| `/` | landing page `~/music/web/site/index.html` |

A server URL with port 4533 (e.g. `http://homeserver:4533`) still works: the
app then uses ports 4534/4535 directly (LAN / Tailscale).

## Layout

- `lib/core/` API client, settings, offline downloads, Connect, lyrics, updater
- `lib/audio/player.dart` queue, shuffle/repeat, ReplayGain, fades, EQ, sleep timer
- `lib/ui/` screens; `lib/homie/` chat and Homie settings
- `android/app/src/main/kotlin/.../MainActivity.kt` share intents, magnet links, shortcuts
- `third_party/media_kit` media_kit 1.2.6 with mpv Lua scripts off (they crash the Linux app)
- `packaging/linux/` installer and icon for the Linux tarball

## Signing

`android/keystore/homemusic.jks` + `android/key.properties`. Every update must
be signed with this key, or Android refuses to install it over the old app.
Copies live on the laptop (`~/homemusic-app`) and on the server (`~/music/app`).

## Building (on the laptop)

Toolchain: Flutter in `~/flutter`, Android SDK in `~/Android/Sdk`, JDK 21.

1. Bump `version:` in `pubspec.yaml` (e.g. `2.0.1+21`).
2. `./build.sh` (or `./build.sh apk`). It builds, uploads to the server and
   syncs this folder to `homeserver:~/music/app`. Installed apps see the
   update in Settings.

If Gradle fails with "Temporary failure in name resolution": the laptop's DNS
(Tailscale MagicDNS) does not resolve `repo.maven.apache.org`. Turn Tailscale
off on the laptop or add the host to `/etc/hosts` for the build.
