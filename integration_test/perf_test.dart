// Frame-time benchmark. Drives the real UI in profile mode on the real GPU with a copy of the library in
// $HARMONY_DATA, and writes build/raster times per scenario to $PERF_OUT.   Run: scripts/perf.sh
import 'dart:async';
import 'dart:developer' as dev;
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/core/artist_images.dart';
import 'package:harmony/core/i18n.dart';
import 'package:harmony/core/lastfm.dart';
import 'package:harmony/core/lastfm_data.dart' show ChartPeriod;
import 'package:harmony/core/library.dart';
import 'package:harmony/core/player.dart';
import 'package:harmony/core/storage.dart';
import 'package:harmony/main.dart';
import 'package:harmony/ui/app_state.dart';
import 'package:harmony/ui/warmup.dart';
import 'package:integration_test/integration_test.dart';
import 'package:vm_service/vm_service.dart' as vm;
import 'package:vm_service/vm_service_io.dart';

import '../test/helpers.dart' show FakeBackend;
import 'fake_lastfm_server.dart';

const _budget = 1000 / 60; // ms per frame at 60 Hz

double _pct(List<double> v, double p) {
  if (v.isEmpty) return 0;
  final s = [...v]..sort();
  return s[((s.length - 1) * p).round()];
}

class _Result {
  _Result(this.name, this.frames, this.ms);
  final String name;
  final List<ui.FrameTiming> frames;
  final int ms;

  /// The slowest frames (over the 60 Hz budget) with when they happened, relative to the scenario's first frame.
  String slowFrames() {
    if (frames.isEmpty) return '';
    int t(ui.FrameTiming f) =>
        f.timestampInMicroseconds(ui.FramePhase.vsyncStart);
    final t0 = t(frames.first);
    final slow = [
      for (final f in frames)
        if (f.buildDuration.inMicroseconds / 1000 > _budget ||
            f.rasterDuration.inMicroseconds / 1000 > _budget)
          f,
    ];
    slow.sort((a, b) => b.totalSpan.compareTo(a.totalSpan));
    return [
      for (final f in slow.take(4))
        '     slow frame at +${((t(f) - t0) / 1000).round()} ms: build ${(f.buildDuration.inMicroseconds / 1000).toStringAsFixed(1)} '
            'raster ${(f.rasterDuration.inMicroseconds / 1000).toStringAsFixed(1)} span ${(f.totalSpan.inMicroseconds / 1000).toStringAsFixed(1)}',
    ].join('\n');
  }

  String line() {
    final b = [for (final f in frames) f.buildDuration.inMicroseconds / 1000];
    final r = [for (final f in frames) f.rasterDuration.inMicroseconds / 1000];
    final worst = [
      for (var i = 0; i < b.length; i++) b[i] > r[i] ? b[i] : r[i],
    ];
    final slow = worst.where((w) => w > _budget).length;
    final bad = worst.where((w) => w > 2 * _budget).length;
    String f(double v) => v.toStringAsFixed(1).padLeft(5);
    final head =
        '${name.padRight(22)} frames=${frames.length.toString().padLeft(4)} '
        'build avg${f(b.isEmpty ? 0 : b.reduce((a, c) => a + c) / b.length)} p99${f(_pct(b, .99))} max${f(_pct(b, 1))} | '
        'raster avg${f(r.isEmpty ? 0 : r.reduce((a, c) => a + c) / r.length)} p99${f(_pct(r, .99))} max${f(_pct(r, 1))} | '
        '>16.7ms: ${slow.toString().padLeft(3)}  >33ms: ${bad.toString().padLeft(3)}';
    final detail = slowFrames();
    return detail.isEmpty ? head : '$head\n$detail';
  }
}

/// CPU sampling of the UI isolate (PERF_CPU=slug1,slug2): which Dart functions the isolate was busy in, in 50 ms steps.
/// The timeline's ring buffer loses the start of a scenario; the sampler does not.
class _Cpu {
  vm.VmService? svc;
  String? isolate;

  Future<void> connect() async {
    final info = await dev.Service.getInfo();
    final uri = info.serverWebSocketUri;
    if (uri == null) return;
    svc = await vmServiceConnectUri(uri.toString());
    isolate = dev.Service.getIsolateId(Isolate.current);
  }

  Future<int> now() async => (await svc!.getVMTimelineMicros()).timestamp!;

  Future<String> report(int from, int to) async {
    final cpu = await svc!.getCpuSamples(isolate!, from, to - from);
    final fns = cpu.functions ?? const [];
    String nameOf(int i) {
      final f = fns[i].function;
      if (f is vm.FuncRef) {
        final owner = f.owner;
        final cls = owner is vm.ClassRef ? '${owner.name}.' : '';
        return '$cls${f.name}';
      }
      return '${(f as dynamic).name}';
    }

    final samples = cpu.samples ?? const [];
    if (samples.isEmpty) return '   (no samples)';
    final t0 = samples.first.timestamp!;
    final out = StringBuffer(
      '   ${samples.length} samples over ${((samples.last.timestamp! - t0) / 1000).round()} ms\n',
    );
    // busy stretches: 50 ms bins with the functions that were on the stack most often
    final bins = <int, List<vm.CpuSample>>{};
    for (final s in samples) {
      bins.putIfAbsent(((s.timestamp! - t0) / 50000).floor(), () => []).add(s);
    }
    for (final k in bins.keys.toList()..sort()) {
      final b = bins[k]!;
      if (b.length < 12) continue; // < 25% busy
      final incl = <String, int>{}, self = <String, int>{};
      for (final s in b) {
        final stack = s.stack ?? const [];
        if (stack.isEmpty) continue;
        self.update(nameOf(stack.first), (v) => v + 1, ifAbsent: () => 1);
        for (final n in {for (final i in stack) nameOf(i)}) {
          incl.update(n, (v) => v + 1, ifAbsent: () => 1);
        }
      }
      String top(Map<String, int> m, int n) =>
          (m.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
              .take(n)
              .map((e) => '${e.key}(${e.value})')
              .join('  ');
      out.writeln('   +${k * 50} ms: ${b.length} samples');
      out.writeln('       self : ${top(self, 6)}');
      out.writeln(
        '       incl : ${top({for (final e in incl.entries)
          if (!_boring.hasMatch(e.key)) e.key: e.value}, 24)}',
      );
    }
    return out.toString();
  }

  static final _boring = RegExp(
    r'^(_MixinApplication|_rootRun|_CustomZone|_RawReceivePort|_runMicrotask|_startMicrotaskLoop|_runPendingImmediate|Element\.|ComponentElement|StatefulElement|StatelessElement|\w*RenderObjectElement|\[Native\]|_invoke|PipelineOwner|BuildOwner|LiveTestWidgets|<anonymous closure>|_drawFrame|_handleDrawFrame|_handleBeginFrame|_Timer|_Closure|Zone\.)',
  );
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets(
    'frame times',
    (tester) async {
      final out = StringBuffer();
      void log(String s) {
        out.writeln(s);
        // ignore: avoid_print
        print(s);
      }

      // ── app, like main() but with a fake audio backend ──
      if (Platform.environment['PERF_NOWARM'] != '1') {
        warmUpFirstScreenFonts();
        warmUpFonts();
      }
      final store = Store();
      await store.init();
      final lib = Library(store);
      await lib.load();
      lib.cfg['artistImagesOnline'] = false;
      final backends = <FakeBackend>[];
      final player = PlayerController(
        lib,
        factory: () {
          final b = FakeBackend();
          backends.add(b);
          return b;
        },
      );
      // A stand-in for Last.fm for the Charts scenarios (see the end of the run); the client is not connected to it until then.
      final withCharts = Platform.environment['PERF_CHARTS'] != '0';
      final fake = withCharts
          ? await startFakeLastFm(
              artists: [
                for (final g
                    in lib.artists.values.toList()..sort(
                      (a, b) => b.tracks.length.compareTo(a.tracks.length),
                    ))
                  g.name,
              ],
              albums: [for (final a in lib.albums.values) (a.artist, a.name)],
              tracks: [for (final t in lib.tracks) (t.artist, t.title)],
            )
          : null;
      app = AppState(store, lib, player)
        ..artistImages = ArtistImages(lib)
        ..lastfm = fake == null ? LastFm(lib) : LastFm(lib, baseUrl: fake.$1);
      String? last;
      player.addListener(() {
        if (player.current?.path != last) {
          last = player.current?.path;
          app.updateDynamicScheme();
        }
      });
      // Layout overflows and the like must not stop a run at an unusual window size: collect them and list them at the end.
      final errors = <String>{};
      FlutterError.onError = (d) =>
          errors.add(d.exceptionAsString().split('\n').take(2).join(' / '));
      final frames = <ui.FrameTiming>[];
      SchedulerBinding.instance.addTimingsCallback(frames.addAll);

      final root = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(key: root, child: const HarmonyApp()),
      );
      await tester.pump(const Duration(seconds: 2));
      final dpr = double.tryParse(Platform.environment['PERF_DPR'] ?? '');
      if (dpr != null) {
        // the real window is 2256x1504 px at scale 1.5: lay out at 1504x1002 logical px like it
        tester.view.devicePixelRatio = dpr;
        await tester.pump(const Duration(milliseconds: 500));
      }
      final view = tester.view;
      log('semantics enabled: ${SemanticsBinding.instance.semanticsEnabled}');
      log(
        'window ${view.physicalSize.width.round()}x${view.physicalSize.height.round()} px, '
        'dpr ${view.devicePixelRatio} (${(view.physicalSize.width / view.devicePixelRatio).round()}x${(view.physicalSize.height / view.devicePixelRatio).round()} logical), ${lib.tracks.length} tracks, ${lib.albums.length} albums, '
        '${lib.artists.length} artists',
      );

      Future<void> wait(int ms) => tester.pump(Duration(milliseconds: ms));

      // Screenshots (PERF_SHOTS=dir): how the app really renders, since nobody watches this off-screen window.
      final shotsDir = Platform.environment['PERF_SHOTS'];
      if (shotsDir != null) Directory(shotsDir).createSync(recursive: true);
      Future<void> shot(String name) async {
        if (shotsDir == null) return;
        await wait(900);
        final boundary =
            root.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: .6);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$shotsDir/$name.png')
            .writeAsBytesSync(bytes!.buffer.asUint8List());
        image.dispose();
      }

      // PERF_TRACE=slug1,slug2 (or "all"): also record a timeline with per-widget build/layout/paint events for those
      // scenarios (slower; for diagnosis). Whole-run traces are too big to hand to the driver, so pick a few.
      final traced = (Platform.environment['PERF_TRACE'] ?? '')
          .split(',')
          .where((e) => e.isNotEmpty)
          .toSet();
      if (traced.isNotEmpty) {
        debugProfileBuildsEnabled = true;
        // layout and paint events are 10x more numerous and overflow the timeline's ring buffer: opt in with PERF_TRACE_DEEP=1
        final deep = Platform.environment['PERF_TRACE_DEEP'] == '1';
        debugProfileLayoutsEnabled = deep;
        debugProfilePaintsEnabled = deep;
      }
      // A traced run keeps only the last ~950 ms of events: shorten the waits so the whole interesting part fits.
      final short = traced.isNotEmpty;
      final cap =
          int.tryParse(Platform.environment['PERF_TRACE_MS'] ?? '') ?? 450;
      int ms(int n) => short && n > cap ? cap : n;
      final cpuWanted = (Platform.environment['PERF_CPU'] ?? '')
          .split(',')
          .where((e) => e.isNotEmpty)
          .toSet();
      final cpu = _Cpu();
      if (cpuWanted.isNotEmpty) await cpu.connect();
      String slug(String n) => n
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
          .replaceAll(RegExp(r'^-|-$'), '');

      Future<void> scenario(String name, Future<void> Function() body) async {
        await wait(500);
        frames.clear();
        await wait(1300); // flush earlier timings
        frames.clear();
        final sw = Stopwatch()..start();
        final cpuOn =
            cpu.svc != null &&
            (cpuWanted.contains('all') || cpuWanted.contains(slug(name)));
        final cpuFrom = cpuOn ? await cpu.now() : 0;
        if (traced.contains('all') || traced.contains(slug(name))) {
          await binding.traceAction(
            body,
            streams: const ['Dart'],
            reportKey: 'trace-${slug(name)}',
          );
        } else {
          await body();
        }
        final ms = sw.elapsedMilliseconds;
        final cpuReport = cpuOn
            ? await cpu.report(cpuFrom, await cpu.now())
            : '';
        await wait(1500); // timings arrive in batches
        final r = _Result(name, [...frames], ms);
        log(r.line());
        if (cpuReport.isNotEmpty) log(cpuReport);
      }

      Future<void> goto(String key) async {
        await tester.tap(find.byKey(ValueKey(key)));
        await wait(ms(700));
      }

      Future<void> fling(Finder f, {int times = 4}) async {
        for (var i = 0; i < times; i++) {
          await tester.fling(f, const Offset(0, -700), 2600);
          await wait(1400);
        }
        for (var i = 0; i < times; i++) {
          await tester.fling(f, const Offset(0, 700), 2600);
          await wait(1400);
        }
      }

      // ── library pages ──
      await shot('01-tracks-light');
      await scenario(
        'tracks scroll',
        () => fling(find.byType(CustomScrollView).first),
      );
      await goto('nav-albums');
      await shot('02-albums-light');
      await scenario(
        'albums scroll',
        () => fling(find.byType(CustomScrollView).first),
      );
      await goto('nav-artists');
      await shot('03-artists-light');
      await scenario(
        'artists scroll',
        () => fling(find.byType(CustomScrollView).first),
      );
      await scenario('tab switches', () async {
        for (final k in [
          'nav-albums',
          'nav-tracks',
          'nav-artists',
          'nav-genres',
          'nav-tracks',
          'nav-albums',
          'nav-tracks',
        ].take(short ? 2 : 7)) {
          await goto(k);
          await wait(300);
        }
      });
      await goto('nav-genres');
      await shot('04-genres-light');
      await goto('nav-tracks');
      await scenario('sidebar toggle', () async {
        for (var i = 0; i < 4; i++) {
          await tester.tap(find.byKey(const ValueKey('sidebar-toggle')));
          await wait(900);
        }
      });
      await tester.tap(
        find.byKey(const ValueKey('sidebar-toggle')),
      ); // collapsed rail
      await shot('05-tracks-collapsed-rail');
      await tester.tap(find.byKey(const ValueKey('sidebar-toggle')));
      await wait(700);
      await goto('nav-settings');
      await shot('06-settings-top');
      await tester.drag(find.byType(ListView).first, const Offset(0, -1100));
      await shot('07-settings-mid');
      await tester.drag(find.byType(ListView).first, const Offset(0, 1100));
      await scenario(
        'settings scroll',
        () => fling(find.byType(ListView).first, times: 3),
      );
      await goto('nav-tracks');

      // ── playback ──
      final playlist = lib.tracks.take(300).toList();
      await tester.runAsync(() => player.playList(playlist, 100));
      await wait(800);
      Timer? clock;
      void startClock(int stepMs) {
        clock?.cancel();
        clock = Timer.periodic(const Duration(milliseconds: 100), (_) {
          final b = backends.last;
          b.emitPosition(b.at + Duration(milliseconds: stepMs));
        });
      }

      startClock(100);
      await shot('08-tracks-playing');
      await scenario('playing idle (bar)', () => wait(3000));
      await scenario('next track x4', () async {
        for (var i = 0; i < 4; i++) {
          await tester.runAsync(player.next);
          await wait(900);
        }
      });
      await scenario(
        'tracks scroll+playing',
        () => fling(find.byType(CustomScrollView).first, times: 2),
      );

      // ── Now playing ──
      final t = player.current!;
      final lrc = StringBuffer();
      for (var i = 0; i < 90; i++) {
        final s = i * 3;
        lrc.writeln(
          '[${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}.00] '
          'This is lyric line number $i and it is long enough to wrap onto a second line sometimes',
        );
      }
      lib.setLyrics(t, lrc.toString());
      app.npTab = 'lyrics';
      await scenario('open now playing', () async {
        app.openNowPlaying('lyrics');
        await wait(ms(1200));
      });
      await shot('09-np-lyrics');
      await scenario('np idle (frosty)', () => wait(3000));
      startClock(700); // a new lyric line about every 0.4 s
      await scenario('lyrics following', () => wait(6000));
      startClock(100);
      await scenario('lyrics user scroll', () async {
        for (var i = 0; i < 3; i++) {
          await tester.fling(
            find.byType(SingleChildScrollView).first,
            const Offset(0, -500),
            2000,
          );
          await wait(900);
        }
      });
      await scenario('np queue switch', () async {
        app.setNpTab('queue');
        await wait(ms(900));
      });
      await shot('10-np-queue');
      await scenario(
        'queue scroll',
        () => fling(find.byType(ReorderableListView), times: 2),
      );
      app.setNpTab('lyrics');
      await wait(600);
      await scenario('np next track x3', () async {
        for (var i = 0; i < (short ? 1 : 3); i++) {
          await tester.runAsync(player.next);
          await wait(ms(1200));
        }
      });
      await scenario('close now playing', () async {
        app.closeNowPlaying();
        await wait(ms(1200));
      });
      await scenario('audio panel open', () async {
        await tester.tap(find.byKey(const ValueKey('audio-panel-button')));
        await wait(700);
        await shot('11-audio-panel');
        await tester.tapAt(const Offset(20, 200));
        await wait(700);
      });
      await tester.tap(find.byKey(const ValueKey('lyrics-settings-button')));
      await shot('12-lyrics-settings');
      await tester.tapAt(const Offset(20, 200));
      await wait(600);
      await tester.tap(find.byKey(const ValueKey('audio-info-button')));
      await shot('13-audio-info');
      await tester.tapAt(const Offset(20, 200));
      await wait(600);
      // dark theme
      lib.cfgSet('theme', 'dark');
      await wait(800);
      await shot('14-tracks-dark');
      await goto('nav-albums');
      await shot('15-albums-dark');
      app.openNowPlaying('lyrics');
      await wait(1200);
      await shot('16-np-dark');
      app.closeNowPlaying();
      await wait(800);
      // light theme
      lib.cfgSet('theme', 'light');
      await wait(900);
      await shot('17-albums-light');
      await goto('nav-tracks');
      await shot('18-tracks-light');
      await goto('nav-settings');
      await shot('19-settings-light');
      await goto('nav-tracks');
      await tester.tap(find.byKey(const ValueKey('audio-panel-button')));
      await shot('20-audio-panel-light');
      clock?.cancel();

      // ── Charts and the report, with a big account's worth of replies from the stand-in ──
      if (fake != null) {
        await tester.tapAt(const Offset(20, 200)); // closes the audio panel
        await wait(600);
        app.lastfm.setKeys('KEY', 'shhh');
        lib.cfgSet('lastfm.session', 'SK123', notify: false);
        lib.cfgSet('lastfm.user', 'bob');
        lib.cfgSet('charts.mode', 'all', notify: false);
        lib.cfgSet('charts.period', 'month');
        // the report is as long as it is: wait for it to finish, at most this long
        Future<void> reportDone(int maxMs) async {
          for (var t = 0; t < maxMs; t += 250) {
            await wait(250);
            final r = app.charts.report;
            if (!r.loading && !r.scanning && t > 1000) return;
          }
        }

        await scenario('charts open', () async {
          await goto('nav-charts');
          await wait(ms(6000));
        });
        await shot('21-charts');
        await scenario(
          'charts list scroll',
          () =>
              fling(find.byKey(const ValueKey('panel-list-tracks')), times: 2),
        );
        await scenario('charts open artists', () async {
          await tester.tap(find.byKey(const ValueKey('panel-open-artists')));
          await wait(ms(1500));
        });
        await shot('22-charts-artists');
        await scenario(
          'charts artists scroll',
          () => fling(find.byType(CustomScrollView).first, times: 2),
        );
        await scenario('charts back', () async {
          await tester.tap(find.byKey(const ValueKey('charts-back')));
          await wait(ms(1500));
        });
        await scenario('charts year', () async {
          app.charts.select(period: ChartPeriod.year);
          await wait(ms(5000));
        });
        await scenario('details dialog', () async {
          await tester.tap(find.byKey(const ValueKey('panel-artists-info-1')));
          await wait(ms(1500));
          await shot('23-details');
          await tester.tap(find.byKey(const ValueKey('fminfo-explore')));
          await wait(ms(1500));
          await tester.tap(find.text(tr('fminfo.similar')));
          await wait(ms(1500));
          await shot('24-similar');
          await tester.tap(find.byKey(const ValueKey('fminfo-lists-close')));
          await wait(600);
          await tester.tap(find.byKey(const ValueKey('fminfo-close')));
          await wait(600);
        });
        await scenario('report open', () async {
          await tester.tap(find.byKey(const ValueKey('charts-report')));
          await reportDone(short ? 3000 : 90000);
        });
        await shot('25-report');
        await scenario(
          'report scroll',
          () => fling(find.byType(CustomScrollView).first, times: 3),
        );
        await scenario('report idle', () => wait(3000));
        fake.$2();
      }

      log(
        errors.isEmpty
            ? 'no framework errors'
            : 'FRAMEWORK ERRORS:\n  ${errors.join('\n  ')}',
      );
      final path = Platform.environment['PERF_OUT'];
      if (path != null) File(path).writeAsStringSync(out.toString());
    },
    semanticsEnabled: false,
    timeout: const Timeout(Duration(minutes: 15)),
  ); // semantics only cost frames when a screen reader is attached
}
