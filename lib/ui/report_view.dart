import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../core/i18n.dart';
import '../core/lastfm_data.dart';
import '../core/report.dart';
import 'app_state.dart';
import 'charts_view.dart' show chartCover, fmtDate, graphBarLabel, weekdayNames;
import 'expressive.dart';
import 'widgets.dart';

/// "40 days, 1 hour", "5 h 12 min" or "7 min".
String fmtSpan(double seconds) {
  final s = seconds.round();
  final d = s ~/ 86400, h = (s % 86400) ~/ 3600, m = (s % 3600) ~/ 60;
  String n(int v, String one, String many) => '$v ${v == 1 ? one : many}';
  if (d > 0) return '${n(d, 'day', 'days')}, ${n(h, 'hour', 'hours')}';
  if (h > 0) return '$h h $m min';
  return '$m min';
}

/// How much [now] is more (or less) than [before], in whole percent; null when there is nothing to compare with.
int? percentChange(int? now, int? before) =>
    now == null || before == null || before == 0
    ? null
    : ((now - before) * 100 / before).round();

const _weekdayFull = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

String _dayText(int dayNumber) => fmtDate(DateTime.utc(1970, 1, 1 + dayNumber));

/// "5:00pm".
String _hour(int h) {
  final h12 = h % 12 == 0 ? 12 : h % 12;
  return '$h12:00${h < 12 ? 'am' : 'pm'}';
}

/// The report of the period in the manner of Last.fm's year in music: the scrobbles over the period against the period
/// before, the top and new artists, albums and tracks, when you listen, the tags over time, the listening fingerprint, quick
/// facts. What the Last.fm API cannot tell is left out; see the note at the bottom.
class ReportView extends StatelessWidget {
  const ReportView({super.key, required this.span});
  final ChartSpan span;

  @override
  Widget build(BuildContext context) {
    final rc = app.charts.report;
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: rc,
      builder: (context, _) {
        final rd = rc.of(span);
        final days = rc.daysOf(span);
        final calendarDays = rc.calendarDaysOf(span);
        final errors = rc.errorsOf(span);
        return LayoutBuilder(
          builder: (context, box) {
            final wide = box.maxWidth >= 900;
            // two cards side by side on a wide page, one above the other on a narrow one
            Widget two(Widget a, Widget b, {int flexA = 1, int flexB = 1}) =>
                wide
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: flexA, child: a),
                      const SizedBox(width: 12),
                      Expanded(flex: flexB, child: b),
                    ],
                  )
                : Column(children: [a, const SizedBox(height: 12), b]);
            // Every card paints on a layer of its own: the page is one long column, and without them everything on it would be
            // painted again each time any of it changes, or it scrolls.
            Widget own(Widget card) => RepaintBoundary(child: card);
            final kinds = [
              for (final k in ChartKind.values)
                own(_KindCard(kind: k, rd: rd, loading: rc.loading)),
            ];
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (rc.loading && rc.stage != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      key: const ValueKey('report-stage'),
                      children: [
                        const LoadingShape(size: 18),
                        const SizedBox(width: 10),
                        Text(
                          tr('report.stage', {'what': rc.stage}),
                          style: TextStyle(color: cs.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                if (errors.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      tr('report.error', {'msg': errors.first}),
                      key: const ValueKey('report-error'),
                      style: TextStyle(color: cs.error, fontSize: 12),
                    ),
                  ),
                own(_Overview(rd: rd, days: days, loading: rc.loading)),
                const SizedBox(height: 12),
                wide
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (var i = 0; i < kinds.length; i++) ...[
                            if (i > 0) const SizedBox(width: 12),
                            Expanded(child: kinds[i]),
                          ],
                        ],
                      )
                    : Column(
                        children: [
                          for (var i = 0; i < kinds.length; i++) ...[
                            if (i > 0) const SizedBox(height: 12),
                            kinds[i],
                          ],
                        ],
                      ),
                own(_DidYouKnow(rd: rd)),
                const SizedBox(height: 12),
                own(_ScanBar(span: span, rc: rc, rd: rd)),
                const SizedBox(height: 12),
                two(
                  _Weekly(rd: rd, scanning: rc.scanning),
                  _Clock(rd: rd, scanning: rc.scanning),
                ),
                const SizedBox(height: 12),
                _TagsCard(rd: rd, loading: rc.loading),
                const SizedBox(height: 12),
                two(
                  _Ratio(rd: rd),
                  _Fingerprint(rd: rd, days: calendarDays),
                  flexA: 2,
                  flexB: 3,
                ),
                const SizedBox(height: 12),
                own(_Facts(rd: rd, days: days, calendarDays: calendarDays)),
                if (rd?.scan != null && days <= 400) ...[
                  const SizedBox(height: 12),
                  _DailyCard(scan: rd!.scan!, span: span),
                ],
                const SizedBox(height: 16),
                const _Missing(),
              ],
            );
          },
        );
      },
    );
  }
}

/// A card with a title (and a line under it saying what it shows).
class _Card extends StatelessWidget {
  const _Card({
    required this.cardKey,
    required this.title,
    required this.child,
    this.desc,
  });
  final String cardKey;
  final String title;
  final String? desc;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return RepaintBoundary(
      child: Material(
        key: ValueKey(cardKey),
        color: cs.surfaceContainer,
        shape: Shapes.rect(Shapes.xl),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                ],
              ),
              if (desc != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    desc!,
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                  ),
                ),
              const SizedBox(height: 12),
              child,
            ],
          ),
        ),
      ),
    );
  }
}

Widget _wait(bool loading, ColorScheme cs, {String? text}) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 12),
  child: Center(
    child: loading
        ? const LoadingShape(size: 28)
        : Text(text ?? '–', style: TextStyle(color: cs.onSurfaceVariant)),
  ),
);

/// "+12%" with an arrow, green when up and red when down; [text] replaces the number ("+1" for a count).
class _Delta extends StatelessWidget {
  const _Delta(this.change, {this.text, this.color});
  final num change;
  final String? text;
  final Color? color;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c =
        color ??
        (change == 0
            ? cs.onSurfaceVariant
            : change > 0
            ? accents[6]
            : cs.error);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          change == 0
              ? Icons.remove
              : change > 0
              ? Icons.arrow_upward
              : Icons.arrow_downward,
          size: 14,
          color: c,
        ),
        const SizedBox(width: 2),
        Flexible(
          child: Text(
            text ?? '${change.abs()}%',
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: c,
            ),
          ),
        ),
      ],
    );
  }
}

// ───────────── overview ─────────────

/// The scrobbles of the period as one big number and as bars, each slice of the period next to the matching slice of the
/// period before.
class _Overview extends StatelessWidget {
  const _Overview({
    required this.rd,
    required this.days,
    required this.loading,
  });
  final ReportData? rd;
  final int days;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final n = rd?.scrobbles;
    final g = rd?.graph;
    final change = percentChange(n, rd?.previousScrobbles);
    final on = cs.onPrimaryContainer;
    final head = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (change != null)
          Row(
            key: const ValueKey('report-scrobbles-vs'),
            children: [
              _Delta(
                change,
                color: on,
                text: tr('report.vs', {'n': '${change > 0 ? '+' : ''}$change'}),
              ),
            ],
          ),
        const SizedBox(height: 6),
        if (n == null)
          _wait(loading, cs)
        else ...[
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              tr('charts.scrobbles.total', {'n': fmtInt(n)}),
              key: const ValueKey('report-scrobbles-n'),
              style: tt.displaySmall?.copyWith(
                color: on,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          Text(
            tr('report.perDay', {'n': (n / days).round()}),
            style: TextStyle(color: on.withValues(alpha: .7), fontSize: 12),
          ),
        ],
      ],
    );
    final chart = g == null || g.bars.isEmpty
        ? SizedBox(height: 120, child: _wait(loading, cs))
        : Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (g.previous != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _LegendDot(on, tr('report.legend.now'), color: on),
                      const SizedBox(width: 14),
                      _LegendDot(
                        on,
                        tr('report.legend.before'),
                        color: on.withValues(alpha: .35),
                      ),
                    ],
                  ),
                ),
              SizedBox(
                height: 150,
                child: _PairBars(
                  keyPrefix: 'report-bar',
                  labels: [
                    for (final b in g.bars)
                      graphBarLabel(
                        b,
                        bars: g.bars.length,
                        withYear:
                            g.bars.first.from.year != g.bars.last.from.year,
                      ),
                  ],
                  values: [for (final b in g.bars) b.count],
                  previous: g.previous,
                  color: on,
                  textColor: on,
                ),
              ),
            ],
          );
    return Material(
      key: const ValueKey('report-overview'),
      color: cs.primaryContainer,
      shape: Shapes.rect(Shapes.xl),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: LayoutBuilder(
          builder: (context, box) => box.maxWidth >= 640
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(flex: 2, child: head),
                    const SizedBox(width: 28),
                    Expanded(flex: 3, child: chart),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [head, const SizedBox(height: 18), chart],
                ),
        ),
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot(this.text, this.label, {required this.color});
  final Color text, color;
  final String label;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
      const SizedBox(width: 6),
      Text(label, style: TextStyle(color: text, fontSize: 12)),
    ],
  );
}

/// Bars with their labels under them, and the count above each: one for each slice, with a second, fainter one next to it
/// where [previous] has a figure (the period before). The highest of [values] can be [highlight]ed.
class _PairBars extends StatelessWidget {
  const _PairBars({
    required this.keyPrefix,
    required this.labels,
    required this.values,
    required this.color,
    required this.textColor,
    this.previous,
    this.highlight,
  });
  final String keyPrefix;
  final List<String> labels;
  final List<int> values;
  final List<int>? previous;
  final Color color, textColor;
  final int? highlight;

  @override
  Widget build(BuildContext context) {
    var peak = 0;
    for (final v in values) {
      if (v > peak) peak = v;
    }
    for (final v in previous ?? const <int>[]) {
      if (v > peak) peak = v;
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < values.length; i++)
          Expanded(
            child: Tooltip(
              message: [
                '${labels[i]}: ${fmtInt(values[i])}',
                if (previous != null && i < previous!.length)
                  tr('report.ratio.before', {'n': fmtInt(previous![i])}),
              ].join(' · '),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Column(
                  children: [
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, box) {
                          final room = box.maxHeight - 18;
                          double h(int v) => peak == 0
                              ? 2
                              : (v / peak * room).clamp(
                                  2.0,
                                  math.max(2.0, room),
                                );
                          final hot = highlight == i;
                          return Align(
                            alignment: Alignment.bottomCenter,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    fmtInt(values[i]),
                                    key: ValueKey('$keyPrefix-count-$i'),
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: hot
                                          ? FontWeight.w800
                                          : FontWeight.w500,
                                      color: textColor,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    _Bar(
                                      key: ValueKey('$keyPrefix-$i'),
                                      height: h(values[i]),
                                      color: hot
                                          ? color
                                          : color.withValues(
                                              alpha: previous == null ? .75 : 1,
                                            ),
                                    ),
                                    if (previous != null &&
                                        i < previous!.length) ...[
                                      const SizedBox(width: 2),
                                      _Bar(
                                        key: ValueKey('$keyPrefix-before-$i'),
                                        height: h(previous![i]),
                                        color: color.withValues(alpha: .35),
                                      ),
                                    ],
                                  ],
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
                          labels[i],
                          style: TextStyle(
                            color: textColor.withValues(alpha: .75),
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
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({super.key, required this.height, required this.color});
  final double height;
  final Color color;
  @override
  Widget build(BuildContext context) => Flexible(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 22, minWidth: 3),
      // a bar grows to its height (and moves to a new one)
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: height),
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic,
        builder: (context, h, child) =>
            SizedBox(height: h, width: double.infinity, child: child),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: color,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(Shapes.xs),
            ),
          ),
        ),
      ),
    ),
  );
}

// ───────────── artists, albums, tracks ─────────────

Color _kindColor(ColorScheme cs, ChartKind k) => switch (k) {
  ChartKind.artists => cs.primaryContainer,
  ChartKind.albums => cs.tertiaryContainer,
  ChartKind.tracks => cs.secondaryContainer,
};

Color _onKindColor(ColorScheme cs, ChartKind k) => switch (k) {
  ChartKind.artists => cs.onPrimaryContainer,
  ChartKind.albums => cs.onTertiaryContainer,
  ChartKind.tracks => cs.onSecondaryContainer,
};

/// One kind: a coloured header with how many were played (and how that compares with the period before, and the plays of
/// the most played as little bars), the most played one, the four after it, and how much of it was new.
class _KindCard extends StatelessWidget {
  const _KindCard({
    required this.kind,
    required this.rd,
    required this.loading,
  });
  final ChartKind kind;
  final ReportData? rd;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final f = rd?.kinds[kind];
    final n = f?.unique;
    final k = kind.name;
    final on = _onKindColor(cs, kind);
    final change = percentChange(n, f?.previousUnique);
    final dim = TextStyle(color: cs.onSurfaceVariant, fontSize: 12);
    String entry(ChartRow r) => r.name;
    final top = f?.top;
    final header = Material(
      color: _kindColor(cs, kind),
      shape: Shapes.rect(Shapes.xl),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr(switch (kind) {
                      ChartKind.artists => 'nav.artists',
                      ChartKind.albums => 'nav.albums',
                      ChartKind.tracks => 'nav.tracks',
                    }),
                    style: TextStyle(color: on, fontWeight: FontWeight.w600),
                  ),
                  if (n == null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: loading
                          ? LoadingShape(size: 24, color: on)
                          : Text('–', style: TextStyle(color: on)),
                    )
                  else
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              fmtInt(n),
                              key: ValueKey('report-$k-n'),
                              style: tt.headlineMedium?.copyWith(
                                color: on,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                        if (change != null) ...[
                          const SizedBox(width: 10),
                          KeyedSubtree(
                            key: ValueKey('report-$k-vs'),
                            child: _Delta(change, color: on),
                          ),
                        ],
                      ],
                    ),
                ],
              ),
            ),
            if (f != null && f.spark.isNotEmpty) _Spark(f.spark, color: on),
          ],
        ),
      ),
    );
    final hero = top == null
        ? null
        : Padding(
            padding: const EdgeInsets.fromLTRB(4, 14, 4, 4),
            child: SizedBox(
              height: 88,
              child: Row(
                children: [
                  chartCover(kind, top, 76),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _Badge(tr('report.top.$k'), _kindColor(cs, kind), on),
                        const SizedBox(height: 6),
                        Text(
                          '#1 ${entry(top)}',
                          key: ValueKey('report-$k-top'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: tt.titleMedium,
                        ),
                        if (top.artist.isNotEmpty)
                          Text(
                            top.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: dim,
                          ),
                        Text(
                          tr('report.plays', {'n': fmtInt(top.playcount)}),
                          style: dim,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
    final rest = [
      for (final r in (f?.rows ?? const <ChartRow>[]).skip(1).take(4))
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
          child: Row(
            key: ValueKey('report-$k-row-${r.rank}'),
            children: [
              SizedBox(width: 26, child: Text('#${r.rank}', style: dim)),
              Expanded(
                child: Text(
                  entry(r),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Text(fmtInt(r.playcount), style: dim),
            ],
          ),
        ),
    ];
    final fresh = f?.fresh;
    final topNew = f?.topNew;
    final newCard = fresh == null || n == null || n == 0
        ? null
        : Material(
            key: ValueKey('report-$k-newcard'),
            color: cs.surfaceContainer,
            shape: Shapes.rect(Shapes.xl),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr('report.new.$k'),
                    style: TextStyle(
                      color: cs.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        '${(fresh * 100 / n).round()}%',
                        key: ValueKey('report-$k-new'),
                        style: tt.headlineMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        tr('report.new.n', {
                          'n': fmtInt(fresh),
                          'of': fmtInt(n),
                        }),
                        style: dim,
                      ),
                    ],
                  ),
                  if (topNew != null) ...[
                    const SizedBox(height: 10),
                    Row(
                      key: ValueKey('report-$k-topnew'),
                      children: [
                        chartCover(kind, topNew, 38),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${tr('report.topNew')}: ${entry(topNew)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                tr('report.plays', {
                                  'n': fmtInt(topNew.playcount),
                                }),
                                style: dim,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          );
    return Column(
      key: ValueKey('report-$k'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        ?hero,
        ...rest,
        if (newCard != null) ...[const SizedBox(height: 10), newCard],
        const SizedBox(height: 12),
      ],
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.text, this.bg, this.fg);
  final String text;
  final Color bg, fg;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(Shapes.sm),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      child: Text(
        text,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: fg),
      ),
    ),
  );
}

/// The plays of the most played entries as little bars, the most played first.
class _Spark extends StatelessWidget {
  const _Spark(this.values, {required this.color});
  final List<int> values;
  final Color color;
  @override
  Widget build(BuildContext context) {
    final peak = values.fold<int>(0, (m, v) => v > m ? v : m);
    return SizedBox(
      key: const ValueKey('report-spark'),
      height: 40,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final v in values)
            Padding(
              padding: const EdgeInsets.only(left: 2),
              child: Container(
                width: 3,
                height: peak == 0 ? 3 : math.max(3.0, v / peak * 40),
                color: color.withValues(alpha: .8),
              ),
            ),
        ],
      ),
    );
  }
}

// ───────────── did you know ─────────────

class _DidYouKnow extends StatelessWidget {
  const _DidYouKnow({required this.rd});
  final ReportData? rd;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final first = rd?.first;
    final word = rd?.word;
    if (first == null && word == null) return const SizedBox.shrink();
    TextSpan bold(String s) => TextSpan(
      text: s,
      style: const TextStyle(fontWeight: FontWeight.w700),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 0),
      child: Material(
        key: const ValueKey('report-dyk'),
        color: cs.surfaceContainerHigh,
        shape: Shapes.rect(Shapes.xl),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.lightbulb_outline, color: cs.primary),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('report.dyk'),
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 4),
                    if (first != null)
                      Text.rich(
                        key: const ValueKey('report-first'),
                        TextSpan(
                          children: _fill(tr('report.dyk.first'), {
                            'track': bold(first.title),
                            'artist': bold(first.artist),
                          }),
                        ),
                      ),
                    if (word != null) ...[
                      const SizedBox(height: 6),
                      Text.rich(
                        key: const ValueKey('report-word'),
                        TextSpan(
                          children: _fill(tr('report.dyk.word'), {
                            'n': bold(fmtInt(rd!.wordCount)),
                            'word': bold(word),
                          }),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// [text] with each {name} replaced by its span.
  static List<InlineSpan> _fill(String text, Map<String, InlineSpan> by) {
    final out = <InlineSpan>[];
    var at = 0;
    for (final m in RegExp(r'\{(\w+)\}').allMatches(text)) {
      if (m.start > at) out.add(TextSpan(text: text.substring(at, m.start)));
      out.add(by[m[1]] ?? TextSpan(text: m[0]));
      at = m.end;
    }
    if (at < text.length) out.add(TextSpan(text: text.substring(at)));
    return out;
  }
}

// ───────────── reading the scrobbles ─────────────

/// The weekday and clock charts, the streak and the daily grid need every scrobble of the period, which takes many requests
/// for a long one: this says how far that is, or offers to start it.
class _ScanBar extends StatelessWidget {
  const _ScanBar({required this.span, required this.rc, required this.rd});
  final ChartSpan span;
  final ReportController rc;
  final ReportData? rd;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final scan = rd?.scan;
    final pages = rc.scanPagesFor(span);
    final Widget body = rc.scanning
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('report.scan.running', {
                  'done': rc.scanDone,
                  'pages': rc.scanPages,
                }),
                key: const ValueKey('report-scan-progress'),
              ),
              const SizedBox(height: 6),
              LinearProgressIndicator(
                value: rc.scanPages == 0
                    ? null
                    : (rc.scanDone / rc.scanPages).clamp(0.0, 1.0),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  key: const ValueKey('report-scan-cancel'),
                  onPressed: rc.cancelScan,
                  child: Text(tr('common.cancel')),
                ),
              ),
            ],
          )
        : Row(
            children: [
              Expanded(
                child: Text(
                  scan == null
                      ? (pages == null
                            ? tr('report.scan.wait')
                            : tr('report.scan.desc', {'n': pages}))
                      : tr('report.scan.at', {
                          'when': fmtWhen(scan.at.millisecondsSinceEpoch),
                        }),
                  key: const ValueKey('report-scan-note'),
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                ),
              ),
              const SizedBox(width: 12),
              if (scan == null)
                FilledButton.tonal(
                  key: const ValueKey('report-scan-start'),
                  onPressed: pages == null || (rd?.scrobbles ?? 0) == 0
                      ? null
                      : () => rc.scan(span),
                  child: Text(tr('report.scan.start')),
                )
              else
                TextButton(
                  key: const ValueKey('report-scan-start'),
                  onPressed: (rd?.scrobbles ?? 0) == 0
                      ? null
                      : () => rc.scan(span),
                  child: Text(tr('report.scan.again')),
                ),
            ],
          );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        key: const ValueKey('report-scan'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          body,
          if (rc.scanError != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                rc.scanError!,
                key: const ValueKey('report-scan-error'),
                style: TextStyle(color: cs.error, fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }
}

class _Weekly extends StatelessWidget {
  const _Weekly({required this.rd, required this.scanning});
  final ReportData? rd;
  final bool scanning;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final scan = rd?.scan;
    final day = scan?.busiestWeekday;
    return _Card(
      cardKey: 'report-weekly',
      title: tr('report.weekly'),
      desc: tr('report.weekly.desc'),
      child: scan == null
          ? _wait(scanning, cs)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: 170,
                  child: _PairBars(
                    keyPrefix: 'report-weekday',
                    labels: weekdayNames,
                    values: scan.weekdays,
                    previous: rd?.previousScan?.weekdays,
                    color: cs.primary,
                    textColor: cs.onSurface,
                    highlight: day,
                  ),
                ),
                if (day != null) ...[
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 36,
                    runSpacing: 8,
                    children: [
                      _Stat(
                        tr('report.busiestDay'),
                        _weekdayFull[day],
                        valueKey: 'report-busiest-day',
                        style: tt.titleLarge,
                      ),
                      _Stat(
                        tr('report.busiestDay.n'),
                        fmtInt(scan.weekdays[day]),
                        valueKey: 'report-busiest-day-n',
                        style: tt.titleLarge,
                      ),
                    ],
                  ),
                ],
              ],
            ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value, {this.valueKey, this.style});
  final String label, value;
  final String? valueKey;
  final TextStyle? style;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        label,
        style: TextStyle(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
          fontSize: 12,
        ),
      ),
      Text(
        value,
        key: valueKey == null ? null : ValueKey<String>(valueKey!),
        style: style?.copyWith(fontWeight: FontWeight.w800),
      ),
    ],
  );
}

class _Clock extends StatelessWidget {
  const _Clock({required this.rd, required this.scanning});
  final ReportData? rd;
  final bool scanning;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final scan = rd?.scan;
    final hour = scan?.busiestHour;
    return _Card(
      cardKey: 'report-clock',
      title: tr('report.clock'),
      desc: tr('report.clock.desc'),
      child: scan == null
          ? _wait(scanning, cs)
          : LayoutBuilder(
              builder: (context, box) {
                final size = math.min(170.0, box.maxWidth * .5);
                final stats = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (hour != null) ...[
                      _Stat(
                        tr('report.busiestHour'),
                        _hour(hour),
                        valueKey: 'report-busiest-hour',
                        style: tt.titleLarge,
                      ),
                      const SizedBox(height: 14),
                      _Stat(
                        tr('report.busiestHour.n'),
                        fmtInt(scan.hours[hour]),
                        valueKey: 'report-busiest-hour-n',
                        style: tt.titleLarge,
                      ),
                    ],
                  ],
                );
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    SizedBox(
                      key: const ValueKey('report-clock-chart'),
                      width: size,
                      height: size,
                      child: CustomPaint(
                        painter: _ClockPainter(
                          scan.hours,
                          on: cs.primary,
                          track: cs.surfaceContainerHighest,
                          text: Theme.of(context).textTheme.labelSmall!
                              .copyWith(color: cs.onSurfaceVariant),
                        ),
                      ),
                    ),
                    const SizedBox(width: 24),
                    Expanded(child: stats),
                  ],
                );
              },
            ),
    );
  }
}

/// 24 wedges round a hollow centre, one for each hour of the day with midnight at the top; the further a wedge reaches
/// out, the more scrobbles that hour had.
class _ClockPainter extends CustomPainter {
  _ClockPainter(
    this.values, {
    required this.on,
    required this.track,
    required this.text,
  });
  final List<int> values;
  final Color on, track;
  final TextStyle text;

  static Path _wedge(
    Offset c,
    double inner,
    double outer,
    double a,
    double sweep,
  ) {
    final p = Path()
      ..arcTo(Rect.fromCircle(center: c, radius: outer), a, sweep, true)
      ..arcTo(
        Rect.fromCircle(center: c, radius: inner),
        a + sweep,
        -sweep,
        false,
      )
      ..close();
    return p;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = math.min(size.width, size.height) / 2;
    final inner = r * .32;
    final peak = values.fold<int>(0, (m, v) => v > m ? v : m);
    const step = 2 * math.pi / 24;
    for (var h = 0; h < 24; h++) {
      final a = -math.pi / 2 + h * step + .015;
      canvas.drawPath(
        _wedge(c, inner, r, a, step - .03),
        Paint()..color = track.withValues(alpha: .5),
      );
      final v = h < values.length ? values[h] : 0;
      if (v <= 0 || peak == 0) continue;
      final t = v / peak;
      final outer = inner + (r - inner) * math.max(.06, t);
      canvas.drawPath(
        _wedge(c, inner, outer, a, step - .03),
        Paint()..color = Color.lerp(on.withValues(alpha: .4), on, t)!,
      );
    }
    for (final (h, label) in const [
      (0, '00'),
      (6, '06'),
      (12, '12'),
      (18, '18'),
    ]) {
      final ang = -math.pi / 2 + h * step;
      final tp = TextPainter(
        text: TextSpan(text: label, style: text.copyWith(fontSize: 10)),
        textDirection: TextDirection.ltr,
      )..layout();
      final at = c + Offset(math.cos(ang), math.sin(ang)) * (inner * .62);
      tp.paint(canvas, at - Offset(tp.width / 2, tp.height / 2));
    }
  }

  @override
  bool shouldRepaint(_ClockPainter old) =>
      !listEquals(old.values, values) ||
      old.on != on ||
      old.track != track ||
      old.text != text;
}

// ───────────── tags over time ─────────────

List<Color> _streamColors(ColorScheme cs) => [
  cs.primary,
  cs.tertiary,
  accents[5],
  accents[2],
  accents[6],
];

class _TagsCard extends StatelessWidget {
  const _TagsCard({required this.rd, required this.loading});
  final ReportData? rd;
  final bool loading;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final series = rd?.tags;
    final g = rd?.graph;
    final colors = _streamColors(cs);
    return _Card(
      cardKey: 'report-tags',
      title: tr('report.tags'),
      desc: tr('report.tags.desc'),
      child: series == null || g == null || series.slices != g.bars.length
          ? _wait(loading, cs, text: tr('report.tags.none'))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  key: const ValueKey('report-tags-chart'),
                  height: 230,
                  width: double.infinity,
                  child: CustomPaint(
                    painter: _StreamPainter(
                      series,
                      [
                        for (final b in g.bars)
                          graphBarLabel(
                            b,
                            bars: g.bars.length,
                            withYear:
                                g.bars.first.from.year != g.bars.last.from.year,
                          ),
                      ],
                      colors: colors,
                      text: Theme.of(context).textTheme.labelSmall!
                          .copyWith(color: cs.onSurfaceVariant),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 16,
                  runSpacing: 4,
                  children: [
                    for (var i = 0; i < series.names.length; i++)
                      _LegendDot(
                        cs.onSurface,
                        series.names[i],
                        color: colors[i % colors.length],
                      ),
                  ],
                ),
              ],
            ),
    );
  }
}

/// The shapes of a stream graph: for each tag a band that crosses the slices of the period, smooth, thicker where the tag
/// weighed more, the bands stacked (the first tag on top) round a middle line. [size] is the whole box; the bottom
/// [labelHeight] is left for the names of the slices. Every band is one closed shape.
class StreamShapes {
  StreamShapes(this.series, Size size, {double labelHeight = 20}) {
    final n = series.slices;
    final plotH = size.height - labelHeight;
    mid = plotH / 2;
    // the slices are spread from edge to edge; one slice alone is drawn as a flat band across the middle two thirds
    xs = n <= 1
        ? [size.width * .15, size.width * .85]
        : [for (var i = 0; i < n; i++) size.width * i / (n - 1)];
    cols = [
      for (var i = 0; i < xs.length; i++)
        [for (final v in series.values) v.isEmpty ? 0.0 : v[n <= 1 ? 0 : i]],
    ];
    totals = [for (final c in cols) c.fold<double>(0, (s, v) => s + v)];
    final peak = totals.fold<double>(0, (m, v) => v > m ? v : m);
    scale = peak <= 0 ? 0 : (plotH - 6) / peak;
    bands = scale == 0
        ? const []
        : [for (var k = 0; k < series.names.length; k++) _band(k)];
  }

  final TagSeries series;

  /// The x of each slice, the weights of every tag in each slice, their sum, the middle line, and pixels per unit of weight.
  late final List<double> xs, totals;
  late final List<List<double>> cols;
  late final double mid, scale;

  /// One shape for each tag of [series].
  late final List<Path> bands;

  /// Where band [k] starts and ends (y) at slice [i].
  double top(int k, int i) {
    var y = mid - totals[i] * scale / 2;
    for (var j = 0; j < k; j++) {
      y += cols[i][j] * scale;
    }
    return y;
  }

  double bottom(int k, int i) => top(k, i) + cols[i][k] * scale;

  Path _band(int k) {
    final p = Path()..moveTo(xs.first, top(k, 0));
    for (var i = 1; i < xs.length; i++) {
      final cx = (xs[i - 1] + xs[i]) / 2;
      p.cubicTo(cx, top(k, i - 1), cx, top(k, i), xs[i], top(k, i));
    }
    // along the lower edge back, in the same shape (one outline: a separate piece would be closed by a straight line)
    p.lineTo(xs.last, bottom(k, xs.length - 1));
    for (var i = xs.length - 1; i > 0; i--) {
      final cx = (xs[i - 1] + xs[i]) / 2;
      p.cubicTo(
        cx,
        bottom(k, i),
        cx,
        bottom(k, i - 1),
        xs[i - 1],
        bottom(k, i - 1),
      );
    }
    return p..close();
  }
}

class _StreamPainter extends CustomPainter {
  _StreamPainter(
    this.series,
    this.labels, {
    required this.colors,
    required this.text,
  });
  final TagSeries series;
  final List<String> labels;
  final List<Color> colors;
  final TextStyle text;

  @override
  void paint(Canvas canvas, Size size) {
    if (series.slices == 0 || series.names.isEmpty) return;
    final g = StreamShapes(series, size);
    if (g.bands.isEmpty) return;
    for (var k = 0; k < g.bands.length; k++) {
      canvas.drawPath(
        g.bands[k],
        Paint()
          ..isAntiAlias = true
          ..color = colors[k % colors.length].withValues(alpha: .92),
      );
    }
    // the name of a tag on its widest place, if it fits there
    for (var k = 0; k < series.names.length; k++) {
      var at = 0;
      for (var i = 1; i < g.xs.length; i++) {
        if (g.cols[i][k] > g.cols[at][k]) at = i;
      }
      if (g.cols[at][k] * g.scale < 14) continue;
      final fill = colors[k % colors.length];
      final tp = TextPainter(
        text: TextSpan(
          text: series.names[k],
          style: text.copyWith(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: ThemeData.estimateBrightnessForColor(fill) == Brightness.dark
                ? Colors.white
                : Colors.black,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: size.width / 4);
      final y = (g.top(k, at) + g.bottom(k, at)) / 2;
      final low = g.xs.first + 4;
      final x = (g.xs[at] - tp.width / 2).clamp(
        low,
        math.max(low, g.xs.last - tp.width - 4),
      );
      tp.paint(canvas, Offset(x.toDouble(), y - tp.height / 2));
    }
    // what each slice is
    var lastRight = -1e9;
    for (var i = 0; i < labels.length && series.slices > 1; i++) {
      final tp = TextPainter(
        text: TextSpan(text: labels[i], style: text.copyWith(fontSize: 11)),
        textDirection: TextDirection.ltr,
      )..layout();
      final x = (g.xs[i] - tp.width / 2).clamp(0.0, size.width - tp.width);
      if (x < lastRight + 8) continue;
      tp.paint(canvas, Offset(x, size.height - tp.height - 2));
      lastRight = x + tp.width;
    }
  }

  @override
  bool shouldRepaint(_StreamPainter old) =>
      old.series != series ||
      !listEquals(old.labels, labels) ||
      !listEquals(old.colors, colors) ||
      old.text != text;
}

// ───────────── music ratio and fingerprint ─────────────

class _Ratio extends StatelessWidget {
  const _Ratio({required this.rd});
  final ReportData? rd;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return _Card(
      cardKey: 'report-ratio',
      title: tr('report.ratio'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final k in const [
            ChartKind.tracks,
            ChartKind.albums,
            ChartKind.artists,
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr('nav.${k.name}'),
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                  ),
                  Text(
                    rd?.kinds[k]?.unique == null
                        ? '–'
                        : fmtInt(rd!.kinds[k]!.unique!),
                    key: ValueKey('report-ratio-${k.name}'),
                    style: tt.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  if (rd?.kinds[k]?.previousUnique != null)
                    Text(
                      tr('report.ratio.before', {
                        'n': fmtInt(rd!.kinds[k]!.previousUnique!),
                      }),
                      style: TextStyle(
                        color: cs.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

const _fpIds = [
  'consistency',
  'discovery',
  'variance',
  'concentration',
  'replay',
];

class _Fingerprint extends StatelessWidget {
  const _Fingerprint({required this.rd, required this.days});
  final ReportData? rd;
  final int days;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final values = rd?.fingerprint(days) ?? List<double?>.filled(5, null);
    final labels = [for (final id in _fpIds) tr('report.fp.$id')];
    final chart = SizedBox(
      key: const ValueKey('report-fp-chart'),
      width: 330,
      height: 240,
      child: CustomPaint(
        painter: _RadarPainter(
          values,
          labels,
          on: cs.primary,
          grid: cs.outlineVariant,
          text: Theme.of(context).textTheme.labelSmall!
              .copyWith(color: cs.onSurfaceVariant),
        ),
      ),
    );
    final list = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < _fpIds.length; i++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        labels[i],
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    Text(
                      values[i] == null
                          ? '–'
                          : '${(values[i]! * 100).round()}%',
                      key: ValueKey('report-fp-${_fpIds[i]}'),
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: cs.primary,
                      ),
                    ),
                  ],
                ),
                Text(
                  tr('report.fp.${_fpIds[i]}.desc'),
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 11),
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            tr('report.fp.note'),
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 11),
          ),
        ),
      ],
    );
    return _Card(
      cardKey: 'report-fingerprint',
      title: tr('report.fingerprint'),
      child: LayoutBuilder(
        builder: (context, box) => box.maxWidth >= 600
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  chart,
                  const SizedBox(width: 20),
                  Expanded(child: list),
                ],
              )
            : Column(
                children: [
                  Center(child: chart),
                  const SizedBox(height: 8),
                  list,
                ],
              ),
      ),
    );
  }
}

/// Five axes from the middle, the first at the top and clockwise; a value is how far along its axis the shape reaches.
class _RadarPainter extends CustomPainter {
  _RadarPainter(
    this.values,
    this.labels, {
    required this.on,
    required this.grid,
    required this.text,
  });
  final List<double?> values;
  final List<String> labels;
  final Color on, grid;
  final TextStyle text;

  @override
  void paint(Canvas canvas, Size size) {
    final n = values.length;
    final c = size.center(Offset.zero);
    final r = math.min(size.width / 2 - 64, size.height / 2 - 30);
    Offset at(int i, double t) {
      final a = -math.pi / 2 + i * 2 * math.pi / n;
      return c + Offset(math.cos(a), math.sin(a)) * (r * t);
    }

    final line = Paint()
      ..color = grid
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (final ring in const [.25, .5, .75, 1.0]) {
      final p = Path()..moveTo(at(0, ring).dx, at(0, ring).dy);
      for (var i = 1; i < n; i++) {
        p.lineTo(at(i, ring).dx, at(i, ring).dy);
      }
      canvas.drawPath(p..close(), line);
    }
    for (var i = 0; i < n; i++) {
      canvas.drawLine(c, at(i, 1), line);
    }
    final shape = Path();
    for (var i = 0; i < n; i++) {
      final p = at(i, (values[i] ?? 0).clamp(0.0, 1.0));
      i == 0 ? shape.moveTo(p.dx, p.dy) : shape.lineTo(p.dx, p.dy);
    }
    shape.close();
    canvas.drawPath(shape, Paint()..color = on.withValues(alpha: .28));
    canvas.drawPath(
      shape,
      Paint()
        ..color = on
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    for (var i = 0; i < n; i++) {
      if (values[i] == null) continue;
      canvas.drawCircle(
        at(i, values[i]!.clamp(0.0, 1.0)),
        3.5,
        Paint()..color = on,
      );
      final tp = TextPainter(
        text: TextSpan(text: labels[i], style: text.copyWith(fontSize: 11)),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      final p = at(i, 1.0);
      final ang = -math.pi / 2 + i * 2 * math.pi / n;
      final dx = math.cos(ang), dy = math.sin(ang);
      // a label sits outside its vertex: to the left of it on the left side, to the right on the right, centred above or
      // below it
      final x = dx < -.3
          ? p.dx + dx * 10 - tp.width
          : dx > .3
          ? p.dx + dx * 10
          : p.dx - tp.width / 2;
      tp.paint(
        canvas,
        Offset(
          x.clamp(0.0, size.width - tp.width),
          p.dy + dy * 12 - tp.height / 2,
        ),
      );
    }
  }

  @override
  bool shouldRepaint(_RadarPainter old) =>
      !listEquals(old.values, values) ||
      !listEquals(old.labels, labels) ||
      old.on != on ||
      old.grid != grid ||
      old.text != text;
}

// ───────────── quick facts ─────────────

class _Facts extends StatelessWidget {
  const _Facts({
    required this.rd,
    required this.days,
    required this.calendarDays,
  });
  final ReportData? rd;

  /// How long the period is, and how many calendar days it touches (what days with scrobbles are counted against).
  final int days, calendarDays;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final scan = rd?.scan, before = rd?.previousScan;
    final n = rd?.scrobbles, was = rd?.previousScrobbles;
    final listening = rd?.listeningSeconds;
    final best = scan?.busiestDay, bestBefore = before?.busiestDay;
    final perDay = n == null ? null : n / days;
    final prevPerDay = was == null || rd?.graph == null
        ? null
        : was / days; // the period before is as long
    final tiles = <Widget>[
      _Fact(
        id: 'listening',
        title: tr('report.fact.listening'),
        value: listening == null ? null : fmtSpan(listening),
        change: percentChange(
          rd?.listeningSeconds?.round(),
          rd?.previousListeningSeconds?.round(),
        ),
        note: rd?.previousListeningSeconds == null
            ? null
            : tr('report.fact.before', {
                'n': fmtSpan(rd!.previousListeningSeconds!),
              }),
        hint: tr('report.fact.listening.note'),
      ),
      _Fact(
        id: 'avg',
        title: tr('report.fact.avg'),
        value: perDay == null ? null : '${perDay.round()}',
        unit: tr('report.fact.perDay'),
        change: percentChange(perDay?.round(), prevPerDay?.round()),
        note: prevPerDay == null
            ? null
            : tr('report.fact.before', {'n': '${prevPerDay.round()}'}),
      ),
      _Fact(
        id: 'streak',
        title: tr('report.fact.streak'),
        value: scan == null ? null : '${scan.longestStreak}',
        unit: tr('report.fact.streak.unit'),
        change: before == null
            ? null
            : scan!.longestStreak - before.longestStreak,
        changeIsCount: true,
        note: before == null
            ? null
            : tr('report.fact.before', {'n': '${before.longestStreak}'}),
      ),
      _Fact(
        id: 'bestday',
        title: tr('report.fact.bestDay'),
        value: best == null ? null : fmtInt(best.$2),
        unit: best == null ? null : _dayText(best.$1),
        change: best == null || bestBefore == null
            ? null
            : best.$2 - bestBefore.$2,
        changeIsCount: true,
        note: bestBefore == null
            ? null
            : tr('report.fact.before', {'n': fmtInt(bestBefore.$2)}),
      ),
      _Fact(
        id: 'loved',
        title: tr('report.fact.loved'),
        value: rd?.loved == null ? null : fmtInt(rd!.loved!),
        change: rd?.loved == null || rd?.previousLoved == null
            ? null
            : rd!.loved! - rd!.previousLoved!,
        changeIsCount: true,
        note: rd?.previousLoved == null
            ? null
            : tr('report.fact.before', {'n': fmtInt(rd!.previousLoved!)}),
      ),
      _Fact(
        id: 'active',
        title: tr('report.fact.active'),
        value: scan == null ? null : fmtInt(scan.activeDays),
        unit: tr('report.fact.active.of', {'of': fmtInt(calendarDays)}),
        change: before == null ? null : scan!.activeDays - before.activeDays,
        changeIsCount: true,
        note: before == null
            ? null
            : tr('report.fact.before', {'n': fmtInt(before.activeDays)}),
      ),
    ];
    return Column(
      key: const ValueKey('report-facts'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 10),
          child: Text(
            tr('report.facts'),
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(color: cs.onSurface),
          ),
        ),
        LayoutBuilder(
          builder: (context, box) {
            final cols = box.maxWidth >= 900
                ? 3
                : (box.maxWidth >= 520 ? 2 : 1);
            const gap = 12.0;
            final w = (box.maxWidth - gap * (cols - 1)) / cols;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [for (final t in tiles) SizedBox(width: w, child: t)],
            );
          },
        ),
      ],
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({
    required this.id,
    required this.title,
    required this.value,
    this.unit,
    this.change,
    this.changeIsCount = false,
    this.note,
    this.hint,
  });
  final String id, title;
  final String? value, unit, note, hint;
  final int? change;

  /// [change] is a count (shown "+3") rather than a percentage.
  final bool changeIsCount;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final c = change;
    final tile = Material(
      key: ValueKey('report-fact-$id'),
      color: cs.surfaceContainer,
      shape: Shapes.rect(Shapes.xl),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
            ),
            const SizedBox(height: 4),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.end,
              spacing: 8,
              children: [
                Text(
                  value ?? '–',
                  key: ValueKey('report-fact-$id-value'),
                  style: tt.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (unit != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      unit!,
                      style: TextStyle(
                        color: cs.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                if (c != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 5),
                    child: KeyedSubtree(
                      key: ValueKey('report-fact-$id-change'),
                      child: _Delta(
                        c,
                        text: changeIsCount ? '${c.abs()}' : '${c.abs()}%',
                      ),
                    ),
                  ),
              ],
            ),
            if (note != null)
              Text(
                note!,
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
              ),
          ],
        ),
      ),
    );
    return hint == null ? tile : Tooltip(message: hint!, child: tile);
  }
}

// ───────────── day by day ─────────────

/// The days of the period as small squares, a column to a week, darker the more scrobbles that day had.
class _DailyCard extends StatelessWidget {
  const _DailyCard({required this.scan, required this.span});
  final ScanResult scan;
  final ChartSpan span;

  @override
  Widget build(BuildContext context) => _Card(
    cardKey: 'report-daily',
    title: tr('report.daily'),
    desc: tr('report.daily.desc'),
    child: _Heatmap(scan: scan, span: span),
  );
}

class _Heatmap extends StatelessWidget {
  const _Heatmap({required this.scan, required this.span});
  final ScanResult scan;
  final ChartSpan span;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final now = DateTime.now();
    final reg = app.lastfm.stats?.registered;
    final (s, e) = span.range(
      now,
      since: reg == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(reg * 1000),
    );
    final first = DateTime.fromMillisecondsSinceEpoch(s * 1000);
    final endS = e > now.millisecondsSinceEpoch ~/ 1000
        ? now.millisecondsSinceEpoch ~/ 1000
        : e;
    final last = DateTime.fromMillisecondsSinceEpoch(endS * 1000);
    final a = dayNumber(first), b = dayNumber(last);
    // weeks start on Monday: the first column begins at the Monday on or before the first day
    final lead = DateTime(first.year, first.month, first.day).weekday - 1;
    final peak = scan.days.values.fold<int>(0, (m, v) => v > m ? v : m);
    final weeks = ((b - a + 1 + lead) / 7).ceil();
    Widget cell(int dn) {
      final n = scan.days[dn] ?? 0;
      final inRange = dn >= a && dn <= b;
      final t = peak == 0 ? 0.0 : n / peak;
      final color = !inRange
          ? Colors.transparent
          : n == 0
          ? cs.surfaceContainerHighest
          : Color.lerp(cs.primary.withValues(alpha: .3), cs.primary, t)!;
      final box = Container(
        key: inRange ? ValueKey('report-day-$n') : null,
        width: 12,
        height: 12,
        margin: const EdgeInsets.all(1),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(2),
        ),
      );
      return inRange
          ? Tooltip(message: '${_dayText(dn)}: ${fmtInt(n)}', child: box)
          : box;
    }

    return SingleChildScrollView(
      key: const ValueKey('report-heatmap'),
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var w = 0; w < weeks; w++)
            Column(
              children: [
                for (var d = 0; d < 7; d++) cell(a - lead + w * 7 + d),
              ],
            ),
        ],
      ),
    );
  }
}

class _Missing extends StatelessWidget {
  const _Missing();
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8),
    child: Text(
      tr('report.missing'),
      key: const ValueKey('report-missing'),
      style: TextStyle(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        fontSize: 12,
      ),
    ),
  );
}
