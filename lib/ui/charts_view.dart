import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;

import '../core/charts.dart';
import '../core/i18n.dart';
import '../core/lastfm.dart' show FmEntry;
import '../core/lastfm_data.dart';
import '../core/models.dart';
import 'app_state.dart';
import 'expressive.dart';
import 'lastfm_info.dart';
import 'report_view.dart';
import 'views.dart';
import 'widgets.dart';

const double _panelRowHeight = 60;

/// The header of a chart's card (see [_CardHeader]) has this height whether it has one line of text or two, so the card of
/// a panel and the card of the chart on the whole page are laid out alike.
const double _cardHeaderHeight = 60;

/// The height of the card of a panel; the card of a chart on the whole page is at least this tall.
double _cardHeight(BuildContext context) =>
    (MediaQuery.sizeOf(context).height - 260).clamp(380.0, 640.0);

/// Below this width the three charts sit one above the other, and the graph and the tags too.
const double _wideCharts = 1000;

const weekdayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

String _day(DateTime d) => '${monthAbbr[d.month - 1]} ${d.day}';

/// "Oct 12, 2026".
String fmtDate(DateTime d) => '${_day(d)}, ${d.year}';

/// The first and last day of a range: "Oct 1 – Oct 14, 2026".
String fmtRange(DateTime from, DateTime to) => from.year == to.year
    ? '${_day(from)} – ${fmtDate(to)}'
    : '${fmtDate(from)} – ${fmtDate(to)}';

/// The short name of a bar of the scrobble graph, for under it: "Mon 12" or "Oct 12" for a day, "Oct 12–14" for a few days,
/// "Oct" (with the year, if the graph spans years) for a month, "Oct–Dec" for a quarter, "2026" for a year.
String graphBarLabel(GraphBar b, {required int bars, bool withYear = false}) {
  final days = dayNumber(b.to) - dayNumber(b.from);
  final last = DateTime(b.to.year, b.to.month, b.to.day - 1);
  if (days <= 1) {
    return bars <= 8
        ? '${weekdayNames[b.from.weekday - 1]} ${b.from.day}'
        : _day(b.from);
  }
  if (b.from.day == 1 && b.to.day == 1) {
    final months = (b.to.year - b.from.year) * 12 + b.to.month - b.from.month;
    final m = monthAbbr[b.from.month - 1];
    if (months == 1) return withYear ? "$m '${b.from.year % 100}" : m;
    if (months == 3) return '$m–${monthAbbr[last.month - 1]}';
    if (months == 12) return '${b.from.year}';
  }
  return b.from.month == last.month
      ? '${_day(b.from)}–${last.day}'
      : '${_day(b.from)}–${_day(last)}';
}

/// What a bar covers, for its tooltip: "Mon, Oct 12" or "Sep 17 – Sep 19" (with years if they differ).
String graphBarTitle(GraphBar b) {
  final days = dayNumber(b.to) - dayNumber(b.from);
  final last = DateTime(b.to.year, b.to.month, b.to.day - 1);
  if (days <= 1) {
    return '${weekdayNames[b.from.weekday - 1]}, ${fmtDate(b.from)}';
  }
  return fmtRange(b.from, last);
}

/// What the library has for the rows of one chart: a file to play, an album or artist page to open.
class _Local {
  _Local(ChartKind kind, List<ChartRow> rows, this.rev) {
    final lib = app.lib;
    switch (kind) {
      case ChartKind.tracks:
        final entries = [for (final r in rows) FmEntry(r.artist, r.name)];
        final items = lib.historyItems(entries);
        final byEntry = {for (final it in items) it.entry: it.track};
        for (var i = 0; i < rows.length; i++) {
          final t = byEntry[entries[i]];
          if (t == null) continue;
          track[rows[i]] = t;
          if (!slot.containsKey(t.path)) {
            slot[t.path] = playable.length;
            playable.add(t);
          }
        }
      case ChartKind.albums:
        for (final r in rows) {
          final a = lib.albumExactly(r.artist, r.name);
          if (a != null) album[r] = a;
        }
      case ChartKind.artists:
        for (final r in rows) {
          final g = lib.artistNamed(r.name);
          if (g != null) artist[r] = g;
        }
    }
  }

  /// The state of the library this was made for (see [Library.dataRev]).
  final int rev;
  final playable = <Track>[];
  final slot = <String, int>{}; // path → index in [playable]
  final track = <ChartRow, Track>{};
  final album = <ChartRow, Album>{};
  final artist = <ChartRow, Group>{};

  static final _made = Expando<_Local>();

  /// What the library has for [data]'s rows. The page is built again for every step of a load, and the library does not change
  /// between them: it is made once for the rows and the library's state.
  static _Local of(ChartKind kind, ChartData? data) {
    if (data == null) return _Local(kind, const [], app.lib.dataRev);
    final have = _made[data];
    if (have != null && have.rev == app.lib.dataRev) return have;
    return _made[data] = _Local(kind, data.rows, app.lib.dataRev);
  }
}

/// The rows of a chart. A list asks its delegate whether to build its rows again whenever the page around it is built, which a
/// load does at every step (and the card of a chart that is growing does at every frame); these are built again only when what
/// they are made from ([inputs]) has changed.
class _TilesDelegate extends SliverChildBuilderDelegate {
  _TilesDelegate(this.inputs, super.builder, {required super.childCount});
  final Object inputs;

  @override
  bool shouldRebuild(covariant _TilesDelegate oldDelegate) =>
      inputs != oldDelegate.inputs;
}

/// Opens what the library has for a row, else the Last.fm details.
void _openRow(BuildContext context, ChartKind kind, ChartRow r, _Local local) {
  switch (kind) {
    case ChartKind.artists:
      final g = local.artist[r];
      g == null ? _details(context, kind, r) : app.go(Kind.artist, g.name);
    case ChartKind.albums:
      final a = local.album[r];
      a == null ? _details(context, kind, r) : app.go(Kind.album, a.key);
    case ChartKind.tracks:
      final t = local.track[r];
      t == null
          ? _details(context, kind, r)
          : app.player.playList(local.playable, local.slot[t.path]!);
  }
}

void _details(BuildContext context, ChartKind kind, ChartRow r) =>
    showLastFmDetails(
      context,
      artist: kind == ChartKind.artists ? r.name : r.artist,
      track: kind == ChartKind.tracks ? r.name : null,
      album: kind == ChartKind.albums ? r.name : null,
    );

/// The picture of a chart row: the library's own cover or artist picture when it has the entry, else the one Last.fm gave.
Widget chartCover(ChartKind kind, ChartRow row, double size) {
  switch (kind) {
    case ChartKind.artists:
      return NamedArtistArt(row.name, size: size);
    case ChartKind.albums:
      final a = app.lib.albumExactly(row.artist, row.name);
      return a != null && a.tracks.isNotEmpty
          ? CoverArt(a.tracks.first, size: size, radius: Shapes.md)
          : FmCover(row.image, size: size, radius: Shapes.md);
    case ChartKind.tracks:
      final t = app.lib
          .historyItems([FmEntry(row.artist, row.name)])
          .firstOrNull
          ?.track;
      return t != null
          ? CoverArt(t, size: size, radius: Shapes.md)
          : FmCover(row.image, size: size, radius: Shapes.md);
  }
}

String _kindTitle(ChartKind k) => tr(switch (k) {
  ChartKind.artists => 'nav.artists',
  ChartKind.albums => 'nav.albums',
  ChartKind.tracks => 'nav.tracks',
});

ChartsMode _modeOf(ChartKind k) => switch (k) {
  ChartKind.artists => ChartsMode.artists,
  ChartKind.albums => ChartsMode.albums,
  ChartKind.tracks => ChartsMode.tracks,
};

IconData _kindIcon(ChartKind k) => switch (k) {
  ChartKind.artists => Icons.person,
  ChartKind.albums => Icons.album,
  ChartKind.tracks => Icons.music_note,
};

/// "1,063 artists".
String _uniqueText(ChartKind k, int n) => tr(
  'count.${k.name.substring(0, k.name.length - 1)}',
  {'n': n},
).replaceFirst('$n', fmtInt(n));

/// Asks for the two days of a custom range. It opens ready for typing the dates in (the start date is selected, so "01/01/2010"
/// can be typed at once); the calendar button in its corner switches to picking them on a calendar.
Future<void> pickCustomRange(BuildContext context) async {
  final ch = app.charts;
  final reg = app.lastfm.stats?.registered;
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final first = reg == null
      ? DateTime(2002, 3, 1)
      : DateTime.fromMillisecondsSinceEpoch(reg * 1000);
  final cf = ch.customFrom, ct = ch.customTo;
  final r = await showDateRangePicker(
    context: context,
    firstDate: DateTime(first.year, first.month, first.day),
    lastDate: today,
    initialDateRange: DateTimeRange(
      start: cf ?? today.subtract(const Duration(days: 29)),
      end: ct ?? today,
    ),
    initialEntryMode: DatePickerEntryMode.input,
    helpText: tr('charts.custom.help'),
    saveText: tr('charts.custom.save'),
    // Flutter shows it over the whole window; a card is enough for a calendar
    builder: (context, child) => Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 700),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(Shapes.xl),
          child: child,
        ),
      ),
    ),
  );
  if (r != null) ch.setCustom(r.start, r.end);
}

/// The Charts page: your top artists, albums and tracks on Last.fm for a period or a range of days, side by side or one on
/// the whole page, how far each moved since the period before, the scrobbles over the period as a bar graph, the tags your
/// music carries, and a report of the period.
class ChartsView extends StatelessWidget {
  const ChartsView({super.key});

  @override
  Widget build(BuildContext context) {
    final fm = app.lastfm;
    if (!fm.connected) {
      return EmptyState(
        Icons.bar_chart,
        tr('charts.connect'),
        tr('charts.connect.desc'),
        tr('charts.connect.cta'),
        () => app.go(Kind.settings),
        const ValueKey('charts-connect'),
      );
    }
    final ch = app.charts;
    return ListenableBuilder(
      listenable: Listenable.merge([ch, app.lib]),
      builder: (context, _) => _page(context, ch),
    );
  }

  Widget _controls(BuildContext context, ChartsController ch) {
    final period = ch.period, span = ch.span;
    final report = ch.mode == ChartsMode.report;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 4, 24, 8),
      child: Wrap(
        spacing: 16,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          ConnectedButtonGroup<ChartPeriod>(
            segments: [
              for (final p in ChartPeriod.values)
                if (p != ChartPeriod.custom)
                  GroupSegment(p, tr('charts.period.${p.name}')),
              GroupSegment(
                ChartPeriod.custom,
                span.isCustom
                    ? fmtRange(span.from!, span.to!)
                    : tr('charts.period.custom'),
                icon: Icons.date_range,
              ),
            ],
            selected: period,
            onChanged: (p) => p == ChartPeriod.custom
                ? pickCustomRange(context)
                : ch.select(period: p),
          ),
          // one button, on while the report is shown; the artists, albums and tracks are opened from their own panels
          ConnectedButtonGroup<bool>(
            key: const ValueKey('charts-report'),
            segments: [
              GroupSegment(
                true,
                tr('charts.view.report'),
                icon: Icons.insights,
              ),
            ],
            selected: report,
            onChanged: (_) =>
                ch.select(mode: report ? ChartsMode.all : ChartsMode.report),
          ),
        ],
      ),
    );
  }

  Widget _page(BuildContext context, ChartsController ch) {
    final cs = Theme.of(context).colorScheme;
    final mode = ch.mode, kinds = ch.kinds;
    final busy =
        ch.chartLoading ||
        ch.graphLoading ||
        ch.tagsLoading ||
        ch.report.loading;
    final locals = {for (final k in kinds) k: _Local.of(k, ch.chartOf(k))};
    final span = ch.span;

    final overview = mode == ChartsMode.report
        ? null
        : Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
            child: LayoutBuilder(
              builder: (context, box) {
                final graph = RepaintBoundary(
                  child: _GraphCard(
                    span: span,
                    graph: ch.graph,
                    loading: ch.graphLoading,
                    error: ch.graphError,
                  ),
                );
                final tags = RepaintBoundary(
                  child: _TagCloud(
                    tags: ch.tags,
                    loading: ch.tagsLoading,
                    done: ch.tagsDone,
                    of: ch.tagsTotal,
                  ),
                );
                return box.maxWidth >= _wideCharts
                    ? SizedBox(
                        height: 250,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(flex: 3, child: graph),
                            const SizedBox(width: 12),
                            Expanded(flex: 2, child: tags),
                          ],
                        ),
                      )
                    : Column(
                        children: [
                          SizedBox(height: 250, child: graph),
                          const SizedBox(height: 12),
                          SizedBox(height: 200, child: tags),
                        ],
                      );
              },
            ),
          );

    final Widget content = switch (mode) {
      ChartsMode.report => SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
          child: ReportView(span: span),
        ),
      ),
      ChartsMode.all => SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
          child: _Panels(ch: ch, locals: locals),
        ),
      ),
      _ => _fullChart(context, ch, ch.fullKind!, locals[ch.fullKind!]!, cs),
    };
    return CustomScrollView(
      scrollCacheExtent: const ScrollCacheExtent.pixels(120),
      slivers: [
        SliverToBoxAdapter(
          child: PageHeader(
            tr('nav.charts'),
            subtitle: tr('charts.subtitle', {'user': app.lastfm.username}),
            actions: [
              OutlinedButton.icon(
                key: const ValueKey('charts-refresh'),
                onPressed: busy ? null : () => ch.load(force: true),
                icon: const Icon(Icons.refresh),
                label: Text(tr('charts.refresh')),
              ),
            ],
          ),
        ),
        SliverToBoxAdapter(child: _controls(context, ch)),
        // the graph and the tags change with the period (and are not there for the report); the content under them with the
        // view as well: each fades out and in by itself, the page around them stays
        _FadeThrough(
          id: overview == null ? 'none' : span.key,
          sliver: SliverToBoxAdapter(child: overview),
        ),
        _FadeThrough(
          id: '${mode.name}:${span.key}',
          instant: ch.quickSwitch,
          sliver: content,
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
    );
  }

  /// One chart on the whole page: the card of its panel, as wide as the page and as tall as its rows. It looks as the panel
  /// does once it has grown to the full width, so the page does not change when the panel hands over to it (or it to the
  /// panel when the chart is closed).
  Widget _fullChart(
    BuildContext context,
    ChartsController ch,
    ChartKind kind,
    _Local local,
    ColorScheme cs,
  ) {
    final data = ch.chartOf(kind);
    final rows = data?.rows ?? const <ChartRow>[];
    final top = rows.fold<int>(0, (m, r) => r.playcount > m ? r.playcount : m);
    final (head, tail) = _chartSummary(ch, kind, data);
    final height = _cardHeight(context);
    // a card with few rows is as tall as a panel anyway
    final spare =
        (height - _cardHeaderHeight - rows.length * _panelRowHeight - 8).clamp(
          0.0,
          height,
        );
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
      sliver: DecoratedSliver(
        key: ValueKey('chart-card-${kind.name}'),
        decoration: ShapeDecoration(
          color: cs.surfaceContainer,
          shape: Shapes.rect(Shapes.xl),
        ),
        sliver: SliverMainAxisGroup(
          slivers: [
            SliverToBoxAdapter(
              child: _CardHeader(
                key: const ValueKey('charts-back'),
                kind: kind,
                head: head,
                tail: tail,
                tailOpacity: 1,
                expanded: true,
                tooltip: tr('charts.back'),
                summaryKey: const ValueKey('charts-summary'),
                onTap: () => ch.select(mode: ChartsMode.all, quick: true),
              ),
            ),
            if (rows.isEmpty)
              SliverToBoxAdapter(
                child: SizedBox(
                  height: height - _cardHeaderHeight,
                  child: _PanelNote(
                    noteKey: const ValueKey('chart-note'),
                    loading: ch.chartLoadingOf(kind),
                    error: ch.chartErrorOf(kind),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(6, 0, 6, 8 + spare),
                sliver: SliverFixedExtentList(
                  itemExtent: _panelRowHeight,
                  delegate: _TilesDelegate(
                    (kind, data, local),
                    (c, i) => _ChartTile(
                      key: ValueKey('chart-row-$i'),
                      keyPrefix: 'chart',
                      compact: true,
                      kind: kind,
                      row: rows[i],
                      top: top,
                      showChange: data!.compared,
                      track: local.track[rows[i]],
                      album: local.album[rows[i]],
                      artist: local.artist[rows[i]],
                      onTap: () => _openRow(context, kind, rows[i], local),
                      onInfo: () => _details(context, kind, rows[i]),
                    ),
                    childCount: rows.length,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// What a chart's card says under its name: how many there are, and (in [tail], which comes after it) what the arrows
/// are compared with.
(String, String) _chartSummary(
  ChartsController ch,
  ChartKind kind,
  ChartData? data,
) => (
  data?.unique != null ? _uniqueText(kind, data!.unique!) : '',
  data != null && data.compared
      ? tr('charts.compared', {
          'before': ch.span.isCustom
              ? tr('charts.before.custom')
              : tr('charts.before', {
                  'period': tr('charts.period.${ch.period.name}'),
                }),
        })
      : '',
);

/// What the page shows [sliver] for the content [id], and fades it out and the new content in when [id] changes: the old
/// fades (130 ms) and sinks a little, then the new one fades in and rises (260 ms). With [instant] the content is swapped
/// at once (a chart that has just grown to fill the page, or shrunk back, is already on its way). With animations switched
/// off in the system the content is just swapped.
class _FadeThrough extends StatefulWidget {
  const _FadeThrough({
    required this.id,
    required this.sliver,
    this.instant = false,
  });
  final String id;
  final Widget sliver;
  final bool instant;

  @override
  State<_FadeThrough> createState() => _FadeThroughState();
}

class _FadeThroughState extends State<_FadeThrough>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    value: 1,
  );
  // set in initState: a late initializer would run at the first use, which is after the widget has changed
  late Widget _shown;
  late String _id;
  bool _leaving = false, _still = false;

  @override
  void initState() {
    super.initState();
    _shown = widget.sliver;
    _id = widget.id;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _show() {
    setState(() {
      _id = widget.id;
      _shown = widget.sliver;
    });
    _c.value = 0;
    _c.animateTo(
      1,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void didUpdateWidget(_FadeThrough old) {
    super.didUpdateWidget(old);
    if (_leaving) return; // the new content is taken when the old has faded
    if (widget.id == _id) {
      _shown = widget.sliver;
      return;
    }
    if (widget.instant || _still) {
      _id = widget.id;
      _shown = widget.sliver;
      return;
    }
    _leaving = true;
    _c
        .animateTo(
          0,
          duration: const Duration(milliseconds: 130),
          curve: Curves.easeIn,
        )
        .whenComplete(() {
          if (!mounted) return;
          _leaving = false;
          _show();
        });
  }

  @override
  Widget build(BuildContext context) => SliverFadeTransition(
    opacity: _c,
    sliver: AnimatedBuilder(
      animation: _c,
      child: _shown,
      builder: (context, child) => SliverPadding(
        padding: EdgeInsets.only(top: (1 - _c.value) * 14),
        sliver: child,
      ),
    ),
  );
}

/// The order of the panels, left to right.
const _panelOrder = [ChartKind.tracks, ChartKind.albums, ChartKind.artists];

/// The three charts side by side, each in a card that scrolls on its own. Clicking a card's header makes it grow to the
/// full width while the others shrink away and fade, and then the chart opens on the whole page; coming back, the card
/// shrinks from full width to its place again.
class _Panels extends StatefulWidget {
  const _Panels({required this.ch, required this.locals});
  final ChartsController ch;
  final Map<ChartKind, _Local> locals;

  @override
  State<_Panels> createState() => _PanelsState();
}

class _PanelsState extends State<_Panels> with SingleTickerProviderStateMixin {
  late final AnimationController _focus = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 380),
  );

  /// The card that fills the width, or is shrinking back from it; 0 is all three equal, 1 is that one alone.
  ChartKind? _kind;
  bool _opening = false, _still = false;

  /// Where each card's list is scrolled to (the chart on the whole page starts at the top).
  final _scroll = {for (final k in _panelOrder) k: ScrollController()};

  @override
  void initState() {
    super.initState();
    final back = widget.ch.takeReturning();
    if (back != null) {
      _kind = back;
      _focus.value = 1;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _still ? _focus.value = 0 : _focus.reverse();
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  }

  @override
  void dispose() {
    _focus.dispose();
    for (final c in _scroll.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _open(ChartKind k) async {
    if (_opening) return;
    _opening = true;
    setState(() => _kind = k);
    if (!_still) {
      // the chart on the whole page starts at its top: the card's list goes back there as the card grows, so nothing
      // jumps when the page takes over
      final list = _scroll[k]!;
      if (list.positions.length == 1 && list.offset > 0) {
        unawaited(
          list.animateTo(
            0,
            duration: _focus.duration!,
            curve: Curves.easeInOutCubicEmphasized,
          ),
        );
      }
      await _focus.forward();
    }
    if (!mounted) return;
    widget.ch.select(mode: _modeOf(k), quick: true);
  }

  @override
  Widget build(BuildContext context) {
    final h = _cardHeight(context);
    final ch = widget.ch;
    Widget panel(ChartKind k, double grown) {
      final data = ch.chartOf(k);
      final (head, tail) = _chartSummary(ch, k, data);
      return SizedBox(
        height: h,
        // on a layer of its own: a card that only fades, or a page that scrolls, does not paint it again
        child: RepaintBoundary(
          child: _ChartPanel(
            kind: k,
            data: data,
            head: head,
            tail: tail,
            grown: grown,
            loading: ch.chartLoadingOf(k),
            error: ch.chartErrorOf(k),
            local: widget.locals[k]!,
            scroll: _scroll[k]!,
            onOpen: () => _open(k),
          ),
        ),
      );
    }

    // The cards at rest: the same widgets all through the animation, so the ones that only fade are not built again with
    // every frame of it (only the card that grows is).
    final resting = {for (final k in _panelOrder) k: panel(k, 0)};

    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        final wide = w >= _wideCharts;
        final normal = (w - 24) / 3;
        return AnimatedBuilder(
          animation: _focus,
          builder: (context, _) {
            final t = Curves.easeInOutCubicEmphasized.transform(
              _focus.value.clamp(0.0, 1.0),
            );
            double lerp(double a, double b) => a + (b - a) * t;
            Widget one(ChartKind k) {
              final focused = k == _kind;
              final size = wide
                  ? (focused ? lerp(normal, w) : lerp(normal, 0))
                  : (focused ? h : lerp(h, 0));
              // a card that is going away keeps its own width and is cut off, and fades
              final laid = focused ? size : (wide ? normal : h);
              final inner = Opacity(
                opacity: focused ? 1 : 1 - t,
                child: focused ? panel(k, t) : resting[k],
              );
              return KeyedSubtree(
                key: ValueKey('panel-slot-${k.name}'),
                child: SizedBox(
                  width: wide ? size : null,
                  height: wide ? h : size,
                  child: ClipRect(
                    child: OverflowBox(
                      alignment: wide
                          ? Alignment.centerLeft
                          : Alignment.topCenter,
                      minWidth: wide ? laid : null,
                      maxWidth: wide ? laid : null,
                      minHeight: wide ? null : laid,
                      maxHeight: wide ? null : laid,
                      child: inner,
                    ),
                  ),
                ),
              );
            }

            final gap = 12 * (1 - t);
            final kids = [
              for (var i = 0; i < _panelOrder.length; i++) ...[
                if (i > 0)
                  SizedBox(width: wide ? gap : null, height: wide ? null : gap),
                one(_panelOrder[i]),
              ],
            ];
            return wide
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: kids,
                  )
                : Column(children: kids);
          },
        );
      },
    );
  }
}

class _ChartPanel extends StatelessWidget {
  const _ChartPanel({
    required this.kind,
    required this.data,
    required this.head,
    required this.tail,
    required this.grown,
    required this.loading,
    required this.error,
    required this.local,
    required this.scroll,
    required this.onOpen,
  });
  final ChartKind kind;
  final ChartData? data;

  /// What the header says under the name, and what it adds when the card is the whole page (see [_chartSummary]).
  final String head, tail;

  /// How far the card has grown to the full width, 0 to 1.
  final double grown;
  final bool loading;
  final String? error;
  final _Local local;
  final ScrollController scroll;

  /// Opens the chart on the whole page.
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final rows = data?.rows ?? const <ChartRow>[];
    final top = rows.fold<int>(0, (m, r) => r.playcount > m ? r.playcount : m);
    final Widget body = rows.isEmpty
        ? _PanelNote(
            noteKey: ValueKey('panel-note-${kind.name}'),
            loading: loading,
            error: error,
          )
        : ListView.custom(
            key: ValueKey('panel-list-${kind.name}'),
            controller: scroll,
            padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
            itemExtent: _panelRowHeight,
            childrenDelegate: _TilesDelegate(
              (kind, data, local),
              (c, i) => _ChartTile(
                key: ValueKey('panel-row-${kind.name}-$i'),
                keyPrefix: 'panel-${kind.name}',
                compact: true,
                kind: kind,
                row: rows[i],
                top: top,
                showChange: data!.compared,
                track: local.track[rows[i]],
                album: local.album[rows[i]],
                artist: local.artist[rows[i]],
                onTap: () => _openRow(context, kind, rows[i], local),
                onInfo: () => _details(context, kind, rows[i]),
              ),
              childCount: rows.length,
            ),
          );
    return Material(
      key: ValueKey('panel-${kind.name}'),
      color: cs.surfaceContainer,
      shape: Shapes.rect(Shapes.xl),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          _CardHeader(
            key: ValueKey('panel-open-${kind.name}'),
            kind: kind,
            head: head,
            tail: tail,
            tailOpacity: grown,
            expanded: grown > .5,
            tooltip: tr('charts.panel.open'),
            onTap: onOpen,
          ),
          Expanded(
            // the list takes the place of the spinner (or of the note) with a fade
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              layoutBuilder: (current, previous) => Stack(
                fit: StackFit.expand,
                children: [...previous, ?current],
              ),
              child: KeyedSubtree(
                key: ValueKey(
                  rows.isNotEmpty ? 'list' : (loading ? 'loading' : 'note'),
                ),
                child: body,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The top of the card of a chart, in its panel and on the whole page: the kind's icon, its name, what is in it, and the
/// way to grow or shrink the card. Both cards use this one, so the card looks the same when one hands over to the other.
/// [tailOpacity] fades in the [tail] of the summary as the panel grows; [expanded] shows the icon for shrinking back.
class _CardHeader extends StatelessWidget {
  const _CardHeader({
    super.key,
    required this.kind,
    required this.head,
    required this.tail,
    required this.tailOpacity,
    required this.expanded,
    required this.tooltip,
    required this.onTap,
    this.summaryKey,
  });
  final ChartKind kind;
  final String head, tail;
  final double tailOpacity;
  final bool expanded;
  final String tooltip;
  final VoidCallback onTap;
  final Key? summaryKey;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dim = TextStyle(color: cs.onSurfaceVariant, fontSize: 12);
    final both = [head, tail].where((t) => t.isNotEmpty).join(' · ');
    final shown = tail.isEmpty || tailOpacity >= 1 ? both : head;
    final Widget? summary = shown.isEmpty
        ? null
        : tail.isEmpty || tailOpacity <= 0 || tailOpacity >= 1
        ? Text(
            shown,
            key: summaryKey,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: dim,
          )
        : Text.rich(
            TextSpan(
              text: head,
              style: dim,
              children: [
                TextSpan(
                  text: head.isEmpty ? tail : ' · $tail',
                  style: dim.copyWith(
                    color: cs.onSurfaceVariant.withValues(
                      alpha: cs.onSurfaceVariant.a * tailOpacity,
                    ),
                  ),
                ),
              ],
            ),
            key: summaryKey,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.clip,
          );
    return Material(
      color: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(Shapes.xl)),
      ),
      child: InkWell(
        onTap: onTap,
        child: Tooltip(
          message: tooltip,
          child: SizedBox(
            height: _cardHeaderHeight,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 14, 0),
              child: Row(
                children: [
                  Icon(_kindIcon(kind), size: 20, color: cs.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _kindTitle(kind),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        ?summary,
                      ],
                    ),
                  ),
                  AnimatedSwitcher(
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 160),
                    child: Icon(
                      expanded ? Icons.close_fullscreen : Icons.open_in_full,
                      key: ValueKey(expanded),
                      size: 18,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What a card with no rows says: a spinner while the chart loads, else why it is empty.
class _PanelNote extends StatelessWidget {
  const _PanelNote({
    required this.noteKey,
    required this.loading,
    required this.error,
  });
  final Key noteKey;
  final bool loading;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: loading
          ? const LoadingShape(size: 32)
          : Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                error != null
                    ? tr('charts.error', {'msg': error})
                    : tr('charts.empty'),
                key: noteKey,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: error != null ? cs.error : cs.onSurfaceVariant,
                ),
              ),
            ),
    );
  }
}

/// A card: the scrobbles in the period as bars with the count above each and the time it covers below, and the total with
/// how it compares with the period before.
class _GraphCard extends StatelessWidget {
  const _GraphCard({
    required this.span,
    required this.graph,
    required this.loading,
    required this.error,
  });
  final ChartSpan span;
  final ScrobbleGraph? graph;
  final bool loading;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final g = graph;
    final peak = g?.peak ?? 0;
    final prev = g?.previousTotal;
    final change = g == null || prev == null || prev == 0
        ? null
        : ((g.total - prev) * 100 / prev).round();
    final withYear =
        g != null &&
        g.bars.length > 1 &&
        g.bars.first.from.year != g.bars.last.from.year;
    return Material(
      key: const ValueKey('charts-graph'),
      color: cs.surfaceContainer,
      shape: Shapes.rect(Shapes.xl),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Expanded(
                  child: Text(
                    tr('charts.scrobbles'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tt.titleMedium,
                  ),
                ),
                if (change != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: Text(
                      tr('charts.vsPrevious', {
                        'n': '${change > 0 ? '+' : ''}$change',
                      }),
                      key: const ValueKey('charts-vs'),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: change >= 0 ? accents[6] : cs.error,
                      ),
                    ),
                  ),
                if (g != null)
                  Text(
                    fmtInt(g.total),
                    key: const ValueKey('charts-total'),
                    style: tt.headlineSmall?.copyWith(color: cs.primary),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: g != null && g.bars.isNotEmpty
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < g.bars.length; i++)
                          Expanded(
                            child: Tooltip(
                              message: tr('charts.scrobbles.bar', {
                                'when': graphBarTitle(g.bars[i]),
                                'n': fmtInt(g.bars[i].count),
                              }),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 2,
                                ),
                                child: Column(
                                  children: [
                                    Expanded(
                                      child: LayoutBuilder(
                                        builder: (context, box) {
                                          // the count sits on top of its bar, which takes what height is left under it
                                          final room = box.maxHeight - 20;
                                          final barH = peak == 0
                                              ? 3.0
                                              : (g.bars[i].count / peak * room)
                                                    .clamp(3.0, room);
                                          final best =
                                              g.bars[i].count == peak &&
                                              peak > 0;
                                          return Align(
                                            alignment: Alignment.bottomCenter,
                                            child: Column(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                FittedBox(
                                                  fit: BoxFit.scaleDown,
                                                  child: Text(
                                                    fmtInt(g.bars[i].count),
                                                    key: ValueKey(
                                                      'graph-count-$i',
                                                    ),
                                                    style: TextStyle(
                                                      fontSize: 12,
                                                      fontWeight: best
                                                          ? FontWeight.w700
                                                          : FontWeight.w500,
                                                      color: best
                                                          ? cs.primary
                                                          : cs.onSurface,
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(height: 2),
                                                TweenAnimationBuilder<double>(
                                                  // a bar grows to its height (and moves to a new one)
                                                  tween: Tween(
                                                    begin: 0,
                                                    end: barH,
                                                  ),
                                                  duration: const Duration(
                                                    milliseconds: 420,
                                                  ),
                                                  curve: Curves.easeOutCubic,
                                                  builder:
                                                      (context, h, child) =>
                                                          SizedBox(
                                                            height: h,
                                                            width:
                                                                double.infinity,
                                                            child: child,
                                                          ),
                                                  child: DecoratedBox(
                                                    key: ValueKey(
                                                      'graph-bar-$i',
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color: best
                                                          ? cs.primary
                                                          : cs.primary
                                                                .withValues(
                                                                  alpha: .45,
                                                                ),
                                                      borderRadius:
                                                          const BorderRadius.vertical(
                                                            top:
                                                                Radius.circular(
                                                                  Shapes.sm,
                                                                ),
                                                            bottom:
                                                                Radius.circular(
                                                                  Shapes.xs,
                                                                ),
                                                          ),
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    SizedBox(
                                      height: 16,
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          graphBarLabel(
                                            g.bars[i],
                                            bars: g.bars.length,
                                            withYear: withYear,
                                          ),
                                          key: ValueKey('graph-label-$i'),
                                          style: TextStyle(
                                            color: cs.onSurfaceVariant,
                                            fontSize: 11,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    )
                  : Center(
                      child: loading
                          ? const LoadingShape(size: 28)
                          : Text(
                              error == null
                                  ? ''
                                  : tr('charts.graph.error', {'msg': error}),
                              key: const ValueKey('charts-graph-error'),
                              style: TextStyle(color: cs.error, fontSize: 12),
                            ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The tags your music carries (made from the tags of the artists you played most), as a cloud: the more weight a tag has,
/// the bigger it is. A tag that is also a genre in the library opens that genre; the others open Last.fm's page for it.
class _TagCloud extends StatelessWidget {
  const _TagCloud({
    required this.tags,
    required this.loading,
    required this.done,
    required this.of,
  });
  final List<FmTag>? tags;
  final bool loading;
  final int done, of;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final shown = (tags ?? const <FmTag>[]).take(30).toList();
    final hi = shown.fold<int>(0, (m, t) => t.count > m ? t.count : m);
    final lo = shown.fold<int>(hi, (m, t) => t.count < m ? t.count : m);
    final colors = [cs.primary, cs.secondary, cs.tertiary];
    return Material(
      key: const ValueKey('charts-tags'),
      color: cs.surfaceContainer,
      shape: Shapes.rect(Shapes.xl),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(tr('charts.tags'), style: tt.titleMedium)),
                if (loading)
                  Text(
                    of == 0
                        ? tr('charts.loading')
                        : tr('charts.tags.reading', {'done': done, 'of': of}),
                    key: const ValueKey('charts-tags-progress'),
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                  ),
              ],
            ),
            Text(
              tr('charts.tags.desc'),
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: shown.isEmpty
                  ? Center(
                      child: loading
                          ? const LoadingShape(size: 28)
                          : Text(
                              tr('charts.tags.none'),
                              key: const ValueKey('charts-tags-none'),
                              style: TextStyle(color: cs.onSurfaceVariant),
                            ),
                    )
                  : SingleChildScrollView(
                      child: Wrap(
                        spacing: 14,
                        runSpacing: 2,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          for (var i = 0; i < shown.length; i++)
                            InkWell(
                              key: ValueKey('charts-tag-${shown[i].name}'),
                              borderRadius: BorderRadius.circular(Shapes.sm),
                              onTap: () {
                                final g = app.lib.genreNamed(shown[i].name);
                                g != null
                                    ? app.go(Kind.genre, g)
                                    : openUrl(
                                        'https://www.last.fm/tag/${Uri.encodeComponent(shown[i].name).replaceAll('%20', '+')}',
                                      );
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 2,
                                  vertical: 2,
                                ),
                                child: Text(
                                  shown[i].name,
                                  style: TextStyle(
                                    fontSize: hi == lo
                                        ? 16
                                        : 12 +
                                              14 *
                                                  (shown[i].count - lo) /
                                                  (hi - lo),
                                    fontWeight: FontWeight.w600,
                                    color: colors[i % colors.length],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One place in a chart: rank (with how far it moved), picture, name, a bar of its share of the top entry's plays, and
/// the plays. Tapping opens what the library has for it, else the Last.fm details; the "i" button always shows those.
/// [compact] is the narrower layout of the side-by-side panels; [keyPrefix] tells the rows of the lists apart.
class _ChartTile extends StatelessWidget {
  const _ChartTile({
    super.key,
    required this.kind,
    required this.row,
    required this.top,
    required this.showChange,
    required this.onTap,
    required this.onInfo,
    this.keyPrefix = 'chart',
    this.compact = false,
    this.track,
    this.album,
    this.artist,
  });
  final ChartKind kind;
  final ChartRow row;
  final int top;
  final bool showChange, compact;
  final String keyPrefix;
  final Track? track;
  final Album? album;
  final Group? artist;
  final VoidCallback onTap, onInfo;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dim = TextStyle(color: cs.onSurfaceVariant, fontSize: 12);
    final pic = compact ? 38.0 : 44.0;
    final Widget cover = switch (kind) {
      ChartKind.artists =>
        artist != null && artist!.tracks.isNotEmpty
            ? ArtistArt(artist!, size: pic)
            : NamedArtistArt(row.name, size: pic),
      ChartKind.albums =>
        album != null && album!.tracks.isNotEmpty
            ? CoverArt(album!.tracks.first, size: pic, radius: Shapes.md)
            : FmCover(row.image, size: pic, radius: Shapes.md),
      ChartKind.tracks =>
        track != null
            ? CoverArt(track, size: pic, radius: Shapes.md)
            : FmCover(row.image, size: pic, radius: Shapes.md),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Material(
        color: Colors.transparent,
        shape: Shapes.rect(Shapes.lgPlus),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: compact ? 4 : 8),
            child: Row(
              children: [
                SizedBox(
                  width: compact ? 40 : 48,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        '${row.rank}',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: cs.onSurface,
                        ),
                      ),
                      if (showChange) _Change(row, keyPrefix: keyPrefix),
                    ],
                  ),
                ),
                SizedBox(width: compact ? 4 : 8),
                cover,
                SizedBox(width: compact ? 10 : 14),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        row.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w500),
                      ),
                      if (row.artist.isNotEmpty)
                        Text(
                          row.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: dim,
                        ),
                      const SizedBox(height: 4),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: LinearProgressIndicator(
                          key: ValueKey('$keyPrefix-bar-${row.rank}'),
                          value: top == 0 ? 0 : row.playcount / top,
                          minHeight: 4,
                          backgroundColor: cs.surfaceContainerHighest,
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(width: compact ? 8 : 12),
                SizedBox(
                  width: compact ? 56 : 84,
                  child: Text(
                    fmtInt(row.playcount),
                    textAlign: TextAlign.right,
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                ),
                InkResponse(
                  key: ValueKey('$keyPrefix-info-${row.rank}'),
                  radius: 18,
                  onTap: onInfo,
                  child: Tooltip(
                    message: tr('menu.lastfm'),
                    child: Padding(
                      padding: EdgeInsets.all(compact ? 6 : 10),
                      child: Icon(
                        Icons.info_outline,
                        size: 20,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// How far an entry moved since the period before: an arrow and the places, "New", or a dash for the same place.
class _Change extends StatelessWidget {
  const _Change(this.row, {required this.keyPrefix});
  final ChartRow row;
  final String keyPrefix;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final key = ValueKey('$keyPrefix-change-${row.rank}');
    if (row.isNew) {
      return Text(
        tr('charts.new').toUpperCase(),
        key: key,
        style: TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.w800,
          letterSpacing: .5,
          color: cs.primary,
        ),
      );
    }
    final c = row.change;
    if (c == null) return const SizedBox.shrink();
    if (c == 0) {
      return Icon(Icons.remove, key: key, size: 14, color: cs.onSurfaceVariant);
    }
    final color = c > 0 ? accents[6] : cs.error;
    return Row(
      key: key,
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          c > 0 ? Icons.arrow_drop_up : Icons.arrow_drop_down,
          size: 18,
          color: color,
        ),
        Text(
          '${c.abs()}',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
      ],
    );
  }
}
