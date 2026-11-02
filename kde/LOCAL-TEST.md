# Local test of the Qt port on real hardware

Tested on 2026-10-25 on the developer's laptop, on branch `claude/gallant-einstein-qwngly`, with a copy of the real
library (937 tracks, 634 albums, 540 artists) in `~/harmony-qt-test`. The real data folder was never opened by either app.

## Environment

| | |
|---|---|
| OS | Fedora 44, kernel 7.2.11 |
| Desktop | KDE Plasma 6.7.5, Wayland, KWin 6.7.5 |
| Display | 2256×1504 at 150% (1504×1003 logical) |
| GPU | AMD Radeon 780M (Phoenix1, iGPU), Mesa 26.2.5 radeonsi |
| Qt | 6.11.2 |
| Rust | 1.99.0 |
| mpv | 0.41.0 |
| Flutter | 3.47.8 (Dart 3.13.7); the installed Harmony 1.2.0 RPM for the first checks |

## Build

Builds with no code changes on Qt 6.11 and Rust 1.99, after `build.rs` learned Fedora's `qsb` path. The five unit tests pass.
Fedora package names differ from the README: `mpv-devel` (not `mpv-libs-devel`), plus `qt6-qtbase-private-devel`.
On Fedora, Qt sends app messages to the journal when stderr is not a terminal; `QT_FORCE_STDERR_LOGGING=1` puts them in
the log.

The `.qsb` files rebuilt by Qt 6.11's `qsb` are not committed: they are the fallback for machines without `qsb`, and Qt 6.4
may not read the newer format.

## GPU measurement

### How it was measured

`kde/scripts/gpu-sample.sh` samples for 30 s, every 0.5 s. Each scenario ran twice. The columns:

- **App GPU** is the app's own time on the GPU's gfx engine, from `drm-engine-gfx` in `/proc/<pid>/fdinfo`, in % of the
  engine. This is the number to compare. It counts only the app's own rendering.
- **App CPU** is all of the app's threads, in % of one core.
- **GPU busy** is amdgpu's whole-GPU `gpu_busy_percent`. It is listed only as a caveat: the desktop was in use
  during the runs, and its noise (2–15 points) is larger than the differences between the apps.

The desktop was in use, so every run took place in a **hidden desktop** (`kde/scripts/hidden-session.sh`). That is a
virtual KWin that renders on the real GPU and shows nothing, with a 60 Hz frame rate (checked: frames 16–17 ms apart),
at 1920×1080 and scale 1. Other conditions:

- **Same song in every run:** Fall Out Boy, "My Songs Know What You Did In The Dark", which has a cover and synced
  lyrics. Each app started at 1:00 on repeat one, with the volume at 0.
- **Data:** the same data folder for all apps.
- **Builds:** Qt port release build; Flutter release build of this branch (`flutter build linux --release`, which
  includes `32d3be8`).
- **Qt:** native Wayland. A small QML driver (`HARMONY_QML`) switched pages and play state. It polls a control file
  twice a second and draws nothing.
- **Flutter:** X11 through the hidden desktop's Xwayland. `xdotool` pressed L and Esc (`key --window`; XTEST keys do not
  reach it) and minimized the window. Play and pause went over MPRIS. Rendering under X11 costs the compositor an extra
  copy, not the app, so the app GPU column is comparable. Still, Qt and Flutter did not run through the same window
  system.
- **Focus:** Harmony's window was focused in A–D. In E, a static window was opened on top and took focus, with Now
  playing open in Harmony. In F, Harmony was minimized while playing.
- **Not measured:** KWin's own GPU time needs root (KWin holds CAP_SYS_NICE, so its fdinfo is unreadable). The
  compositing cost of each app frame is therefore missing.

### Results

App GPU in % of the gfx engine, and app CPU in % of one core. Each cell is the mean of two 30 s runs.

| Scenario | Qt port | Flutter, Impeller | Flutter, Skia |
|---|---|---|---|
| A. Library, playing | **0.94** GPU · 7.6 CPU | 4.48 · 15.2 | 3.89 · 13.5 |
| B. Now playing, playing | **1.5–1.8** GPU · 4.7–7.6 CPU ¹ | 5.54 · 14.3 | 5.03 · 14.7 |
| C. Now playing, paused | **0.84** · 2.5 | 2.40 · 5.8 | 1.92 · 5.0 |
| D. Library, paused | 0.00 · 0.1 | 0.00 · 0.0 | 0.00 · 0.0 |
| E. Playing, another window focused | 0.03 · 2.0 | 0.30 · 2.1 | 0.27 · 2.1 |
| F. Playing, minimized | 0.00 · 1.8 | 0.00 · 1.3 | 0.00 · 1.2 |

¹ The four steady Qt B samples were 1.80, 1.50, 1.53 and (in a trial run) 1.92. One more sample was 5.95. It is not a
track-change cost: measured second by second, a track change costs one second at about 2% and then nothing extra. It
is most likely the GPU clock (see Noise).

- **Noise.** The app GPU column is steady: the two runs differ by 0.01–0.8 points, about ±10% at most. Whole-GPU busy
  was 3–10% with no app open, both before and after (desktop only: 6.2 and 10.7; hidden desktop: 8.3, 3.3, 8.4 and
  10.6). It moved with the use of the desktop, not with the app.
- **GPU clock.** The 780M picks its own clock (800, 1100 or 2700 MHz), and an app's engine time for the same frames
  is up to about 3× higher at the lowest step. These runs didn't record the clock (`gpu-sample.sh` does now), so
  single samples can be off by that much. Steady Qt B measured 0.8–0.9% in a later trace and 1.5–1.9% in the
  benchmark. The ratios between apps held across runs. For exact numbers, fix the clock first (as root:
  `echo high > /sys/class/drm/card1/device/power_dpm_force_performance_level`, and `auto` afterwards).
- **Baseline drift.** The hidden-desktop baseline at the end (8.4, 10.6) was a little higher than at the start (8.3,
  3.3). That fits the desktop being in use and doesn't affect the per-app numbers.

### Reading the numbers

- **Ratio.** In every scenario that draws, the Qt port uses **about 3–5× less GPU** and **about half the CPU**: A is
  4.8× less than Impeller, B 3.3×, C 2.9×.
- **Absolute cost.** Even the worst case, Flutter in Now playing with Impeller, keeps the gfx engine busy only 5.5% of
  the time at 1920×1080. The current Flutter build already stops drawing when paused in the library, when unfocused
  and when minimized (D, E, F), which is where the earlier GPU complaints came from.
- **Skia vs Impeller.** On this GPU, Skia saves only 10–20% (A 3.89 vs 4.48, B 5.03 vs 5.54, C 1.92 vs 2.40). On
  llvmpipe the gap was far larger.
- **Paused in Now playing.** Here both apps keep animating the frosty background at 12 fps by design, so C is not zero
  for either.

### Did the llvmpipe results hold?

The ordering held, and on the real GPU the Qt port's lead is larger than llvmpipe suggested in Now playing:

| | llvmpipe (README) Qt vs Impeller / Skia | Radeon 780M Qt vs Impeller / Skia |
|---|---|---|
| A | 3.5× / 2.7× less | 4.8× / 4.1× less |
| B | 2.2× / 1.35× less | 3.3× / 3.0× less |

llvmpipe exaggerated how much Skia helps: it is fill-bound, and that is where Skia's cached pictures pay off.

## Functional checks

Checked in the hidden desktop (screenshots), offscreen with QML drivers, or over D-Bus. Nothing was shown on the
desktop.

| Check | Result |
|---|---|
| Startup log on Qt 6.11 | One warning at first (fixed); clean on every page, panel and dialog after that |
| Pages: Tracks, Albums, Artists, Genres, Recently added/played, Most played, album, artist, search, Settings | All render correctly after the fixes below; history back/forward works |
| Now playing: frosty and gradient backgrounds, Lyrics / Queue, links, format line | Renders; synced lyrics put the current line a third of the way down |
| Light and dark theme | Both render |
| MPRIS (`playerctl`): metadata, play, pause, play-pause, next, previous, position | All work. It registers as `harmony.instance<PID>`; Flutter uses the fixed name `harmony`, so a second Flutter instance gets no MPRIS at all |
| Sleep inhibit | Works: Plasma gets AddInhibition on play and ReleaseInhibition on pause. Plasma lists it with an empty app name (no `.desktop` file) |
| Persistence | `config.json` and `library.json` stay valid; the queue (937 tracks, index), position and settings are saved on quit and restored on start |
| Shared data with Flutter | Round trip through both apps: same 937 tracks in the same order; config identical; library identical apart from key order |
| Adding a music folder and scanning | Works (scratch folder, 2 tracks) |
| Tag editor (on copies, in a scratch data folder) | Single-track edit (title, artist, track, disc, genre, year), album edit (album, album artist, new cover) and removing the cover: all written correctly, checked with `exiftool`; the new cover is byte-identical |
| Keyboard shortcuts | Same set as Flutter (Space, ←/→, Shift+←/→, ↑/↓, M, S, R, L, Q, B, / and Ctrl+F, Ctrl+←/→, Esc) |

Not checked: anything that needs listening or the real desktop. That covers:

- Crossfade, speed, pitch, boost, ReplayGain and exclusive audio, by ear.
- The Plasma accent following System Settings.
- Media keys and the system-tray media widget, though they use MPRIS, which works.
- Selection with Ctrl/Shift-click and drag-to-reorder in the queue, which need real pointer input.
- The folder dialogs.

## Fixes made

| Commit | Fix |
|---|---|
| `c67402b` | build.rs finds `qsb` in Fedora's `/usr/lib64/qt6/bin` (the shaders were never recompiled on Fedora) |
| `928b70b` | `FrostyBackground`'s `palette` flag shadowed `Item.palette`, which Qt 6.11 warns about; renamed |
| `34bed83` | `scripts/gpu-sample.sh` |
| `cd4f257` | **No covers anywhere on Qt 6.11.** Bindings like `(Backend.coversRev, Backend.cover(track))` lost their dependency, so they never re-ran. The same pattern made page headers, Settings folders, scan stats and the accent swatch stale |
| `12758c8` | **Page headers hidden on Qt 6.11.** The header grows after the first layout and the view stayed at 0, leaving the title, Play / Shuffle / Sort and the column heads above the view |
| `86cc016` | **Pages showed the previous page's items.** The page loader reuses the same page when only kind or arg changes, and the models didn't reload: Artists and Genres showed albums, and search, Recently played and Most played kept old tracks. Also an empty band after a search (an unloaded Loader kept its height) |
| `44b019d` | **The current lyric line was off-screen** when Now playing reopened (the offset was computed for the wrong width) |
| `ab8a025`, `bfd1c1f` | A play now counts once 75% of the track has actually been heard, in both apps. Before, resuming a queue past 30 s counted a play at startup without listening (and Flutter likely scrobbled it). Flutter's play-count tests pass (87/87) |
| `68ae971`, `5f39d9c` | `scripts/hidden-session.sh`, a hidden desktop for tests that can't touch the real session |

## Remaining bugs and differences, worst first

1. ~~No `.desktop` file or app ID~~: fixed in `66b47c7`. The app id is `harmony.rust`, with
   `kde/packaging/harmony.rust.desktop` and `kde/scripts/install.sh`.
2. ~~A track-change GPU spike in Now playing~~: not a bug. Traced second by second, a track change costs one second at
   about 2%. The 5.95% sample came from the GPU clock (see Noise).
3. **Different UI font.** The Qt port uses the desktop font (Noto Sans on Plasma). Flutter asks for Roboto, then
   Material's fallbacks, and gets Adwaita Sans here. Kept on purpose: the desktop font is right for a Plasma app.
4. **Fragile Qt 6.11 patterns.** `qmllint` (Qt 6.11) reports many unresolved types because the module isn't found from
   the build tree. Real problems were found by running, not by lint. More Qt-version issues like the ones above may hide
   in pages no driver opened (the dialogs' edge cases, drag and drop).
5. ~~Flutter has no MPRIS fallback name~~: fixed in `36afc2a`. A second instance takes
   `org.mpris.MediaPlayer2.harmony.instance<pid>`.
6. ~~The regenerated `.qsb` shaders are not committed~~: fixed in `8db4d7c`. `build.rs` asks `qsb` for the format
   Qt 6.4 reads, and the shaders are committed as Qt 6.11 compiles them.

## Not ported yet (not bugs)

All of these were ported after this test, on the same branch:

- Artist pictures, a local `artist.jpg` then Deezer (`acfb0c4`); the Images background (`64a37a5`); the lyrics font
  picker (`881443c`); the cover-and-title flight (`b6e8039`); the narrow-window play bar (`c31c956`).
- Last.fm: scrobbling and its Settings section (`768240f`), the history pages (`85f9711`), the details popup
  (`a7ec0e7`), the Charts tab (`b76f6f8`) and the report (`8f5eb96`, `6dfc1da`). They were tested off-screen against a
  local fake Last.fm server, not yet against the real service.

## Recommendation

*Written on 2026-10-25, when the port still lacked Last.fm and several visual features. Those are ported now (see
above), so the first reason below no longer holds; the GPU numbers still do.*

On this GPU, the Qt port really is lighter: 3–5× less GPU and about half the CPU while something moves, with the same
zero cost when nothing moves. In absolute terms, though, the current Flutter build is already small: at most about
5.5% of the gfx engine at 1920×1080, and nothing when paused in the library, unfocused or minimized.

**Recommendation: keep the Flutter app, leave it on Impeller, and park the Qt port.**

- **Why not finish the port:** it still lacks Last.fm and several visual features. Running it on Qt 6.11 also turned
  up rendering and data bugs that the Qt 6.4 build hid. They came from code that relied on behavior Qt never
  promised (comma expressions as dependencies, layout details), plus a plain reload bug. That isn't a cost of every
  Qt release: with those idioms gone, Qt 6 keeps its QML API compatible, as KDE's own apps rely on.
- **Why not Skia:** it saves only 10–20% here, on a renderer Flutter is moving away from.
- **What would change this:** a power measurement showing that the difference matters for battery life. Two measurements would settle it:
  - The laptop's own power draw (`/sys/class/power_supply/BAT*/power_now`) with each app in A and B.
  - KWin's GPU time, by running `gpu-sample.sh` with `sudo`. Per-frame compositing is the part this report could not
    measure, and it may widen the gap, because Flutter redraws the whole window on every frame.
