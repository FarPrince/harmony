# Harmony: binary RPM of the Qt port (kde/: Qt Quick UI, Rust core), made by kde/scripts/build-rpm.sh.
# The release binary is built before rpmbuild runs (cargo build --release); this spec only installs it. It replaces the
# Flutter build of the same name: an upgrade from 1.x removes that one, and the library data in ~/.local/share/harmony
# is shared, so it is kept as it is.
%{!?harmony_version:%global harmony_version 2.1.0}

# a prebuilt binary: no source to build debuginfo from
%global debug_package %{nil}

Name:           harmony
Version:        %{harmony_version}
Release:        1%{?dist}
Summary:        Local music player with synced lyrics and a Material 3 Expressive look
# No license has been chosen for this project yet: all rights reserved.
License:        LicenseRef-Proprietary
URL:            https://github.com/FarPrince/harmony
Source0:        %{name}-%{version}-linux-x64.tar.gz
ExclusiveArch:  x86_64

# The Qt, libmpv and other libraries are found by rpm from the binary; these are what it cannot see.
Requires:       qt6-qtdeclarative%{?_isa}
Requires:       curl
Requires:       hicolor-icon-theme
# .webp covers and backgrounds
Recommends:     qt6-qtimageformats%{?_isa}

%description
Harmony is a Linux desktop music player with a Qt Quick interface and a Rust core. It plays your local library with
libmpv, shows synced lyrics, follows the desktop accent color, supports MPRIS media keys, scrobbles to Last.fm,
ListenBrainz and a local log, shows ListenBrainz charts, and uses a Material 3 Expressive design.

%prep
%setup -q -n %{name}-%{version}

%install
install -D -m 0755 harmony-kde %{buildroot}%{_bindir}/harmony
# The icon is the SVG only: KDE picks a sized PNG over the SVG, and only the SVG follows the system accent color.
install -D -m 0644 harmony.svg %{buildroot}%{_datadir}/icons/hicolor/scalable/apps/harmony.svg
# Named after the app id (harmony.rust): Wayland matches the window to its name and icon by it, and the portals too.
install -d %{buildroot}%{_datadir}/applications
sed -e 's#@INSTALL_DIR@/harmony-kde#%{_bindir}/harmony#' -e 's#^Name=.*#Name=Harmony#' harmony.rust.desktop \
  > %{buildroot}%{_datadir}/applications/harmony.rust.desktop

%files
%{_bindir}/harmony
%{_datadir}/applications/harmony.rust.desktop
%{_datadir}/icons/hicolor/scalable/apps/harmony.svg

%changelog
* Mon Dec 21 2026 FarPrince <128195764+FarPrince@users.noreply.github.com> - 2.3.3-1
- Seamless: one palette instead of Material colors, a thin slider and switch, flat Settings rows, square buttons, a bare no-lyrics icon, the queue footer in the tab row, the volume in the ⋮ menu, lyrics fading like the queue
- Fixes: a cancelled waveform drag, a play counted twice across logs, the log re-read when its path changes, extra log files separated by semicolons
* Sun Dec 20 2026 FarPrince <128195764+FarPrince@users.noreply.github.com> - 2.3.2-1
- Seamless polish: shuffle and repeat show their state in the icon, air under the library waveform, the ⋮ menu and its panels in Seamless's style
* Sun Dec 20 2026 FarPrince <128195764+FarPrince@users.noreply.github.com> - 2.3.1-1
- Waveform animates only while visible; log files are read off the UI thread; small cleanups
* Tue Dec 15 2026 FarPrince <128195764+FarPrince@users.noreply.github.com> - 2.3.0-1
- Every play is scrobbled to Last.fm, ListenBrainz and a local JSONL log, each with its own switch and retry queue
- Charts, Recently played, Most played and details now come from ListenBrainz; custom ranges and the Last.fm report are gone, and an Insights view is new
- Lyricsfile (.lyricsfile) lyrics are read
- A queue restored paused no longer sends "now playing" or submits its play again

* Mon Dec 14 2026 FarPrince <128195764+FarPrince@users.noreply.github.com> - 2.2.2-1
- Artist pictures: only http(s) picture URLs are fetched, and curl is limited to http(s) including redirects
- Qt 6.12: the package no longer requires Qt_6.12_PRIVATE_API
* Sun Dec 13 2026 FarPrince <128195764+FarPrince@users.noreply.github.com> - 2.2.1-1
- Build QML as bytecode only: the binary no longer requires libQt6Qml.so.6(Qt_X.Y_PRIVATE_API), so Qt minor upgrades are no longer blocked by this package

* Tue Nov 03 2026 FarPrince <128195764+FarPrince@users.noreply.github.com> - 2.1.0-1
- Adaptive layout on Material 3 window size classes, down to 360 px wide: a navigation bar on compact windows,
  a collapsed rail on medium ones
- Now playing shows Cover | Lyrics | Queue tabs below 840 px; the play bar becomes stacked or a mini player
- Play bar tools fold into an overflow menu instead of scaling down; Charts periods overflow into a menu
- Layout changes animate with springs and fade-throughs

* Mon Nov 02 2026 FarPrince <128195764+FarPrince@users.noreply.github.com> - 2.0.1-1
- With the system theme on a dark desktop, Harmony starts dark instead of white fading to dark

* Mon Nov 02 2026 FarPrince <128195764+FarPrince@users.noreply.github.com> - 2.0.0-1
- Harmony is now the Qt port: a Qt Quick interface over a Rust core, in place of the Flutter build, with every feature of 1.2.0 and the same library data
- 3-5 times less GPU use while playing; the desktop's own UI font and Plasma-style scrolling
- Animations as in 1.2.0: covers dissolve between tracks, pages cross-fade, Now playing opens on the emphasized curve, panels grow from their corner
- Artist pictures from the artist's folder, else from Deezer

* Sat Oct 24 2026 FarPrince <128195764+FarPrince@users.noreply.github.com> - 1.2.0-1
- Select several tracks, albums, artists or genres (Ctrl+click, Shift+click for a range, or the check box on a tile) and play, shuffle, play next or add them all to the queue from the bar at the bottom of the page
- Play on a page plays it in the order shown (Recently added: newest first) with shuffle off; Shuffle starts on a random track

* Fri Oct 23 2026 FarPrince <128195764+FarPrince@users.noreply.github.com> - 1.1.9-1
- The computer does not go to sleep while music plays, and the screen does not lock or turn off while music plays with the window focused (through the freedesktop Inhibit portal); nothing is blocked while paused or stopped

* Thu Oct 22 2026 FarPrince <128195764+FarPrince@users.noreply.github.com> - 1.1.8-1
- Faster start: the UI font is asked for by name, and the lyrics index is built in the background (4-5 s of work after every start is now ~0.2 s)
- Much less GPU use: the seek wave and the Now playing background step at 24 fps instead of every frame, the background is drawn at a quarter size, the seek bar is rebuilt once a second, and nothing moves while the window is unfocused or minimized
- The playing song in the queue starts at the same height as the current lyric; softer top and bottom fades; Clear queue has no background
- A song deleted from the queue disappears from the list at once

* Thu Oct 22 2026 FarPrince <128195764+FarPrince@users.noreply.github.com> - 1.1.7-1
- Fixed a hang: the UI thread spun at 100% while Now playing was open
- Lyrics and Queue fade at the same height; Clear queue floats over the queue

* Wed Oct 21 2026 FarPrince <128195764+FarPrince@users.noreply.github.com> - 1.1.6-1
- The cover, title and artist glide smoothly into and out of Now playing: the cover no longer flashes grey mid-flight and the text no longer wobbles

* Tue Oct 20 2026 FarPrince <128195764+FarPrince@users.noreply.github.com> - 1.1.5-1
- Lyrics files are found when named the way lyrics downloaders name them ("Title - Artist1,Artist2,…", "(with …)", "- Demo", a "_" for a ":"), and by the title, artist and length in a .lrc header; a header length far from the song's is taken as another version and skipped
- The queue numbers each song and fades out at its top and bottom like the lyrics
- More room above the play button in the player bar

* Sun Oct 18 2026 FarPrince <128195764+FarPrince@users.noreply.github.com> - 1.1.4-1
- Starts about a third faster: fonts, the library and the last song load while the first frame is built

* Sun Oct 18 2026 FarPrince <128195764+FarPrince@users.noreply.github.com> - 1.1.3-1
- The playing song resumes where it was left when Harmony starts again; one closed in its last 5 seconds starts the next song in the queue instead
- Fixed a crash when closing the window while a song was playing

* Sun Oct 18 2026 FarPrince <128195764+FarPrince@users.noreply.github.com> - 1.1.2-1
- Settings (sort order, sidebar, theme, Now playing options, queue and the rest) are saved before the app closes; one changed just before closing the window was lost

* Sun Oct 18 2026 FarPrince <128195764+FarPrince@users.noreply.github.com> - 1.1.1-1
- The window opens at the size it was closed at, and maximized if it was maximized

* Fri Oct 16 2026 FarPrince <128195764+FarPrince@users.noreply.github.com> - 1.1.0-1
- New Charts page (needs a Last.fm login): your top tracks, albums and artists for 1 week to all time or a custom range of days, with how far each moved, the scrobbles as a bar graph and a tag cloud; click a chart to open it on the whole page
- New report of a period in the manner of Last.fm's year in music: scrobbles against the period before, what is new, when you listen (weekday, listening clock, days), the tags over time, a listening fingerprint and quick facts
- Last.fm details for a track, an artist or an album (from the track menu, the Charts rows and the artist and album pages), with an artist's top tracks, top albums and similar artists, and an album's track list
- Last.fm statistics in Settings; menus open next to the button that opened them
- Smoother Charts and report (far fewer dropped frames), and a report that reads its slow parts at the same time instead of one after another

* Fri Oct 16 2026 FarPrince <128195764+FarPrince@users.noreply.github.com> - 1.0.1-1
- Last.fm: the Connect button now enables as soon as both the API key and the shared secret are entered, and both are saved as you type (it stayed disabled before)
- Recently played and Most played with Last.fm: every entry from Last.fm is listed, also songs that are not in the library (shown with a cloud icon), with when it was played (Now, 3 min ago, ...), play counts, album, length and cover; looser title matching; the pages refresh sooner
- Without Last.fm those pages list local files with when they were played and how many times

* Thu Oct 15 2026 FarPrince <128195764+FarPrince@users.noreply.github.com> - 1.0.0-1
- First release
