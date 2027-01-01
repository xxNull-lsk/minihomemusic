# AGENTS.md

This file provides guidance to acecode (https://github.com/tmoonlight/acecode) when working with code in this repository.

## Project layout

MiniHomeMusic (小家音乐台) is a single-binary personal music server: a Go standard-library backend plus a React 19 / TypeScript / Vite frontend embedded via `go:embed`. The Go module and web app live in `minihomemusic/`; the repo root holds `package.sh` and `VERSION`.

- `minihomemusic/main.go` — CLI flags/env, logger/ring buffer, HTTP server lifecycle.
- `minihomemusic/internal/` — backend packages (`config`, `model`, `library`, `online`, `plugins`, `xiaomi`, `player`, `server`, `applog`).
- `minihomemusic/web/` — frontend (`src/`, `dist/`, `embed.go`).
- `client/` — Flutter Android/desktop client (`lib/`, `test/`, platform projects, `build.sh`); supports both remote-server mode and **local standalone mode** where the existing Go server is embedded in-process as a c-shared library (`client/scripts/build_go_core.sh`, FFI bridge `lib/services/local_core.dart`, local account/data under `local_core/`); local LRU audio cache with Range resume under `lib/services/audio_cache.dart`, plus the standalone system-admin sub-feature under `lib/screens/admin/` and `lib/state/admin_*.dart`.
- `archive/xiaomusic-python/` — ignored reference copy of the original Python xiaomusic; not built.

Runtime data lives next to the config file (default `conf/`): `setting.json` (mode 0600), `.mi.token` (Xiaomi token, compatible with xiaomusic), `favorites.json`, and `plugins/` (MusicFree scripts + metadata).

## Commands

Run from `minihomemusic/` unless noted.

```bash
make build        # npm ci + vite build, then go build with embedded web/dist -> bin/minihomemusic
make build-go     # Go-only build reusing existing web/dist (no Node needed)
make web          # rebuild frontend only (runs tsc --noEmit + vite build)
make dev-backend  # go run . -listen 127.0.0.1 -port 8090
make test         # go test ./...
make test-race    # go test -race ./...
make vet          # go vet ./...

# Frontend hot reload (separate terminal; Vite on :5173 proxies /api to :8090)
cd web && npm install && npm run dev
```

Single Go test / package:

```bash
cd minihomemusic
go test ./internal/player -run TestName -v
go test -race ./internal/server
```

Flutter client (from `client/`, requires Flutter 3.35+):

```bash
flutter analyze
flutter test
./build.sh linux        # or android / all; artifacts go to repo-root dist/v<version>/ with versioned names
```

`client/build.sh` reads the repo-root `VERSION` by default (or accepts `--version X.Y.Z` / `CLIENT_VERSION`), injects it via Flutter `--build-name`/`--build-number` and `--dart-define=CLIENT_VERSION`, and also writes `SHA256SUMS` in the version directory. The Linux client tarball includes `client/linux/install.sh` and `app_icon.png`; `install.sh` installs to `~/.local/opt/minihomemusic-client` for normal users or `/opt/minihomemusic-client` for root, creates menu/desktop `.desktop` entries, and writes `uninstall.sh` into the install directory.

Run a built binary:

```bash
./bin/minihomemusic -config ./conf/setting.json
# flags: -config -listen -port -version (music directory comes from setting.json / settings API); env MINIHOMEMUSIC_* (legacy MIMUSIC_* still read)
```

Packaging (from repo root): `./package.sh` (or `make package`) builds the frontend once and cross-compiles all supported platforms by default (Linux amd64/arm64/armv7, macOS amd64/arm64, Windows amd64/arm64) into release archives under `dist/v<version>/`, per-version `SHA256SUMS`/`update.md`, and root-level `dist/updates.json` (asset entries carry relative `url` paths) and `dist/update.md`. The client build outputs into the same `dist/v<version>/` directory. Pass targets such as `./package.sh linux/arm64 windows/amd64`, `TARGETS=...`, `host`, or `GOOS/GOARCH` to build a subset. It also increments the last number in root `VERSION` on success — be aware of this side effect — and syncs `client/pubspec.yaml` and `client/lib/app_info.dart` to the new version. Build version is injected via `-X main.version=$(VERSION)`.

Build tooling expectations: Go 1.24+ and Node.js 20+. There is no frontend test runner or linter configured; `npm run build` performs the TypeScript check (`tsc --noEmit`) and Vite build.

## Architecture

### Request flow and state ownership

`internal/runtime` owns shared config loading, listener startup, background tasks and graceful shutdown; used by both `main.go` and the embedded core (`internal/localcore` + `cmd/mhmcore`, c-shared C ABI). `server.NewWithOptions` disables the updater in local mode so the embedded core can never replace the Flutter app.
`internal/server` wires all dependencies in `server.New()` and owns the HTTP routes, SSE broker, background library scan, startup device refresh, and the 2-second voice-command polling loop. The server holds a single mutable set of services (`lib`, `online`); `applyConfigChange()` hot-swaps them when settings change (music path/excludes rebuild the library and rescan; proxy rebuilds the online client and plugin HTTP client; credential changes update Xiaomi; hostname/device/fade update the player and Xiaomi client). Protect/update these through the existing server helpers rather than capturing stale pointers in handlers.

The player (`internal/player`) is the server-side source of truth for queue, index, mode, target (`browser`/`speaker`), volume, position, and `play_token`. Every state change is pushed via `SetOnUpdate` → SSE `player` event. For speaker playback, the player pushes an absolute stream URL to the speaker and uses a duration timer to advance tracks; for browser playback, the frontend `<audio>` element reacts to SSE/browser state using `play_token` to detect new plays. The browser gets relative `stream_url` values; the speaker gets `baseURL + stream_url`, so `hostname` must be a LAN-reachable address (empty hostname falls back to the browser request host).

Frontend `web/src/App.tsx` is the central state container: it bootstraps from `/api/bootstrap`, subscribes to SSE events (`player`, `devices`, `library`), drives browser audio playback and local volume fade, and gates the UI behind `Onboarding` until Xiaomi login is verified (with a session-only skip). Components under `web/src/components/` are views of this state; API calls and TypeScript DTOs live in `web/src/api.ts` and `web/src/types.ts`, mirroring the Go JSON DTOs (snake_case). When changing an API shape, update both sides.

### Music model and sources

`internal/model.Track` is the unified local/online/plugin media item. `Path` is local-only and never serialized (`json:"-"`). Client-supplied tracks are validated/sanitized by handlers (`sanitizeTrack`, `sanitizePluginTrack`) before entering queues or favorites, so untrusted URLs/paths cannot be injected into stream URLs or disk writes.

- `internal/library` scans `music_path` recursively (supported audio extensions; honors `exclude_dirs`), reads tags/cover/lyrics, parses duration with an internal parser, treats top-level folders as playlists, maintains recent/favorites (persisted to `favorites.json`), and calls `onChange` → SSE `library`.
- `internal/online` implements built-in NetEase search, media resolution cache, Range-capable stream proxying, and downloads (`DownloadTrack`). Proxy settings apply at client construction.
- `internal/plugins` installs and runs MusicFree CommonJS plugins in an isolated `goja` VM (`runner.go` + JS module compatibility shims in `modules.go`), persists scripts/metadata under `plugins/`, supports ordering/enable/variables, searches across enabled plugins, and returns proxied media (`/api/stream/plugin`) with plugin headers/User-Agent handled server-side. Plugin items are retained on the track (`PluginItem`) so `getMediaSource` can be called later. Multi-source search in `server/handlers_plugins.go` combines built-in and plugin results.

Audio is always served by this binary: `/api/stream/local`, `/api/stream/online`, `/api/stream/plugin` (all support Range). This is why downloaded or plugin stream URLs use local relative paths for the browser and absolute `hostname` URLs for the speaker.

### Xiaomi and voice control

`internal/xiaomi` handles account/password, MiHome QR, and cookie login; token persistence in `.mi.token`; `serviceToken`/MiNA requests; device discovery; ubus playback controls; and conversation polling. Some speaker models need special handling (e.g. `player_play_music` and `media=common` on OH2/OH2P). Secondary verification (`VerifyError`, e.g. `securityStatus=16`) must surface as an actionable QR/cookie-login hint, not a generic failure. All Xiaomi/auth logs are redacted via the app logger/ring buffer; never log passwords, cookies, tokens, signatures, QR URLs, or notification links.

`server/voice.go` parses and executes Chinese voice commands. The polling loop and `POST /api/voice/command` share `handleVoiceQuery`. On a local-library miss, voice playback searches built-in + plugin sources, downloads the best playable candidate into `<music_path>/自动下载/`, rescans, and plays it; repeated requests should hit the local file. Voice playback commands target the selected speaker.

### Frontend/backend embedding and config

`web/embed.go` embeds `web/dist`; Go-only builds (`make build-go`) require `web/dist` to exist and be up to date, so after frontend changes run `make web` or `make build`. Static serving falls back to `index.html` for non-API paths; `/api/*` 404s never fall back to HTML.

`internal/config.Store` serializes config access and writes `setting.json` atomically at 0600. It reads legacy xiaomusic fields (`mi_did`, comma-separated exclude dirs, old env vars) for migration. Password and cookie are write-only through the API (GET returns masked/empty values). `CSVList` accepts both JSON arrays and legacy comma-separated strings.

## Testing notes

Tests are standard `go test` and generally use `t.TempDir()` for config/music state. Server tests construct a `Server`, replace `lib`/`online` via test hooks (`setLibrary`, `setOnline`) with fakes, and exercise handlers over `httptest`. Avoid real network/Xiaomi calls in tests; fakes define the interfaces. Player tests use a fake speaker, including the optional fade interface. SSE has dedicated broker tests and event tests in `internal/server`.
