# Harmony

A local music player for the Linux desktop (developed on Fedora KDE, Wayland). The app is in `kde/`: a Qt Quick (QML)
interface over a Rust core, joined by cxx-qt. Up to v1.2.0 it was a Flutter app; that code exists only in the git
history. User-facing docs: `README.md` (features, install) and `kde/README.md` (build, layout, measurements).

## Layout

```
kde/src/core/   pure Rust, no Qt: library and tags (lofty), queue, player (libmpv, two players for crossfade),
                lyrics and their matching, Material colors, D-Bus (MPRIS, accent portal, inhibit), ListenBrainz (listens, stats, details), Last.fm (scrobbles only), the local scrobble log
kde/src/app.rs  App: the whole app state and behavior, still without Qt (kde/src/app/: charts, report)
kde/src/bridge.rs  the Backend QML singleton and the list models; sync() copies App's state into Qt properties
kde/qml/        Theme (colors, type, motion, settings), Nav (pages, history, clocks), Main (the window), pages,
                np/ (Now playing), panels/, components/
kde/shaders/    GLSL fragment shaders and their compiled .qsb files (both committed)
scripts/, kde/scripts/  icon and test-music generators, install, RPM build, GPU measuring
```

## Build and test

- Full build needs Qt 6.4+ and libmpv: `cd kde && cargo build --release` (see `kde/README.md`). Without Qt the
  build script fails before compiling anything.
- `kde/src/core` and `kde/src/app*` do not depend on Qt. To test or lint them where Qt is missing, put them in a
  scratch crate (`lib.rs` with `pub mod core; pub mod app;`, the dependencies from `kde/Cargo.toml` minus cxx*) and
  run `cargo test` / `cargo clippy --all-targets`. Linking the tests needs libmpv.
- For editor support (qmlls), create an untracked `kde/.qmlls.ini` with `[General]`,
  `buildDir="<your checkout>/kde/target/cxxqt/qml_modules"` and `no-cmake-calls=true`; it is ignored because the path
  is absolute.
- QML has no tests. Check UI changes by running the app (`--size WxH` sets the window size) or, for a single
  component, by rendering it under Xvfb with Mesa (the software scene graph backend cannot run shaders).
- After editing a shader, recompile it with Qt's `qsb` exactly as `kde/build.rs` does (including `--qsbversion 64`,
  so Qt 6.4 can still read it) and commit the `.qsb` with the source.

## Conventions

- Comments are full sentences in plain prose that say why, not what. `///` documents a field or function. American
  spelling, English only.
- Commit subjects start with the area (`kde: ...`, `READMEs: ...`) and describe the behavior in lowercase prose.
- `~/.local/share/harmony` (`library.json`, `config.json`, caches) keeps the Flutter app's format: never rename or
  drop a stored key without reading the old one too.
- Settings live in `config.json`. QML reads them with `Theme.get(key, default)` and writes them with
  `Theme.set(key, value)`. Every write re-sends the settings to QML, so group values written together into one key.
  The saved queue (`queue`), the backlogs (`listenbrainz.queue`, `lastfm.queue`) and the credentials (`listenbrainz.token`, `lastfm.secret`, `lastfm.session`) are kept out of the copy QML sees.
- `library.json` and `config.json` are written on the saver thread (`App::write_library`, `App::write_config`);
  `App::flush` drains it before the final synchronous writes on quit.
- Don't add QML properties named after `Item`'s own (for example `top`): Qt 6.12 marks some of them final and the
  component then fails to load.

## Performance rules

The point of the Qt port was drawing cost, so keep the window idle unless something on screen moves:

- Nothing animates unless it is visible and the window is in use (on screen and not minimized:
  `Backend.windowActive`). Continuous motion goes through `Nav`'s shared clocks, which only run while something uses
  them: the 24 fps slow clock (the frosty background steps at 12 fps on it) and the per-frame clock (the seek wave).
- Work that touches every track (sorting, search) is cached against `Library::rev`.
- Disk, network and image work run off the UI thread: the worker pool, the saver thread, or a spawned thread
  that posts its result back with `post`.
- mpv position reports are thinned to one a second; between reports the UI moves on its own clock.
- Keep `Backend.sync()` cheap: it runs after every backend call.
