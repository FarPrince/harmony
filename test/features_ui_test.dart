import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/core/backend.dart';
import 'package:harmony/core/lastfm.dart';
import 'package:harmony/core/models.dart';
import 'package:harmony/core/player.dart';
import 'package:harmony/main.dart';
import 'package:harmony/ui/app_state.dart';
import 'package:harmony/ui/expressive.dart';
import 'package:harmony/ui/audio_info.dart';
import 'package:harmony/ui/flight.dart';
import 'package:harmony/ui/now_playing.dart';
import 'package:harmony/ui/panels.dart';
import 'package:harmony/ui/settings.dart';
import 'package:harmony/ui/shell.dart';
import 'package:harmony/ui/widgets.dart';

import 'helpers.dart';

Future<Harness> boot(
  WidgetTester tester, {
  List<Track>? tracks,
  Size size = const Size(1400, 900),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final h = Harness();
  await h.init(
    tracks:
        tracks ??
        [
          fakeTrack('Alpha', artist: 'Ann', album: 'One', no: 1),
          fakeTrack('Beta', artist: 'Bob', album: 'Two', no: 1),
        ],
  );
  addTearDown(h.dispose);
  await tester.pumpWidget(const HarmonyApp());
  await tester.pump();
  return h;
}

Future<void> reveal(WidgetTester tester, Finder f) async {
  final s = find
      .descendant(
        of: find.byType(SettingsView),
        matching: find.byType(Scrollable),
      )
      .first;
  await tester.scrollUntilVisible(f, 300, scrollable: s);
  await tester.pump();
}

Future<void> settle(WidgetTester tester) async {
  await tester.pump(
    const Duration(seconds: 2),
  ); // flush debounced saves / animations
}

void main() {
  group('sidebar', () {
    testWidgets(
      'visible tabs can be configured; the last tab cannot be hidden; hiding the current tab moves you',
      (tester) async {
        final h = await boot(tester);
        for (final k in tabKinds) {
          expect(
            find.byKey(ValueKey('nav-${k.name}')),
            findsOneWidget,
            reason: 'all tabs shown by default',
          );
        }
        app.go(Kind.settings);
        await tester.pump();
        await reveal(tester, find.byKey(const ValueKey('tab-albums')));
        await tester.tap(find.byKey(const ValueKey('tab-albums')));
        await tester.pump();
        expect(find.byKey(const ValueKey('nav-albums')), findsNothing);
        expect(app.visibleTabs.contains(Kind.albums), isFalse);
        expect(
          h.lib.cfg['tabs'],
          isNot(contains('albums')),
          reason: 'persisted',
        );

        // hide everything except one: the remaining switch is disabled
        for (final k in tabKinds.where((k) => k != Kind.tracks)) {
          app.setTabVisible(k, false);
        }
        await tester.pump();
        expect(app.visibleTabs, [Kind.tracks]);
        app.setTabVisible(Kind.tracks, false);
        expect(app.visibleTabs, [
          Kind.tracks,
        ], reason: 'at least one tab stays');
        await reveal(tester, find.byKey(const ValueKey('tab-tracks')));
        expect(
          tester
              .widget<SwitchListTile>(find.byKey(const ValueKey('tab-tracks')))
              .onChanged,
          isNull,
        );

        // current page hidden → jump to first visible
        app.setTabVisible(Kind.artists, true);
        app.go(Kind.artists);
        app.setTabVisible(Kind.artists, false);
        expect(app.dest.kind, Kind.tracks);
        await settle(tester);
      },
    );

    testWidgets(
      'collapse toggle shrinks it to icons and is remembered; it hides while Now playing is open',
      (tester) async {
        final h = await boot(tester);
        expect(
          find.text('Harmony'),
          findsNothing,
          reason: 'no brand in the sidebar',
        );
        final navIcon = find.descendant(
          of: find.byKey(const ValueKey('nav-tracks')),
          matching: find.byIcon(Icons.music_note),
        );
        final navX = tester.getTopLeft(navIcon).dx;
        final toggleX = tester
            .getTopLeft(find.byKey(const ValueKey('sidebar-toggle')))
            .dx;
        final wide = tester.getSize(find.byType(Sidebar)).width;
        await tester.tap(find.byKey(const ValueKey('sidebar-toggle')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400)); // width animation
        expect(app.sidebarCollapsed, isTrue);
        expect(h.lib.cfg['sidebarCollapsed'], isTrue);
        expect(tester.getSize(find.byType(Sidebar)).width, lessThan(wide));
        expect(
          tester.getTopLeft(navIcon).dx,
          navX,
          reason: 'icons stay put when collapsing',
        );
        expect(
          tester.getTopLeft(find.byKey(const ValueKey('sidebar-toggle'))).dx,
          toggleX,
        );
        await tester.tap(find.byKey(const ValueKey('sidebar-toggle')));
        await tester.pump();
        expect(tester.getTopLeft(navIcon).dx, navX);

        await h.player.playList(h.lib.tracks, 0);
        await tester.pump();
        app.openNowPlaying();
        await tester.pump(); // starts the slide-out animation
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          find.byType(Sidebar),
          findsNothing,
          reason: 'hidden while Now playing is open',
        );
        expect(find.byType(NowPlaying), findsOneWidget);
        app.closeNowPlaying();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(Sidebar), findsOneWidget);
        await settle(tester);
      },
    );
  });

  group('play bar', () {
    for (final width in [1400.0, 1100.0, 950.0]) {
      testWidgets(
        'play/pause and the progress bar are centered in the window at ${width.toInt()} px',
        (tester) async {
          final h = await boot(tester, size: Size(width, 800));
          await h.player.playList(h.lib.tracks, 0);
          await tester.pump();
          final play = tester.getCenter(
            find.byKey(const ValueKey('play-pause')),
          );
          expect(play.dx, closeTo(width / 2, 1.5));
          final seek = tester.getCenter(find.byKey(const ValueKey('seek')));
          expect(
            seek.dx,
            closeTo(width / 2, 1.5),
            reason: 'the seek bar spans symmetrically around the center',
          );
          await settle(tester);
        },
      );
    }

    testWidgets(
      'has an audio control panel button and a lyrics settings button, no speed/crossfade buttons',
      (tester) async {
        await boot(tester);
        expect(
          find.byKey(const ValueKey('audio-panel-button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('lyrics-settings-button')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('crossfade-menu')), findsNothing);
        expect(find.text('1×'), findsNothing);
      },
    );
  });

  group('sorting albums / artists / genres', () {
    List<Track> lib() => [
      fakeTrack('a1', artist: 'Zed', album: 'Banana', no: 1)..year = 2001,
      fakeTrack('a2', artist: 'Zed', album: 'Banana', no: 2)..year = 2001,
      fakeTrack('b1', artist: 'Amy', album: 'Cherry', no: 1)..year = 1999,
      fakeTrack('c1', artist: 'Moe', album: 'Apple', no: 1)..year = 2010,
    ];

    double y(WidgetTester t, String text) =>
        t.getTopLeft(find.text(text).first).dy +
        t.getTopLeft(find.text(text).first).dx * 0.001;
    List<String> order(WidgetTester t, List<String> names) =>
        (names.toList()..sort((a, b) => y(t, a).compareTo(y(t, b))));

    testWidgets(
      'albums: by name (default), artist, year, number of tracks, and direction; the choice persists',
      (tester) async {
        final h = await boot(tester, tracks: lib());
        app.go(Kind.albums);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400)); // page transition
        expect(order(tester, ['Banana', 'Cherry', 'Apple']), [
          'Apple',
          'Banana',
          'Cherry',
        ]);

        Future<void> choose(String label) async {
          await tester.tap(find.byKey(const ValueKey('sort-albums')));
          await tester.pumpAndSettle();
          await tester.tap(find.text(label).last);
          await tester.pumpAndSettle();
        }

        await choose('Year');
        expect(order(tester, ['Banana', 'Cherry', 'Apple']), [
          'Cherry',
          'Banana',
          'Apple',
        ]);
        await choose('Number of tracks');
        expect(
          order(tester, ['Banana', 'Cherry', 'Apple']).last,
          'Banana',
          reason: 'ascending: the 2-track album comes last',
        );
        await tester.tap(find.byKey(const ValueKey('sort-dir-albums')));
        await tester.pumpAndSettle();
        expect(
          order(tester, ['Banana', 'Cherry', 'Apple']).first,
          'Banana',
          reason: 'descending: the 2-track album first',
        );
        expect(app.sortFor('albums', 'name'), ('tracks', false));
        expect(h.lib.cfg['sort.albums'], 'tracks:desc');
        await choose('Artist');
        expect(order(tester, ['Banana', 'Cherry', 'Apple']), [
          'Banana',
          'Apple',
          'Cherry',
        ], reason: 'descending by artist: Zed, Moe, Amy');
        await settle(tester);
      },
    );

    testWidgets('artists and genres have sort menus too', (tester) async {
      final tracks = [
        fakeTrack('x1', artist: 'Zed', album: 'A', no: 1),
        fakeTrack('x2', artist: 'Zed', album: 'A', no: 2),
        fakeTrack('x3', artist: 'Amy', album: 'B', no: 1)..genre = 'Rock',
        fakeTrack('x4', artist: 'Moe', album: 'C', no: 1)..genre = 'Rock',
      ];
      await boot(tester, tracks: tracks);
      app.go(Kind.artists);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(order(tester, ['Zed', 'Amy', 'Moe']), ['Amy', 'Moe', 'Zed']);
      await tester.tap(find.byKey(const ValueKey('sort-artists')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Number of tracks').last);
      await tester.pumpAndSettle();
      expect(
        order(tester, ['Zed', 'Amy', 'Moe']).last,
        'Zed',
        reason: 'ascending by track count: the 2-track artist last',
      );

      app.go(Kind.genres);
      await tester.pump();
      expect(find.byKey(const ValueKey('sort-genres')), findsOneWidget);
      await settle(tester);
    });
  });

  group('audio control panel', () {
    Finder field(String key) => find.descendant(
      of: find.byKey(ValueKey(key)),
      matching: find.byType(TextField),
    );

    testWidgets(
      'speed, pitch, boost, crossfade (2–30 s), ReplayGain + pre-amp, exclusive audio all drive the player',
      (tester) async {
        final h = await boot(tester);
        await h.player.playList(h.lib.tracks, 0);
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('audio-panel-button')));
        await tester.pumpAndSettle();
        expect(find.text('Control panel'), findsOneWidget);

        Future<void> type(String key, String text) async {
          await tester.enterText(field(key), text);
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pump();
        }

        await type('audio-speed-field', '1.25');
        expect(h.player.speed, 1.25);
        expect(h.backends.every((b) => b.rate == 1.25), isTrue);
        await type('audio-pitch-field', '0.8');
        expect(h.player.pitch, closeTo(0.8, 1e-9));
        await type('audio-speed-field', '9'); // out of range is clamped
        expect(h.player.speed, 2);
        await type('audio-boost-field', '150');
        expect(h.player.boost, 150);
        expect(
          h.backends[0].volume,
          closeTo(h.player.volume * h.player.volume * 100 * 1.5, 1e-6),
          reason: 'boost multiplies the output volume',
        );

        // crossfade: off by default; switch enables the slider
        expect(h.player.crossfade, 0);
        expect(
          tester
              .widget<Slider>(
                find.byKey(const ValueKey('audio-crossfade-slider')),
              )
              .onChanged,
          isNull,
        );
        await tester.tap(find.byKey(const ValueKey('audio-crossfade-switch')));
        await tester.pump();
        expect(h.player.crossfadeEnabled, isTrue);
        expect(h.player.crossfade, h.player.crossfadeSeconds);
        h.player.setCrossfadeSeconds(30);
        await tester.pump();
        expect(h.player.crossfade, 30);
        h.player.setCrossfadeSeconds(1);
        expect(h.player.crossfadeSeconds, 2, reason: 'minimum 2 s');
        h.player.setCrossfadeSeconds(99);
        expect(h.player.crossfadeSeconds, 30, reason: 'maximum 30 s');
        await tester.tap(find.byKey(const ValueKey('audio-crossfade-switch')));
        await tester.pump();
        expect(h.player.crossfade, 0);

        // ReplayGain
        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey('audio-replaygain')),
            matching: find.text('Track'),
          ),
        );
        await tester.pump();
        expect(h.player.replayGain, ReplayGainMode.track);
        expect(h.backends[0].props['replaygain'], 'track');
        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey('audio-replaygain')),
            matching: find.text('Album'),
          ),
        );
        await tester.pump();
        expect(h.backends[1].props['replaygain'], 'album');
        await type('audio-preamp', '-3.5');
        expect(h.backends[0].props['replaygain-preamp'], '-3.50');
        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey('audio-replaygain')),
            matching: find.text('Off'),
          ),
        );
        await tester.pump();
        expect(h.backends[0].props['replaygain'], 'no');

        // exclusive audio
        await tester.tap(find.byKey(const ValueKey('audio-exclusive')));
        await tester.pump();
        expect(h.backends[0].props['audio-exclusive'], 'yes');

        // everything is saved with the playback state and restored
        final snap = h.player.snapshot();
        expect(
          [snap['boost'], snap['exclusive'], snap['replayGain']],
          [150, true, ReplayGainMode.off.index],
        );
        await tester.tap(find.byIcon(Icons.close).last);
        await tester.pumpAndSettle();
        expect(find.text('Control panel'), findsNothing);
        await settle(tester);
      },
    );

    testWidgets(
      'settings page no longer has playback speed or language options',
      (tester) async {
        await boot(tester);
        app.go(Kind.settings);
        await tester.pump();
        expect(find.text('Playback speed'), findsNothing);
        expect(find.text('Language'), findsNothing);
        expect(find.text('Español'), findsNothing);
        expect(find.text('Crossfade'), findsNothing);
      },
    );
  });

  group('lyrics settings panel', () {
    Future<void> open(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('lyrics-settings-button')));
      await tester.pumpAndSettle();
    }

    testWidgets(
      'has the Now playing options: size range, background images, alignment, font, palette, auto-open, audio format',
      (tester) async {
        final h = await boot(tester);
        await open(tester);
        expect(find.text('Lyrics settings'), findsOneWidget);
        expect(find.text('Lyrics size: 28/64'), findsOneWidget);
        expect(
          find.text('Modify background images'),
          findsNothing,
          reason: 'moved to the control panel',
        );
        expect(find.text('Lyrics alignment'), findsOneWidget);
        expect(find.text('Lyrics font family'), findsOneWidget);
        expect(
          find.text('Edit lyrics'),
          findsNothing,
          reason: 'needs a playing track',
        );
        expect(
          find.text('Use color palette'),
          findsNothing,
          reason: 'moved to Settings',
        );
        expect(find.text('Display upon playback'), findsNothing);
        expect(find.text('Display audio format'), findsNothing);

        // size range: drag the larger thumb
        final before = [app.lyricsSmall, app.lyricsBig];
        await tester.drag(
          find.byKey(const ValueKey('lyrics-size')),
          const Offset(-60, 0),
        );
        await tester.pump();
        expect(
          [app.lyricsSmall, app.lyricsBig],
          isNot(before),
          reason: 'a thumb moved',
        );
        expect(app.lyricsSmall, lessThanOrEqualTo(app.lyricsBig));
        expect(
          find.text(
            'Lyrics size: ${app.lyricsSmall.round()}/${app.lyricsBig.round()}',
          ),
          findsOneWidget,
        );
        expect(h.lib.cfg['np.lyricsSmall'], app.lyricsSmall.round());

        // alignment menu
        expect(app.lyricsAlign, LyricsAlign.start);
        await tester.tap(find.byKey(const ValueKey('lyrics-align')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('End').last);
        await tester.pumpAndSettle();
        expect(app.lyricsAlign, LyricsAlign.end);
        expect(find.text('End'), findsOneWidget);

        await settle(tester);
      },
    );

    testWidgets(
      'font family picker lists installed fonts, filters, selects and resets to Default',
      (tester) async {
        await boot(tester);
        final old = fontLister;
        fontLister = () async => ['Alpha Sans', 'Beta Serif', 'Gamma Mono'];
        addTearDown(() => fontLister = old);
        await open(tester);
        await tester.tap(find.byKey(const ValueKey('lyrics-font')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('font-Beta Serif')), findsOneWidget);
        await tester.enterText(
          find.byKey(const ValueKey('font-search')),
          'mono',
        );
        await tester.pump();
        expect(find.byKey(const ValueKey('font-Alpha Sans')), findsNothing);
        await tester.tap(find.byKey(const ValueKey('font-Gamma Mono')));
        await tester.pumpAndSettle();
        expect(app.lyricsFont, 'Gamma Mono');
        expect(
          find.text('Gamma Mono'),
          findsOneWidget,
          reason: 'shown under the tile',
        );

        await tester.tap(find.byKey(const ValueKey('lyrics-font')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('font-default')));
        await tester.pumpAndSettle();
        expect(app.lyricsFont, isNull);
        await settle(tester);
      },
    );

    testWidgets('control panel has the background style and images', (
      tester,
    ) async {
      await boot(tester);
      app.setNpImages(['/tmp/one.png', '/tmp/two.jpg']);
      await tester.tap(find.byKey(const ValueKey('audio-panel-button')));
      await tester.pumpAndSettle();
      expect(app.npBackground, NpBackground.frosty);
      await tester.ensureVisible(find.byKey(const ValueKey('np-background')));
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('np-background')),
          matching: find.text('Gradient'),
        ),
      );
      await tester.pump();
      expect(app.npBackground, NpBackground.gradient);
      await tester.ensureVisible(find.byKey(const ValueKey('bg-images')));
      await tester.tap(find.byKey(const ValueKey('bg-images')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('bgimg-/tmp/one.png')), findsOneWidget);
      expect(find.byKey(const ValueKey('bgimg-/tmp/two.jpg')), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('bgimg-/tmp/one.png')),
          matching: find.byIcon(Icons.delete_outline),
        ),
      );
      await tester.pumpAndSettle();
      expect(app.npImages, ['/tmp/two.jpg']);
      await settle(tester);
    });

    testWidgets(
      'lyrics follow the settings: sizes, alignment and font family apply to the lines',
      (tester) async {
        final t = fakeTrack('Song', dur: 60)
          ..lyrics = '[00:01.00]first\n[00:05.00]second\n[00:09.00]third';
        final h = await boot(tester, tracks: [t]);
        app.setLyricsSize(20, 50);
        app.setLyricsAlign(LyricsAlign.center);
        app.setLyricsFont('Gamma Mono');
        await h.player.playList([t], 0);
        await tester.pump();
        app.openNowPlaying('lyrics');
        await tester.pump(const Duration(milliseconds: 600));
        h.backends[0].emitPosition(const Duration(seconds: 6));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 700));
        TextStyle style(String s) => tester
            .widget<AnimatedDefaultTextStyle>(
              find
                  .ancestor(
                    of: find.text(s),
                    matching: find.byType(AnimatedDefaultTextStyle),
                  )
                  .first,
            )
            .style;
        // lines are laid out at the large size and scaled (so wrapping never changes while they grow/shrink)
        double shown(String s) =>
            style(s).fontSize! *
            tester
                .widget<Transform>(
                  find
                      .ancestor(
                        of: find.text(s),
                        matching: find.byType(Transform),
                      )
                      .first,
                )
                .transform
                .storage[0];
        expect(
          shown('second'),
          closeTo(50, .01),
          reason: 'active line is shown at the large size',
        );
        expect(shown('first'), closeTo(20, .01));
        expect(shown('third'), closeTo(20, .01));
        expect(style('second').fontFamily, 'Gamma Mono');
        expect(
          tester
              .widget<AnimatedDefaultTextStyle>(
                find
                    .ancestor(
                      of: find.text('second'),
                      matching: find.byType(AnimatedDefaultTextStyle),
                    )
                    .first,
              )
              .textAlign,
          TextAlign.center,
        );
        await settle(tester);
      },
    );
  });

  group('Now playing', () {
    testWidgets(
      '"Display upon playback" opens it when the user starts playback, not on auto-advance',
      (tester) async {
        final h = await boot(tester);
        app.attachPlaybackListeners();
        expect(app.npAutoOpen, isFalse);
        await h.player.playList(h.lib.tracks, 0);
        await tester.pump(const Duration(milliseconds: 200));
        expect(app.nowPlayingOpen, isFalse, reason: 'off by default');

        app.lib.cfgSet('np.autoOpen', true);
        await h.player.playList(h.lib.tracks, 1);
        await tester.pump(const Duration(milliseconds: 200));
        expect(app.nowPlayingOpen, isTrue);

        app.closeNowPlaying();
        h.backends[0].finish(); // natural end → next track
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          app.nowPlayingOpen,
          isFalse,
          reason: 'automatic track changes do not reopen it',
        );
        await settle(tester);
      },
    );

    testWidgets(
      'shows the audio format line (from tags + live stream info) and hides it when disabled',
      (tester) async {
        final t = fakeTrack('Song', dur: 100)
          ..size = 1600000; // 128 kb/s estimated
        final h = await boot(tester, tracks: [t]);
        await h.player.playList([t], 0);
        await tester.pump();
        app.openNowPlaying();
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.byKey(const ValueKey('np-format-line')), findsOneWidget);
        expect(
          tester
              .widget<Text>(find.byKey(const ValueKey('np-format-line')))
              .data,
          'MP3 • 128 KB/S',
        );
        h.backends[0].emitInfo(
          const AudioInfo(sampleRate: 44100, channels: 'stereo'),
        );
        await tester.pump();
        expect(
          tester
              .widget<Text>(find.byKey(const ValueKey('np-format-line')))
              .data,
          'MP3 • 128 KB/S • 44.1 KHZ • STEREO',
        );
        h.backends[0].emitInfo(
          const AudioInfo(sampleRate: 48000, channels: 'mono'),
        );
        await tester.pump();
        expect(
          tester
              .widget<Text>(find.byKey(const ValueKey('np-format-line')))
              .data,
          'MP3 • 128 KB/S • 48 KHZ • MONO',
        );

        app.lib.cfgSet('np.audioFormat', false);
        await tester.pump();
        expect(find.byKey(const ValueKey('np-format-line')), findsNothing);
        await settle(tester);
      },
    );

    testWidgets(
      'artist, album and genre in Now playing are links; following one closes it and shows the matching tracks',
      (tester) async {
        final tracks = [
          fakeTrack('Duet', artist: 'RAYE, Al Green', album: 'Collab', no: 1)
            ..genre = 'Soul',
          fakeTrack('Other', artist: 'Al Green', album: 'Hi', no: 1)
            ..genre = 'Soul',
          fakeTrack('Rock1', artist: 'Zed', album: 'Loud', no: 1)
            ..genre = 'Rock',
        ];
        final h = await boot(tester, tracks: tracks);
        Future<void> follow(String linkText, Kind kind, String arg) async {
          await h.player.playList([tracks[0]], 0);
          await tester.pump();
          app.openNowPlaying();
          await tester.pump(const Duration(milliseconds: 600));
          await tester.tap(
            find
                .descendant(
                  of: find.byType(NowPlaying),
                  matching: find.widgetWithText(LinkText, linkText),
                )
                .first,
          );
          await tester.pump(const Duration(milliseconds: 400));
          expect(app.nowPlayingOpen, isFalse);
          expect([app.dest.kind, app.dest.arg], [kind, arg]);
        }

        await follow('RAYE', Kind.artist, 'RAYE');
        await follow('Al Green', Kind.artist, 'Al Green');
        expect(
          find.text('Other'),
          findsWidgets,
          reason: "Al Green's page lists both of their tracks",
        );
        expect(find.text('Duet'), findsWidgets);
        await follow('Soul', Kind.genre, 'Soul');
        expect(find.text('Rock1'), findsNothing);
        await follow('Collab', Kind.album, tracks[0].albumKey);
        await settle(tester);
      },
    );

    testWidgets(
      'changing track animates: old and new details co-exist briefly, then only the new one remains',
      (tester) async {
        final a = fakeTrack('First Song', dur: 100),
            b = fakeTrack('Second Song', dur: 100);
        final h = await boot(tester, tracks: [a, b]);
        await h.player.playList([a, b], 0);
        await tester.pump();
        app.openNowPlaying();
        await tester.pump(const Duration(milliseconds: 800));
        expect(find.text('First Song'), findsWidgets);
        expect(
          find
              .text('Second Song')
              .evaluate()
              .where(
                (e) => e.findAncestorWidgetOfExactType<NowPlaying>() != null,
              ),
          isEmpty,
        );

        await h.player.playIndex(1);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        final inNp = (String s) => find.descendant(
          of: find.byType(NowPlaying),
          matching: find.text(s),
        );
        expect(
          inNp('First Song'),
          findsOneWidget,
          reason: 'outgoing details still fading out mid-transition',
        );
        expect(
          inNp('Second Song'),
          findsOneWidget,
          reason: 'incoming details already fading in',
        );
        expect(
          find.descendant(
            of: find.byType(NowPlaying),
            matching: find.byType(FadeTransition),
          ),
          findsWidgets,
        );

        await tester.pump(const Duration(milliseconds: 800));
        expect(inNp('First Song'), findsNothing);
        expect(inNp('Second Song'), findsOneWidget);
        await settle(tester);
      },
    );

    testWidgets(
      'backgrounds: frosty (animated, default), gradient, images; frosty animates and honors the palette switch',
      (tester) async {
        final tmp = Directory.systemTemp.createTempSync('bg-');
        addTearDown(() => tmp.deleteSync(recursive: true));
        final png = File('${tmp.path}/c.png')
          ..writeAsBytesSync(const [
            0x89,
            0x50,
            0x4E,
            0x47,
            0x0D,
            0x0A,
            0x1A,
            0x0A,
          ]);
        final h = await boot(tester);
        await h.player.playList(h.lib.tracks, 0);
        await tester.pump();

        // FrostyBackground directly (the fake tracks have no cover file), on a red cover
        final red = File('${tmp.path}/red.png');
        await tester.runAsync(() async {
          final rec = ui.PictureRecorder();
          Canvas(rec).drawRect(
            const Rect.fromLTWH(0, 0, 64, 64),
            Paint()..color = const Color(0xFFFF0000),
          );
          final img = await rec.endRecording().toImage(64, 64);
          final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
          red.writeAsBytesSync(bytes!.buffer.asUint8List());
          await loadBlurred(red, width: 480, sigma: 9);
        });
        ui.Image scene() => tester
            .widget<RawImage>(
              find.descendant(
                of: find.byType(FrostyBackground),
                matching: find.byType(RawImage),
              ),
            )
            .image!;
        Future<(int, int)> centreRedGreen() async {
          final img = scene();
          final px = (await tester.runAsync(img.toByteData))!;
          final i = ((img.height ~/ 2) * img.width + img.width ~/ 2) * 4;
          return (px.getUint8(i), px.getUint8(i + 1));
        }

        Future<void> show(Widget bg) async {
          await tester.pumpWidget(
            MaterialApp(
              home: Center(child: SizedBox(width: 400, height: 200, child: bg)),
            ),
          );
          await tester.pump();
          // the cover fades in over 500 ms of real time
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 600)),
          );
          for (var i = 0; i < 4; i++) {
            await tester.pump(const Duration(milliseconds: 50));
          }
        }

        await show(FrostyBackground(cover: red));
        final s0 = scene();
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          identical(scene(), s0),
          isFalse,
          reason: 'the scene is drawn again as it drifts',
        );
        final (r, g) = await centreRedGreen();
        expect(r, greaterThan(g + 20), reason: 'palette on = full color');

        await show(FrostyBackground(cover: red, palette: false));
        final (r2, g2) = await centreRedGreen();
        expect((r2 - g2).abs(), lessThan(6), reason: 'palette off = grey');

        await show(
          TickerMode(enabled: false, child: FrostyBackground(cover: red)),
        );
        final s1 = scene();
        await tester.pump(const Duration(milliseconds: 300));
        expect(identical(scene(), s1), isTrue, reason: 'still while covered');
        await tester.pumpWidget(const SizedBox());

        // modes inside the real Now playing
        await tester.pumpWidget(const HarmonyApp());
        app.openNowPlaying();
        await tester.pump(const Duration(milliseconds: 600));
        expect(
          find.byType(FrostyBackground).evaluate().length +
              find
                  .byWidgetPredicate(
                    (w) => w.runtimeType.toString() == '_FrostyFallback',
                  )
                  .evaluate()
                  .length,
          1,
          reason: 'frosty by default',
        );
        app.lib.cfgSet('np.background', 'gradient');
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.byType(FrostyBackground), findsNothing);
        expect(
          find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == '_FrostyFallback',
          ),
          findsNothing,
        );
        app.lib.cfgSet('np.background', 'images');
        app.setNpImages([png.path]);
        await tester.pump(const Duration(milliseconds: 600));
        expect(
          find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == '_ImageCycle',
          ),
          findsOneWidget,
        );
        app.closeNowPlaying();
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 2));
      },
    );
  });

  group('settings: library', () {
    testWidgets('Refresh, Reindex (with confirmation), and refresh-on-launch', (
      tester,
    ) async {
      final h = await boot(tester);
      app.go(Kind.settings);
      await tester.pump();
      expect(find.text('Check for new & deleted files'), findsOneWidget);
      expect(
        find.text('Build the media library database again'),
        findsOneWidget,
      );

      await reveal(tester, find.byKey(const ValueKey('refresh-on-start')));
      expect(
        h.lib.cfgGet('refreshOnStart', true),
        isTrue,
        reason: 'on by default',
      );
      await tester.tap(find.byKey(const ValueKey('refresh-on-start')));
      await tester.pump();
      expect(h.lib.cfg['refreshOnStart'], isFalse);

      await reveal(tester, find.byKey(const ValueKey('reindex-library')));
      await tester.tap(find.byKey(const ValueKey('reindex-library')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('clears the media library database'),
        findsOneWidget,
        reason: 'warns before reindexing',
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(h.lib.scanning, isFalse);
      await tester.tap(find.byKey(const ValueKey('reindex-library')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Reindex'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
      await settle(tester);
    });
  });

  group('library pages', () {
    testWidgets('Recently added lists newest files first', (tester) async {
      final tracks = [
        fakeTrack('Old', no: 1)..mtime = 1000,
        fakeTrack('Newest', no: 2)..mtime = 3000,
        fakeTrack('Middle', no: 3)..mtime = 2000,
      ];
      await boot(tester, tracks: tracks);
      await tester.tap(find.byKey(const ValueKey('nav-added')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Recently added'), findsWidgets);
      double y(String s) => tester.getTopLeft(find.text(s).first).dy;
      expect(y('Newest'), lessThan(y('Middle')));
      expect(y('Middle'), lessThan(y('Old')));
    });

    testWidgets(
      'no playlists or favorites anywhere (American spelling in the UI)',
      (tester) async {
        await boot(tester);
        expect(find.text('Playlists'), findsNothing);
        expect(find.text('PLAYLISTS'), findsNothing);
        expect(find.text('Favourites'), findsNothing);
        expect(find.text('Favorites'), findsNothing);
        expect(find.byIcon(Icons.favorite_border), findsNothing);
        expect(find.byKey(const ValueKey('new-playlist')), findsNothing);
        app.go(Kind.settings);
        await tester.pump();
        // every UI string uses American spelling
        final strings = File('lib/core/i18n.dart')
            .readAsStringSync()
            .toLowerCase();
        for (final british in [
          'colour',
          'favourite',
          'authorise',
          'behaviour',
          'normalise',
        ]) {
          expect(strings.contains(british), isFalse, reason: british);
        }
        expect(strings.contains("'settings.accent': 'accent color'"), isTrue);
      },
    );
  });

  group('round 3', () {
    testWidgets(
      'Now playing switches live on the Settings page, not in the lyrics popup',
      (tester) async {
        await boot(tester);
        app.go(Kind.settings);
        await tester.pump();
        await reveal(tester, find.byKey(const ValueKey('np-palette')));
        expect(
          [app.npPalette, app.npAutoOpen, app.npAudioFormat],
          [true, false, true],
        );
        await tester.tap(find.byKey(const ValueKey('np-palette')));
        await tester.tap(find.byKey(const ValueKey('np-autoopen')));
        await tester.tap(find.byKey(const ValueKey('np-format')));
        await tester.pump();
        expect(
          [app.npPalette, app.npAutoOpen, app.npAudioFormat],
          [false, true, false],
        );
        await settle(tester);
      },
    );

    testWidgets(
      'Edit lyrics lives in the lyrics settings popup; play bar has no lyrics/queue buttons',
      (tester) async {
        final h = await boot(tester);
        await h.player.playList(h.lib.tracks, 0);
        await tester.pump();
        expect(find.byTooltip('Lyrics'), findsNothing);
        expect(find.byTooltip('Queue'), findsNothing);
        await tester.tap(find.byKey(const ValueKey('lyrics-settings-button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('edit-lyrics')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('edit-lyrics')));
        await tester.pumpAndSettle();
        expect(find.text('Save'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        await settle(tester);
      },
    );

    testWidgets('the Lyrics/Queue switcher is centered above the pane', (
      tester,
    ) async {
      final h = await boot(tester);
      await h.player.playList(h.lib.tracks, 0);
      app.openNowPlaying('lyrics');
      await tester.pump(const Duration(milliseconds: 600));
      final seg = tester.getCenter(find.byType(ConnectedButtonGroup<String>));
      final pane = tester.getCenter(find.byKey(const ValueKey('np-pane')));
      expect(seg.dx, closeTo(pane.dx, 2));
      expect(find.text('Edit lyrics'), findsNothing);
      await settle(tester);
    });

    testWidgets('deleting a song from the queue takes its row away at once', (
      tester,
    ) async {
      final tracks = [
        for (var i = 0; i < 5; i++)
          fakeTrack('D$i', artist: 'A', album: 'B', no: i),
      ];
      final h = await boot(tester, tracks: tracks);
      await h.player.playList(tracks, 0);
      app.openNowPlaying('queue');
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final row = find.byKey(const ValueKey('/music/D3.mp3#3'));
      expect(row, findsOneWidget);
      await tester.tap(
        find.descendant(of: row, matching: find.byIcon(Icons.close)),
      );
      await tester.pump();
      expect(h.player.q.items.length, 4);
      expect(
        find.descendant(
          of: find.byType(ReorderableListView),
          matching: find.text('D3'),
        ),
        findsNothing,
        reason: 'the row is gone in the next frame',
      );
      await settle(tester);
    });

    testWidgets(
      'Lyrics and Queue get the same pane; Clear queue floats over it',
      (tester) async {
        final h = await boot(tester);
        await h.player.playList(h.lib.tracks, 0);
        app.openNowPlaying('lyrics');
        await tester.pump(const Duration(milliseconds: 600));
        final pane = find.byKey(const ValueKey('np-pane'));
        final lyrics = tester.getRect(pane);
        expect(find.text('Clear queue'), findsNothing);
        app.setNpTab('queue');
        await tester.pump(const Duration(milliseconds: 600));
        expect(tester.getRect(pane), lyrics);
        final clear = find.text('Clear queue');
        expect(clear, findsOneWidget);
        expect(lyrics.contains(tester.getCenter(clear)), isTrue);
        await tester.tap(clear);
        await tester.pump(const Duration(milliseconds: 600));
        expect(
          h.player.q.items,
          hasLength(1),
          reason: 'the playing track stays',
        );
        await settle(tester);
      },
    );

    testWidgets('Ctrl+←/→ goes back and forward between pages', (tester) async {
      await boot(tester);
      app.go(Kind.albums);
      app.go(Kind.artists);
      await tester.pump();
      Future<void> ctrl(LogicalKeyboardKey k) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(k);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
      }

      await ctrl(LogicalKeyboardKey.arrowLeft);
      expect(app.dest.kind, Kind.albums);
      await ctrl(LogicalKeyboardKey.arrowLeft);
      expect(app.dest.kind, Kind.tracks);
      await ctrl(LogicalKeyboardKey.arrowLeft);
      expect(
        app.dest.kind,
        Kind.tracks,
        reason: 'nothing before the first page',
      );
      await ctrl(LogicalKeyboardKey.arrowRight);
      expect(app.dest.kind, Kind.albums);
      app.go(Kind.genres); // new navigation drops the forward history
      expect(app.canGoForward, isFalse);
      await ctrl(LogicalKeyboardKey.arrowLeft);
      expect(app.dest.kind, Kind.albums);
      await settle(tester);
    });

    testWidgets('detail pages are part of the history', (tester) async {
      await boot(tester);
      app.go(Kind.album, app.lib.tracks.first.albumKey);
      await tester.pump();
      app.historyBack();
      await tester.pump();
      expect(app.dest.kind, Kind.tracks);
      app.historyForward();
      await tester.pump();
      expect(app.dest.kind, Kind.album);
      await settle(tester);
    });

    testWidgets('Recently added / history / most played are not capped', (
      tester,
    ) async {
      final tracks = [
        for (var i = 0; i < 320; i++)
          fakeTrack('T$i', artist: 'A', album: 'B', no: i)
            ..lastPlayed = i + 1
            ..plays = 1
            ..mtime = i,
      ];
      final h = await boot(tester, tracks: tracks);
      expect(h.lib.recentlyAdded.length, 320);
      expect(h.lib.recent.length, 320);
      expect(h.lib.mostPlayed.length, 320);
      await settle(tester);
    });

    testWidgets(
      'tracks page can be sorted by title, artist, album, year, length, date added and plays',
      (tester) async {
        final tracks = [
          fakeTrack('Mid', artist: 'Bob', album: 'Y', no: 1)
            ..plays = 5
            ..mtime = 20
            ..year = 2030,
          fakeTrack('Zed', artist: 'Amy', album: 'Z', no: 1)
            ..plays = 1
            ..mtime = 30
            ..year = 2022
            ..duration = 99,
          fakeTrack('Abe', artist: 'Cat', album: 'X', no: 1)
            ..plays = 9
            ..mtime = 10
            ..year = 1999
            ..duration = 5,
        ];
        await boot(tester, tracks: tracks);
        List<String> order() {
          final ys = {
            for (final n in ['Mid', 'Zed', 'Abe'])
              n: tester.getTopLeft(find.text(n).first).dy,
          };
          return (ys.keys.toList()..sort((a, b) => ys[a]!.compareTo(ys[b]!)));
        }

        expect(order(), ['Abe', 'Mid', 'Zed']);
        Future<void> choose(String label) async {
          await tester.tap(find.byKey(const ValueKey('sort-tracks')));
          await tester.pumpAndSettle();
          await tester.tap(find.text(label).last);
          await tester.pumpAndSettle();
        }

        await choose('Artist');
        expect(order(), ['Zed', 'Mid', 'Abe']);
        await choose('Length');
        expect(order(), ['Abe', 'Mid', 'Zed']);
        await tester.tap(find.byKey(const ValueKey('sort-dir-tracks')));
        await tester.pumpAndSettle();
        expect(order(), ['Zed', 'Mid', 'Abe']);
        await choose('Year');
        expect(order(), ['Mid', 'Zed', 'Abe']);
        expect(app.sortFor('tracks', 'title'), ('year', false));
        await choose('Play count');
        expect(order(), ['Abe', 'Mid', 'Zed']);
        await settle(tester);
      },
    );

    testWidgets('Last.fm card links to the API key page', (tester) async {
      await boot(tester);
      app.go(Kind.settings);
      await tester.pump();
      await reveal(tester, find.byKey(const ValueKey('lastfm-get-key')));
      expect(find.byKey(const ValueKey('lastfm-get-key')), findsOneWidget);
      await settle(tester);
    });

    testWidgets(
      'Last.fm key and secret are saved as you type, and Connect enables once both are filled',
      (tester) async {
        final h = await boot(tester);
        app.go(Kind.settings);
        await tester.pump();
        final keyField = find.byKey(const ValueKey('lastfm-key'));
        final secretField = find.byKey(const ValueKey('lastfm-secret'));
        final connect = find.byKey(const ValueKey('lastfm-connect'));
        bool enabled() =>
            tester.widget<FilledButton>(connect).onPressed != null;
        await reveal(tester, connect);

        expect(enabled(), isFalse);
        await tester.enterText(keyField, ' abc123 ');
        await tester.pump();
        expect(enabled(), isFalse, reason: 'the secret is still empty');
        expect(h.lib.cfgGet<String>('lastfm.apiKey', ''), 'abc123');

        await tester.enterText(secretField, '   ');
        await tester.pump();
        expect(enabled(), isFalse, reason: 'blank does not count');

        await tester.enterText(secretField, 'def456');
        await tester.pump();
        expect(enabled(), isTrue);
        expect(h.lib.cfgGet<String>('lastfm.secret', ''), 'def456');
        expect(app.lastfm.hasKeys, isTrue);

        await tester.enterText(keyField, '');
        await tester.pump();
        expect(
          enabled(),
          isFalse,
          reason: 'clearing a field disables it again',
        );
        await settle(tester);
      },
    );
  });

  group('round 4', () {
    testWidgets(
      'cover, title and artist fly between the play bar and Now playing',
      (tester) async {
        final h = await boot(tester);
        await h.player.playList(h.lib.tracks, 0);
        await tester.pump();
        app.openNowPlaying();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          flightActive.value,
          isTrue,
          reason: 'in flight, the real widgets are hidden',
        );
        expect(find.byType(FlightOverlay), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 600));
        expect(flightActive.value, isFalse);
        expect(find.byType(FlightOverlay), findsNothing);
        app.closeNowPlaying();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byType(FlightOverlay), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.byType(FlightOverlay), findsNothing);
        expect(flightActive.value, isFalse);
        await settle(tester);
      },
    );

    for (final (row, seconds, line) in [(20, 151, 50), (0, 0, 0)]) {
      testWidgets(
        'the playing row in the queue starts where the current lyric does (row $row, line $line)',
        (tester) async {
          String lrc(int n) => [
            for (var i = 0; i < n; i++)
              '[${(i * 3 ~/ 60).toString().padLeft(2, '0')}:${(i * 3 % 60).toString().padLeft(2, '0')}.00]line $i',
          ].join('\n');
          final tracks = [
            for (var i = 0; i < 40; i++)
              fakeTrack('Q$i', artist: 'A', album: 'B', no: i, dur: 900)
                ..lyrics = lrc(100),
          ];
          final h = await boot(tester, tracks: tracks);
          await h.player.playList(tracks, row);
          h.backends[0].emitPosition(Duration(seconds: seconds));
          await tester.pump();
          Future<void> frames() async {
            for (var i = 0; i < 30; i++) {
              await tester.pump(const Duration(milliseconds: 50));
            }
          }

          app.openNowPlaying('lyrics');
          await frames();
          final pane = tester.getRect(find.byKey(const ValueKey('np-pane')));
          final lyricTop = tester.getTopLeft(find.text('line $line')).dy;

          app.setNpTab('queue');
          await frames();
          final rowTop = tester
              .getTopLeft(
                find
                    .descendant(
                      of: find.byKey(ValueKey('/music/Q$row.mp3#$row')),
                      matching: find.byType(Material),
                    )
                    .first,
              )
              .dy;

          expect(rowTop, moreOrLessEquals(lyricTop, epsilon: 1));
          expect(
            rowTop - pane.top,
            moreOrLessEquals(pane.height / 3, epsilon: 1),
            reason: 'both at the anchor, a third of the way down',
          );
          await settle(tester);
        },
      );
    }

    testWidgets('Audio info lists the signal path', (tester) async {
      final h = await boot(tester);
      await h.player.playList(h.lib.tracks, 0);
      h.backends[0].details.addAll({
        'audio-params/samplerate': '44100',
        'audio-params/format': 's16',
        'audio-out-params/samplerate': '48000',
        'audio-out-params/format': 'floatp',
        'current-ao': 'pipewire',
        'audio-codec': 'FLAC (Free Lossless Audio Codec)',
      });
      final old = outputDeviceLookup;
      outputDeviceLookup = () async => const OutputDevice(
        name: 'x',
        description: 'Test Speakers',
        sampleSpec: 's32le 2ch 48000Hz',
        port: 'Speakers',
        latencyMs: 25,
      );
      addTearDown(() => outputDeviceLookup = old);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('audio-info-button')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      for (final t in [
        'Audio info',
        'Library',
        'Track',
        'Decoder',
        'Resampling',
        'DSP',
        'Volume',
        'Output',
        'Output device',
        'Test Speakers',
        'pipewire',
      ]) {
        expect(find.text(t), findsWidgets, reason: t);
      }
      expect(find.textContaining('44.1 kHz  →  48 kHz'), findsOneWidget);
      expect(find.text('FLAC (Free Lossless Audio Codec)'), findsOneWidget);
      await settle(tester);
    });

    testWidgets('Ctrl+F focuses the search field', (tester) async {
      await boot(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      final field = tester.widget<EditableText>(
        find.byType(EditableText).first,
      );
      expect(field.focusNode.hasFocus, isTrue);
      await settle(tester);
    });

    testWidgets('search results are not limited', (tester) async {
      final tracks = [
        for (var i = 0; i < 30; i++)
          fakeTrack('S$i', artist: 'Artist $i', album: 'Album $i', no: 1),
      ];
      await boot(tester, tracks: tracks);
      app.search('album');
      await tester.pump();
      final view = find.byType(CustomScrollView).first;
      for (var i = 0; i < 60 && find.text('Album 29').evaluate().isEmpty; i++) {
        await tester.drag(view, const Offset(0, -400));
        await tester.pump();
      }
      expect(
        find.text('Album 29'),
        findsWidgets,
        reason: 'all 30 albums are listed, not just 12',
      );
      await settle(tester);
    });
  });

  group('round 5', () {
    testWidgets(
      'L and Q open the panel; pressing again does nothing; the other key switches',
      (tester) async {
        final h = await boot(tester);
        await h.player.playList(h.lib.tracks, 0);
        await tester.pump();
        Future<void> key(LogicalKeyboardKey k) async {
          await tester.sendKeyEvent(k);
          await tester.pump(const Duration(milliseconds: 600));
        }

        await key(LogicalKeyboardKey.keyL);
        expect([app.nowPlayingOpen, app.npTab], [true, 'lyrics']);
        await key(LogicalKeyboardKey.keyL);
        expect(
          [app.nowPlayingOpen, app.npTab],
          [true, 'lyrics'],
          reason: 'pressing again does nothing',
        );
        await key(LogicalKeyboardKey.keyQ);
        expect([app.nowPlayingOpen, app.npTab], [true, 'queue']);
        await key(LogicalKeyboardKey.keyQ);
        expect([app.nowPlayingOpen, app.npTab], [true, 'queue']);
        await key(LogicalKeyboardKey.keyL);
        expect(app.npTab, 'lyrics');
        app.closeNowPlaying();
        await tester.pump(const Duration(milliseconds: 600));
        await key(LogicalKeyboardKey.keyQ);
        expect(
          [app.nowPlayingOpen, app.npTab],
          [true, 'queue'],
          reason: 'from the library Q opens the queue',
        );
        await settle(tester);
      },
    );

    Future<(Harness, ScrollPosition Function())> lyricsHarness(
      WidgetTester tester,
    ) async {
      final lines = [
        for (var i = 0; i < 30; i++)
          '[00:${(i * 2).toString().padLeft(2, '0')}.00]Line number $i has some words',
      ].join('\n');
      final t = fakeTrack('Song', dur: 120)..lyrics = lines;
      final h = await boot(tester, tracks: [t]);
      await h.player.playList([t], 0);
      await tester.pump();
      app.openNowPlaying('lyrics');
      await tester.pump(const Duration(milliseconds: 700));
      ScrollPosition pos() => tester
          .state<ScrollableState>(
            find.descendant(
              of: find.byType(LyricsPane),
              matching: find.byType(Scrollable),
            ),
          )
          .position;
      return (h, pos);
    }

    testWidgets(
      'moving to the next line scrolls monotonically (no overshoot, no snap back)',
      (tester) async {
        final (h, pos) = await lyricsHarness(tester);
        h.backends[0].emitPosition(const Duration(seconds: 20));
        await tester.pump();
        await tester.pumpAndSettle();
        final start = pos().pixels;
        h.backends[0].emitPosition(const Duration(seconds: 22));
        await tester.pump();
        final seen = <double>[start];
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          seen.add(pos().pixels);
        }
        for (var i = 1; i < seen.length; i++) {
          expect(
            seen[i],
            greaterThanOrEqualTo(seen[i - 1] - .01),
            reason: 'frame $i moved backwards: $seen',
          );
        }
        expect(seen.last, greaterThan(start));
        expect(
          seen.last,
          lessThan(start + 400),
          reason: 'moves about one line, not more',
        );
        await settle(tester);
      },
    );

    testWidgets(
      'scrolling the lyrics yourself is respected for a few seconds, then it glides back',
      (tester) async {
        final (h, pos) = await lyricsHarness(tester);
        h.backends[0].emitPosition(const Duration(seconds: 20));
        await tester.pump();
        await tester.pumpAndSettle();
        final home = pos().pixels;

        final mouse = TestPointer(1, PointerDeviceKind.mouse);
        await tester.sendEventToBinding(
          mouse.hover(tester.getCenter(find.byType(LyricsPane))),
        );
        await tester.sendEventToBinding(mouse.scroll(const Offset(0, -300)));
        await tester.pump();
        final scrolled = pos().pixels;
        expect(scrolled, lessThan(home), reason: 'the wheel scrolled up');

        h.backends[0].emitPosition(
          const Duration(seconds: 24),
        ); // next lines arrive
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(
          pos().pixels,
          closeTo(scrolled, 1),
          reason: 'not pulled back while the user is scrolling',
        );

        await tester.pump(const Duration(seconds: 4));
        await tester.pumpAndSettle();
        expect(
          pos().pixels,
          greaterThan(scrolled + 100),
          reason: 'glided back to the active line afterwards',
        );
        await settle(tester);
      },
    );

    testWidgets(
      'the scrollbar shows while the user scrolls, not while lyrics move by themselves',
      (tester) async {
        final (h, pos) = await lyricsHarness(tester);
        h.backends[0].emitPosition(const Duration(seconds: 20));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        RawScrollbar bar() =>
            tester.widget<RawScrollbar>(find.byType(RawScrollbar));
        expect(bar().thumbVisibility, isFalse);
        final mouse = TestPointer(1, PointerDeviceKind.mouse);
        await tester.sendEventToBinding(
          mouse.hover(tester.getCenter(find.byType(LyricsPane))),
        );
        await tester.sendEventToBinding(mouse.scroll(const Offset(0, 80)));
        await tester.pump();
        expect(bar().thumbVisibility, isTrue);
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        expect(
          bar().thumbVisibility,
          isFalse,
          reason: 'hides again after a moment',
        );
        expect(pos().pixels, isNonNegative);
        await settle(tester);
      },
    );
  });

  group('round 6', () {
    testWidgets(
      'the menu button is lined up with the navigation icons (open and collapsed)',
      (tester) async {
        await boot(tester);
        Future<void> check() async {
          await tester.pump(const Duration(milliseconds: 400));
          final menu = tester
              .getCenter(find.byKey(const ValueKey('sidebar-toggle')))
              .dx;
          final nav = tester
              .getCenter(
                find.descendant(
                  of: find.byKey(const ValueKey('nav-tracks')),
                  matching: find.byIcon(Icons.music_note),
                ),
              )
              .dx;
          final settings = tester
              .getCenter(
                find.descendant(
                  of: find.byKey(const ValueKey('nav-settings')),
                  matching: find.byIcon(Icons.settings_outlined),
                ),
              )
              .dx;
          expect(menu, closeTo(nav, .6));
          expect(settings, closeTo(nav, .6));
        }

        await check();
        await tester.tap(find.byKey(const ValueKey('sidebar-toggle')));
        await check();
        await settle(tester);
      },
    );

    testWidgets(
      'the flying cover/title/artist end exactly where the real ones are (no snap at the end)',
      (tester) async {
        final h = await boot(tester);
        await h.player.playList(h.lib.tracks, 0);
        await tester.pump();
        app.openNowPlaying();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        final overlay = tester.widget<FlightOverlay>(
          find.byType(FlightOverlay),
        );
        final target = overlay.to;
        await tester.pump(const Duration(milliseconds: 700));
        expect(find.byType(FlightOverlay), findsNothing);
        Rect real(String slot) => tester.getRect(
          find.byWidgetPredicate((w) => w is Probe && w.slot == slot),
        );
        for (final (name, want) in [
          ('npCover', target.cover),
          ('npTitle', target.title),
          ('npMeta', target.sub),
        ]) {
          final got = real(name);
          expect(got.center.dx, closeTo(want.center.dx, 1), reason: '$name x');
          expect(got.center.dy, closeTo(want.center.dy, 1), reason: '$name y');
          expect(got.width, closeTo(want.width, 1), reason: '$name width');
        }
        await settle(tester);
      },
    );
  });

  group('round 7', () {
    testWidgets(
      'Recently played / Most played: local files with when / how often, or everything Last.fm has when it is on',
      (tester) async {
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        int ago(Duration d) => nowMs - d.inMilliseconds;
        final tracks = [
          fakeTrack('Alpha', artist: 'Ann', album: 'One', no: 1)
            ..plays = 9
            ..lastPlayed = ago(const Duration(minutes: 10)),
          fakeTrack('Beta', artist: 'Bob', album: 'Two', no: 1)
            ..plays = 1
            ..lastPlayed = ago(const Duration(hours: 3)),
          fakeTrack('Gamma', artist: 'Cy', album: 'Three', no: 1),
        ];
        final h = await boot(tester, tracks: tracks);
        Future<void> open(String nav) async {
          await tester.tap(find.byKey(ValueKey(nav)));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
        }

        double y(String s) => tester.getTopLeft(find.text(s).first).dy;

        // ── Last.fm off / not connected: only local files, and when they were played ──
        await open('nav-recent');
        expect(
          find.text('Gamma'),
          findsNothing,
          reason: 'local history: only played tracks',
        );
        expect(find.byKey(const ValueKey('lastfm-refresh')), findsNothing);
        expect(find.text('10 min ago'), findsOneWidget);
        expect(find.text('3 h ago'), findsOneWidget);
        expect(y('Alpha'), lessThan(y('Beta')), reason: 'latest first');
        await h.player.playList([tracks[1]], 0);
        await tester.pump();
        expect(
          find.text('Now'),
          findsOneWidget,
          reason: 'the playing track says Now',
        );
        expect(find.text('3 h ago'), findsNothing);
        await open('nav-most');
        expect(find.text('9 plays'), findsOneWidget);
        expect(find.text('1 play'), findsOneWidget);
        await open('nav-recent');

        // ── connect (without network) and give it history ──
        final fm = app.lastfm;
        h.lib.cfgSet('lastfm.apiKey', 'K', notify: false);
        h.lib.cfgSet('lastfm.secret', 'S', notify: false);
        h.lib.cfgSet('lastfm.session', 'SK', notify: false);
        h.lib.cfgSet('lastfm.user', 'bob');
        final nowS = nowMs ~/ 1000;
        fm.recent = [
          FmEntry('Cy', 'Gamma', playedAt: nowS - 180),
          FmEntry('Ann', 'Alpha', playedAt: nowS - 7200),
          FmEntry('Cy', 'Gamma', playedAt: nowS - 9000),
          FmEntry(
            'Nobody',
            'Unknown',
            album: 'Elsewhere',
            playedAt: nowS - 2 * 86400,
          ),
          FmEntry('Bob', 'Beta', playedAt: nowS - 5 * 86400),
        ];
        fm.top = const [
          FmEntry('Cy', 'Gamma', playcount: 50),
          FmEntry('Bob', 'Beta', playcount: 3),
          FmEntry('Nobody', 'Unknown', playcount: 7, duration: 200),
        ];
        fm.historyAt = DateTime.now();
        fm.topAt = DateTime.now();
        app.notifyListeners();
        fm.notifyListeners();
        await tester.pump();
        expect(fm.historyActive, isTrue);
        expect(find.byKey(const ValueKey('lastfm-refresh')), findsOneWidget);
        expect(
          find.text('Gamma'),
          findsOneWidget,
          reason: 'listed from Last.fm although never played here',
        );
        expect(
          find.text('Unknown'),
          findsOneWidget,
          reason: 'listed although it is not in the library',
        );
        expect(find.text('Elsewhere'), findsOneWidget, reason: 'its album');
        expect(find.byIcon(Icons.cloud_outlined), findsOneWidget);
        expect(
          y('Gamma'),
          lessThan(y('Alpha')),
          reason: 'Last.fm order, deduped',
        );
        expect(y('Alpha'), lessThan(y('Unknown')));
        expect(find.text('3 min ago'), findsOneWidget);
        expect(
          find.text('10 min ago'),
          findsOneWidget,
          reason: 'Alpha: played here since Last.fm last heard of it',
        );
        expect(find.text('2 days ago'), findsOneWidget);
        expect(find.text('Now'), findsOneWidget, reason: 'Beta is playing');
        expect(find.text('5 days ago'), findsNothing);
        expect(
          find.text('4 tracks from Last.fm · 3 in your library'),
          findsOneWidget,
        );

        // what Last.fm says is playing right now
        fm.recent = [
          const FmEntry('Nobody', 'Unknown', nowPlaying: true, playedAt: 1),
          ...fm.recent,
        ];
        fm.notifyListeners();
        await tester.pump();
        expect(
          find.text('Now'),
          findsNWidgets(2),
          reason: 'Beta here, Unknown on Last.fm',
        );

        await open('nav-most');
        expect(y('Gamma'), lessThan(y('Beta')));
        expect(
          find.text('Alpha'),
          findsNothing,
          reason: 'not in the Last.fm top list',
        );
        expect(find.text('50 plays'), findsOneWidget);
        expect(find.text('3 plays'), findsOneWidget);
        expect(find.text('7 plays'), findsOneWidget);
        expect(find.text('Unknown'), findsOneWidget);
        expect(find.text('3:20'), findsOneWidget, reason: 'its length');

        // switch it off in Settings → local plays again
        fm.setUseHistory(false);
        await tester.pump();
        expect(find.byKey(const ValueKey('lastfm-refresh')), findsNothing);
        expect(find.text('Unknown'), findsNothing);
        expect(find.text('9 plays'), findsOneWidget);
        await settle(tester);
      },
    );
  });
}
