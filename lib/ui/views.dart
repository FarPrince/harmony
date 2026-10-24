import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;

import '../core/i18n.dart';
import '../core/lastfm.dart' show FmEntry;
import '../core/library.dart';
import '../core/models.dart';
import 'app_state.dart';
import 'expressive.dart';
import 'lastfm_info.dart';
import 'selection.dart';
import 'selection_bar.dart';
import 'widgets.dart';

const double rowHeight = 60;

// ───────────── track row / list ─────────────
class TrackRow extends StatelessWidget {
  const TrackRow({
    super.key,
    required this.track,
    required this.index,
    required this.list,
    this.extra,
    this.nowWhenPlaying = false,
  });
  final Track track;
  final int index;
  final List<Track> list;

  /// A short label before the length, e.g. when it was played or how often. Null: no such column.
  final String Function()? extra;

  /// Show "Now" there while this is the track that is playing.
  final bool nowWhenPlaying;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final wide = MediaQuery.sizeOf(context).width > 900;
    final me = (SelKind.track, track.path);
    // Only the playing track's row reacts to playback, and only when the track changes.
    return ListenableBuilder(
      listenable: Listenable.merge([app.currentPath, app.selection]),
      builder: (context, _) {
        var lastDown = Offset.zero;
        final playing = app.currentPath.value == track.path;
        final selected = app.selection.contains(me);
        // a click on something selected acts on the whole selection
        void menu({BuildContext? from, Offset? at}) => selected
            ? showSelectionMenu(context, from: from, at: at)
            : showTrackMenu(
                context,
                track,
                from: from,
                at: at,
                list: list,
                index: index,
              );
        final dim = TextStyle(
          color: selected
              ? cs.onPrimaryContainer.withValues(alpha: .8)
              : playing
              ? cs.onSecondaryContainer.withValues(alpha: .8)
              : cs.onSurfaceVariant,
        );
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Listener(
            onPointerDown: (e) {
              lastDown = e.position; // where a long press will open its menu
              if (e.kind == PointerDeviceKind.mouse &&
                  e.buttons == kSecondaryMouseButton) {
                menu(at: e.position);
              }
            },
            child: Material(
              color: selected
                  ? cs.primaryContainer
                  : playing
                  ? cs.secondaryContainer
                  : Colors.transparent,
              shape: Shapes.rect(Shapes.lgPlus),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () {
                  if (!app.selection.tap(
                    list,
                    index,
                    (i) => (SelKind.track, list[i].path),
                  )) {
                    app.player.playList(list, index);
                  }
                },
                onLongPress: () => menu(at: lastDown),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    children: [
                      _Checked(
                        selected,
                        child: CoverArt(track, size: 44, radius: Shapes.md),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        flex: 3,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              track.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: playing
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: selected
                                    ? cs.onPrimaryContainer
                                    : playing
                                    ? cs.onSecondaryContainer
                                    : cs.onSurface,
                              ),
                            ),
                            if (!wide)
                              ArtistLinks(
                                track,
                                style: dim.copyWith(fontSize: 12),
                              ),
                          ],
                        ),
                      ),
                      if (wide) ...[
                        Expanded(
                          flex: 2,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: ArtistLinks(track, style: dim),
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: LinkText(
                              track.album,
                              style: dim,
                              onTap: () => app.go(Kind.album, track.albumKey),
                            ),
                          ),
                        ),
                      ],
                      if (extra != null)
                        _ExtraCell(
                          playing && nowWhenPlaying
                              ? () => tr('when.playingNow')
                              : extra!,
                          wide: wide,
                          style: dim,
                          bold: playing && nowWhenPlaying,
                        ),
                      SizedBox(
                        width: 52,
                        child: Text(
                          fmtTime(track.duration),
                          textAlign: TextAlign.right,
                          style: dim,
                        ),
                      ),
                      // a lean "more" button (an IconButton is ~20 widgets, and a page switch builds a screenful of rows)
                      Builder(
                        builder: (c) => InkResponse(
                          radius: 18,
                          onTap: () => menu(
                            from: c,
                          ), // the menu opens right under this button
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Icon(
                              Icons.more_vert,
                              size: 20,
                              color: dim.color,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A cover with a check mark over it while it is selected.
class _Checked extends StatelessWidget {
  const _Checked(this.selected, {required this.child, this.round = false});
  final bool selected, round;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    if (!selected) return child;
    final cs = Theme.of(context).colorScheme;
    return Stack(
      alignment: Alignment.center,
      children: [
        child,
        Positioned.fill(
          child: DecoratedBox(
            decoration: ShapeDecoration(
              color: cs.primary.withValues(alpha: .72),
              shape: round ? const CircleBorder() : Shapes.rect(Shapes.md),
            ),
            child: Icon(Icons.check, color: cs.onPrimary),
          ),
        ),
      ],
    );
  }
}

/// The "when it was played / how often" column of a track row.
class _ExtraCell extends StatelessWidget {
  const _ExtraCell(
    this.label, {
    required this.wide,
    required this.style,
    this.bold = false,
  });
  final String Function() label;
  final bool wide, bold;
  final TextStyle style;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 8, right: 8),
    child: SizedBox(
      width: wide ? 96 : 86,
      child: WhenText(
        label,
        style: style.copyWith(
          fontSize: wide ? null : 12,
          fontWeight: bold ? FontWeight.w700 : null,
        ),
      ),
    ),
  );
}

/// A Last.fm history entry with no file in the library. Laid out like a track row, with what Last.fm knows about it;
/// it cannot be played.
class FmRow extends StatelessWidget {
  const FmRow({super.key, required this.entry, this.extra, this.nowStyle});
  final FmEntry entry;
  final String Function()? extra;
  final bool? nowStyle;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final wide = MediaQuery.sizeOf(context).width > 900;
    final dim = TextStyle(color: cs.onSurfaceVariant);
    Widget cell(String t, {int flex = 2}) => Expanded(
      flex: flex,
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          t,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: dim,
        ),
      ),
    );
    final lookup = lastFmDetailsAvailable;
    void details() => showLastFmDetails(
      context,
      artist: entry.artist,
      track: entry.title,
      album: entry.album.isEmpty ? null : entry.album,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Material(
        color: Colors.transparent,
        shape: Shapes.rect(Shapes.lgPlus),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('fm-row'),
          onTap: lookup ? details : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                FmCover(entry.image, size: 44, radius: Shapes.md),
                const SizedBox(width: 14),
                Expanded(
                  flex: 3,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w500,
                          color: cs.onSurface,
                        ),
                      ),
                      if (!wide)
                        Text(
                          entry.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: dim.copyWith(fontSize: 12),
                        ),
                    ],
                  ),
                ),
                if (wide) ...[cell(entry.artist), cell(entry.album)],
                if (extra != null)
                  _ExtraCell(
                    extra!,
                    wide: wide,
                    style: dim,
                    bold: nowStyle ?? false,
                  ),
                SizedBox(
                  width: 52,
                  child: Text(
                    entry.duration == null ? '' : fmtTime(entry.duration!),
                    textAlign: TextAlign.right,
                    style: dim,
                  ),
                ),
                Tooltip(
                  message: tr('lastfm.history.notLocal'),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Icon(
                      Icons.cloud_outlined,
                      size: 20,
                      color: dim.color!.withValues(alpha: .7),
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

class PageHeader extends StatelessWidget {
  const PageHeader(
    this.title, {
    super.key,
    this.subtitle,
    this.subtitleWidget,
    this.actions = const [],
    this.cover,
    this.artist,
    this.round = false,
    this.badge,
  });
  final String title;
  final String? subtitle, badge;
  final Widget? subtitleWidget; // e.g. clickable artist links
  final List<Widget> actions;
  final Track? cover;
  final Group? artist;
  final bool round;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (cover != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  artist != null
                      ? ArtistArt(artist!, size: 176, round: true)
                      : CoverArt(
                          cover,
                          size: 176,
                          radius: Shapes.xl,
                          round: round,
                        ),
                  const SizedBox(width: 24),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (badge != null)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 4,
                            ),
                            decoration: ShapeDecoration(
                              color: cs.secondaryContainer,
                              shape: const StadiumBorder(),
                            ),
                            child: Text(
                              badge!.toUpperCase(),
                              style: tt.labelSmall?.copyWith(
                                color: cs.onSecondaryContainer,
                                letterSpacing: 1,
                              ),
                            ),
                          ),
                        const SizedBox(height: 6),
                        Text(
                          title,
                          style: tt.displaySmall,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (subtitleWidget != null) subtitleWidget!,
                        if (subtitle != null)
                          Text(
                            subtitle!,
                            style: TextStyle(color: cs.onSurfaceVariant),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            )
          else ...[
            Text(title, style: tt.displaySmall),
            if (subtitle != null)
              Text(subtitle!, style: TextStyle(color: cs.onSurfaceVariant)),
          ],
          if (actions.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: actions,
              ),
            ),
        ],
      ),
    );
  }
}

List<Widget> playActions(List<Track> list) => [
  FilledButton.icon(
    onPressed: list.isEmpty ? null : () => app.player.playAll(list),
    icon: const Icon(Icons.play_arrow),
    label: Text(tr('common.play')),
  ),
  FilledButton.tonalIcon(
    onPressed: list.isEmpty ? null : () => app.player.playShuffled(list),
    icon: const Icon(Icons.shuffle),
    label: Text(tr('common.shuffle')),
  ),
];

/// Scrollable page: header widgets, then a virtualised list of tracks.
class TrackPage extends StatelessWidget {
  const TrackPage({
    super.key,
    required this.header,
    required this.tracks,
    this.before = const [],
    this.sortHeader,
    this.empty,
    this.extra,
    this.nowWhenPlaying = false,
    this.rowCount,
    this.rowBuilder,
  });
  final Widget header;
  final List<Track> tracks;

  /// Label for the extra column of each track row (when it was played, play count).
  final String Function(Track)? extra;
  final bool nowWhenPlaying;

  /// Own rows instead of one per track (the Last.fm history lists, which also have songs that are not in the library).
  final int? rowCount;
  final Widget Function(int)? rowBuilder;
  final List<Widget> before; // extra slivers between header and list
  final Widget? sortHeader;
  final Widget? empty;

  @override
  Widget build(BuildContext context) {
    final n = rowCount ?? tracks.length;
    return CustomScrollView(
      scrollCacheExtent: const ScrollCacheExtent.pixels(
        120,
      ), // a page switch builds the visible rows plus a couple
      slivers: [
        SliverToBoxAdapter(child: header),
        ...before,
        if (n == 0 && empty != null) SliverToBoxAdapter(child: empty!),
        if (n > 0) ...[
          if (sortHeader != null) SliverToBoxAdapter(child: sortHeader),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverFixedExtentList(
              itemExtent: rowHeight,
              delegate: SliverChildBuilderDelegate(
                (c, i) =>
                    rowBuilder?.call(i) ??
                    TrackRow(
                      key: ValueKey(tracks[i].path),
                      track: tracks[i],
                      index: i,
                      list: tracks,
                      extra: extra == null ? null : () => extra!(tracks[i]),
                      nowWhenPlaying: nowWhenPlaying,
                    ),
                childCount: n,
              ),
            ),
          ),
        ],
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
    );
  }
}

// ───────────── sorting control for the grid pages ─────────────
class SortOption {
  const SortOption(this.key, this.labelKey);
  final String key, labelKey;
}

/// "Sort by: Name" menu with its own direction button next to it, as a connected pair. The choice (and direction) is
/// remembered per page.
class SortButton extends StatelessWidget {
  const SortButton({super.key, required this.page, required this.options});
  final String page;
  final List<SortOption> options;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final (key, asc) = app.sortFor(page, options.first.key);
    final cur = options.firstWhere(
      (o) => o.key == key,
      orElse: () => options.first,
    );
    const outer = 22.0;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Material(
            color: cs.secondaryContainer,
            clipBehavior: Clip.antiAlias,
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.horizontal(
                left: Radius.circular(outer),
                right: Radius.circular(Shapes.sm),
              ),
            ),
            child: PopupMenuButton<String>(
              key: ValueKey('sort-$page'),
              tooltip: tr('sort.by'),
              position: PopupMenuPosition.under, // not over the button
              onSelected: (v) => app.setSort(page, v, asc),
              itemBuilder: (c) => [
                for (final o in options)
                  CheckedPopupMenuItem(
                    value: o.key,
                    checked: o.key == cur.key,
                    child: Text(tr(o.labelKey)),
                  ),
              ],
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 11,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.sort, size: 20, color: cs.onSecondaryContainer),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        '${tr('sort.by')}: ${tr(cur.labelKey)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: cs.onSecondaryContainer,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 2),
        Material(
          color: cs.secondaryContainer,
          clipBehavior: Clip.antiAlias,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.horizontal(
              left: Radius.circular(Shapes.sm),
              right: Radius.circular(outer),
            ),
          ),
          child: IconButton(
            key: ValueKey('sort-dir-$page'),
            tooltip: asc ? tr('sort.ascending') : tr('sort.descending'),
            color: cs.onSecondaryContainer,
            style: IconButton.styleFrom(
              shape: const RoundedRectangleBorder(),
              fixedSize: const Size(52, 44),
            ),
            icon: AnimatedRotation(
              turns: asc ? 0 : .5,
              duration: Motion.fastSpatial.duration,
              curve: Motion.fastSpatial,
              child: const Icon(Icons.arrow_upward),
            ),
            onPressed: () => app.setSort(page, cur.key, !asc),
          ),
        ),
      ],
    );
  }
}

// ───────────── library views ─────────────
Widget _libraryEmpty() => EmptyState(
  Icons.library_music,
  tr('empty.library'),
  tr('empty.library.desc'),
  tr('empty.library.cta'),
  () => app.go(Kind.settings),
);

class TracksView extends StatefulWidget {
  const TracksView({super.key});
  @override
  State<TracksView> createState() => _TracksViewState();
}

class _TracksViewState extends State<TracksView> {
  static const options = [
    SortOption('title', 'sort.title'),
    SortOption('artist', 'sort.artist'),
    SortOption('album', 'sort.album'),
    SortOption('year', 'sort.year'),
    SortOption('time', 'sort.duration'),
    SortOption('added', 'sort.added'),
    SortOption('plays', 'sort.plays'),
  ];
  @override
  Widget build(BuildContext context) {
    final lib = app.lib;
    if (lib.tracks.isEmpty) return _libraryEmpty();
    final (key, asc) = app.sortFor('tracks', 'title');
    final dir = asc ? 1 : -1;
    // sorted once per change of the library or of the sort, not on every rebuild
    final list = lib.memo<List<Track>>(
      'tracks|$key|$asc',
      () => sortedTracks(lib.tracks, key, asc),
    );
    final cs = Theme.of(context).colorScheme;
    final wide = MediaQuery.sizeOf(context).width > 900;
    Widget head(
      String k,
      String label, {
      int flex = 0,
      double? w,
      TextAlign? al,
    }) {
      final sel = key == k;
      final child = InkWell(
        borderRadius: Shapes.r(Shapes.sm),
        onTap: () => key == k
            ? app.setSort('tracks', k, !asc)
            : app.setSort('tracks', k, true),
        child: Text(
          '$label${sel ? (dir > 0 ? ' ▲' : ' ▼') : ''}',
          textAlign: al,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            letterSpacing: .8,
            color: sel ? cs.primary : cs.onSurfaceVariant,
          ),
        ),
      );
      return w != null
          ? SizedBox(width: w, child: child)
          : Expanded(flex: flex, child: child);
    }

    return TrackPage(
      header: PageHeader(
        tr('nav.tracks'),
        subtitle:
            '${count('track', list.length)} · ${fmtLong(lib.totalDuration)}',
        actions: [
          ...playActions(list),
          SortButton(page: 'tracks', options: options),
        ],
      ),
      tracks: list,
      sortHeader: Padding(
        padding: const EdgeInsets.fromLTRB(32, 8, 32, 6),
        child: Row(
          children: [
            const SizedBox(width: 58),
            head('title', tr('col.title').toUpperCase(), flex: 3),
            if (wide) ...[
              head('artist', tr('col.artist').toUpperCase(), flex: 2),
              head('album', tr('col.album').toUpperCase(), flex: 2),
            ],
            head(
              'time',
              tr('col.time').toUpperCase(),
              w: 52,
              al: TextAlign.right,
            ),
            const SizedBox(width: 40),
          ],
        ),
      ),
    );
  }
}

/// Sorts a copy of [src]; every sort key is computed once per track (lower-casing inside the comparator allocated two
/// strings per comparison).
List<Track> sortedTracks(List<Track> src, String key, bool asc) {
  Comparable primary(Track t) => switch (key) {
    'artist' => t.artist.toLowerCase(),
    'album' => t.album.toLowerCase(),
    'year' => t.year ?? 0,
    'time' => t.duration,
    'added' => t.mtime,
    'plays' => t.plays,
    _ => t.title.toLowerCase(),
  };
  Comparable second(Track t) => switch (key) {
    'artist' => t.album.toLowerCase(),
    'album' => t.trackNo ?? 0,
    _ => 0,
  };
  final keyed = [for (final t in src) (primary(t), second(t), t)];
  keyed.sort((a, b) {
    var c = a.$1.compareTo(b.$1);
    if (c == 0) c = a.$2.compareTo(b.$2);
    return asc ? c : -c;
  });
  return [for (final k in keyed) k.$3];
}

class _Tile {
  const _Tile(
    this.title,
    this.sub,
    this.cover,
    this.onTap,
    this.sel, {
    this.round = false,
    this.artist,
  });
  final String title, sub;
  final Track? cover;
  final VoidCallback onTap;
  final SelItem sel; // what selecting the tile picks
  final bool round;
  final Group? artist; // when set, the tile shows the artist picture (falls back to the cover)
}

Widget _gridSliver(List<_Tile> tiles) => SliverGrid.builder(
  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
    maxCrossAxisExtent: 210,
    mainAxisSpacing: 12,
    crossAxisSpacing: 12,
    childAspectRatio: .82,
  ),
  itemCount: tiles.length,
  itemBuilder: (c, i) => _TileCard(tiles, i),
);

/// Album / artist / genre tile: the cover grows a little under the pointer (spring), the ink follows the large corners.
class _TileCard extends StatefulWidget {
  const _TileCard(this.tiles, this.index);
  final List<_Tile> tiles;
  final int index;
  _Tile get t => tiles[index];
  @override
  State<_TileCard> createState() => _TileCardState();
}

class _TileCardState extends State<_TileCard> {
  bool _hover = false;
  Offset _lastDown = Offset.zero;

  void _toggle() => app.selection.toggle(
    widget.t.sel,
    scope: widget.tiles,
    index: widget.index,
  );

  @override
  Widget build(BuildContext context) {
    final t = widget.t;
    final cs = Theme.of(context).colorScheme;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: ListenableBuilder(
        listenable: app.selection,
        builder: (context, _) {
          final selected = app.selection.contains(t.sel);
          return Listener(
            onPointerDown: (e) {
              _lastDown = e.position;
              if (selected &&
                  e.kind == PointerDeviceKind.mouse &&
                  e.buttons == kSecondaryMouseButton) {
                showSelectionMenu(context, at: e.position);
              }
            },
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: BorderRadius.circular(Shapes.xl),
                onTap: () {
                  if (!app.selection.tap(
                    widget.tiles,
                    widget.index,
                    (i) => widget.tiles[i].sel,
                  )) {
                    t.onTap();
                  }
                },
                onLongPress: () => selected
                    ? showSelectionMenu(context, at: _lastDown)
                    : _toggle(),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: AnimatedScale(
                          scale: selected
                              ? .92
                              : _hover
                              ? 1.04
                              : 1,
                          duration: Motion.fastSpatial.duration,
                          curve: Motion.fastSpatial,
                          child: LayoutBuilder(
                            builder: (c, box) {
                              final size = box.biggest.shortestSide;
                              final round = t.artist != null || t.round;
                              return Center(
                                child: SizedBox.square(
                                  dimension: size,
                                  child: Stack(
                                    children: [
                                      _Checked(
                                        selected,
                                        round: round,
                                        child: t.artist != null
                                            ? ArtistArt(
                                                t.artist!,
                                                size: size,
                                                round: true,
                                              )
                                            : CoverArt(
                                                t.cover,
                                                size: size,
                                                radius: Shapes.xl,
                                                round: t.round,
                                              ),
                                      ),
                                      // a check box to pick it, on hover or while something is picked
                                      if (!selected &&
                                          (_hover || app.selection.active))
                                        Positioned(
                                          left: round ? size * .1 : 8,
                                          top: round ? size * .1 : 8,
                                          child: Material(
                                            color: cs.surface.withValues(
                                              alpha: .85,
                                            ),
                                            shape: const CircleBorder(),
                                            child: InkResponse(
                                              key: ValueKey(
                                                'select-${t.sel.$1.name}-${t.sel.$2}',
                                              ),
                                              radius: 18,
                                              onTap: _toggle,
                                              child: Padding(
                                                padding: const EdgeInsets.all(
                                                  6,
                                                ),
                                                child: Icon(
                                                  Icons.check_circle_outline,
                                                  size: 22,
                                                  color: cs.onSurface,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        t.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      Text(
                        t.sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Grid extends StatelessWidget {
  const _Grid(this.title, this.subtitle, this.tiles, {this.sort});
  final String title, subtitle;
  final List<_Tile> tiles;
  final Widget? sort;
  @override
  Widget build(BuildContext context) {
    if (tiles.isEmpty) return _libraryEmpty();
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: PageHeader(
            title,
            subtitle: subtitle,
            actions: [if (sort != null) sort!],
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          sliver: _gridSliver(tiles),
        ),
      ],
    );
  }
}

double _newest(Iterable<Track> t) =>
    t.fold<double>(0, (m, x) => x.mtime > m ? x.mtime.toDouble() : m);

double _total(Iterable<Track> t) => t.fold<double>(0, (s, x) => s + x.duration);

/// Sorts [src] by keys that are computed once per item; ties fall back to [second].
List<T> _sortBy<T>(
  List<T> src,
  Comparable Function(T) first,
  bool asc, [
  Comparable Function(T)? second,
]) {
  final keyed = [for (final x in src) (first(x), second?.call(x) ?? 0, x)];
  keyed.sort((a, b) {
    var c = a.$1.compareTo(b.$1);
    if (c == 0) c = a.$2.compareTo(b.$2);
    return asc ? c : -c;
  });
  return [for (final k in keyed) k.$3];
}

class AlbumsView extends StatelessWidget {
  const AlbumsView({super.key});
  static const options = [
    SortOption('name', 'sort.name'),
    SortOption('artist', 'sort.artist'),
    SortOption('year', 'sort.year'),
    SortOption('tracks', 'sort.tracks'),
    SortOption('duration', 'sort.duration'),
    SortOption('added', 'sort.added'),
  ];

  @override
  Widget build(BuildContext context) {
    final (key, asc) = app.sortFor('albums', 'name');
    final list = app.lib.memo<List<Album>>(
      'albums|$key|$asc',
      () => _sortBy<Album>(
        app.lib.albums.values.toList(),
        (a) => switch (key) {
          'artist' => a.artist.toLowerCase(),
          'year' => a.year ?? 0,
          'tracks' => a.tracks.length,
          'duration' => a.duration,
          'added' => _newest(a.tracks),
          _ => a.name.toLowerCase(),
        },
        asc,
        (a) => key == 'artist' ? a.name.toLowerCase() : 0,
      ),
    );
    return _Grid(tr('nav.albums'), count('album', list.length), [
      for (final a in list)
        _Tile(
          a.name,
          '${a.artist}${a.year != null ? ' · ${a.year}' : ''}',
          a.tracks.first,
          () => app.go(Kind.album, a.key),
          (SelKind.album, a.key),
        ),
    ], sort: SortButton(page: 'albums', options: options));
  }
}

class ArtistsView extends StatelessWidget {
  const ArtistsView({super.key});
  static const options = [
    SortOption('name', 'sort.name'),
    SortOption('tracks', 'sort.tracks'),
    SortOption('albums', 'sort.albums'),
    SortOption('duration', 'sort.duration'),
  ];

  @override
  Widget build(BuildContext context) {
    final (key, asc) = app.sortFor('artists', 'name');
    final list = app.lib.memo<List<Group>>(
      'artists|$key|$asc',
      () => _sortBy<Group>(
        app.lib.artists.values.toList(),
        (a) => switch (key) {
          'tracks' => a.tracks.length,
          'albums' => a.albumKeys.length,
          'duration' => _total(a.tracks),
          _ => a.name.toLowerCase(),
        },
        asc,
      ),
    );
    return _Grid(tr('nav.artists'), count('artist', list.length), [
      for (final a in list)
        _Tile(
          a.name,
          count('track', a.tracks.length),
          a.tracks.first,
          () => app.go(Kind.artist, a.name),
          (SelKind.artist, a.name),
          round: true,
          artist: a,
        ),
    ], sort: SortButton(page: 'artists', options: options));
  }
}

class GenresView extends StatelessWidget {
  const GenresView({super.key});
  static const options = [
    SortOption('name', 'sort.name'),
    SortOption('tracks', 'sort.tracks'),
    SortOption('duration', 'sort.duration'),
  ];

  @override
  Widget build(BuildContext context) {
    final (key, asc) = app.sortFor('genres', 'name');
    final list = app.lib.memo<List<Group>>(
      'genres|$key|$asc',
      () => _sortBy<Group>(
        app.lib.genres.values.toList(),
        (a) => switch (key) {
          'tracks' => a.tracks.length,
          'duration' => _total(a.tracks),
          _ => a.name.toLowerCase(),
        },
        asc,
      ),
    );
    return _Grid(tr('nav.genres'), count('genre', list.length), [
      for (final g in list)
        _Tile(
          g.name,
          count('track', g.tracks.length),
          g.tracks.first,
          () => app.go(Kind.genre, g.name),
          (SelKind.genre, g.name),
        ),
    ], sort: SortButton(page: 'genres', options: options));
  }
}

Widget _sectionTitle(BuildContext context, String text) => SliverToBoxAdapter(
  child: Padding(
    padding: const EdgeInsets.fromLTRB(24, 12, 24, 8),
    child: Text(text, style: Theme.of(context).textTheme.titleLarge),
  ),
);

class AlbumView extends StatelessWidget {
  const AlbumView(this.keyName, {super.key});
  final String keyName;
  @override
  Widget build(BuildContext context) {
    final a = app.lib.albums[keyName];
    if (a == null) return const EmptyState(Icons.error_outline, '404');
    final cs = Theme.of(context).colorScheme;
    // album artist(s) are individual links too
    final artistNames = splitArtists(a.artist)
        .where(app.lib.artists.containsKey)
        .toList();
    return TrackPage(
      header: PageHeader(
        a.name,
        badge: tr('nav.albums'),
        cover: a.tracks.first,
        subtitleWidget: artistNames.isEmpty
            ? Text(a.artist, style: TextStyle(color: cs.onSurfaceVariant))
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < artistNames.length; i++) ...[
                    if (i > 0)
                      Text(', ', style: TextStyle(color: cs.onSurfaceVariant)),
                    LinkText(
                      artistNames[i],
                      onTap: () => app.go(Kind.artist, artistNames[i]),
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
                  ],
                ],
              ),
        subtitle:
            '${a.year != null ? '${a.year} · ' : ''}${count('track', a.tracks.length)} · ${fmtLong(a.duration)}',
        actions: [
          ...playActions(a.tracks),
          OutlinedButton.icon(
            key: const ValueKey('edit-album'),
            icon: const Icon(Icons.edit),
            label: Text(tr('menu.editAlbum')),
            onPressed: () => editAlbumDialog(context, a),
          ),
          if (lastFmDetailsAvailable)
            OutlinedButton.icon(
              key: const ValueKey('album-lastfm'),
              icon: const Icon(Icons.info_outline),
              label: Text(tr('menu.lastfm')),
              onPressed: () => showLastFmDetails(
                context,
                artist: artistNames.isNotEmpty ? artistNames.first : a.artist,
                album: a.name,
              ),
            ),
        ],
      ),
      tracks: a.tracks,
    );
  }
}

class ArtistView extends StatelessWidget {
  const ArtistView(this.name, {super.key});
  final String name;
  @override
  Widget build(BuildContext context) {
    final a = app.lib.artists[name];
    if (a == null) return const EmptyState(Icons.error_outline, '404');
    final albums = [
      for (final k in a.albumKeys)
        if (app.lib.albums[k] != null) app.lib.albums[k]!,
    ];
    final tracks = artistTracks(a);
    return TrackPage(
      header: PageHeader(
        a.name,
        badge: tr('nav.artists'),
        cover: a.tracks.first,
        artist: a,
        round: true,
        subtitle:
            '${count('album', albums.length)} · ${count('track', tracks.length)}',
        actions: [
          ...playActions(tracks),
          if (lastFmDetailsAvailable)
            OutlinedButton.icon(
              key: const ValueKey('artist-lastfm'),
              icon: const Icon(Icons.info_outline),
              label: Text(tr('menu.lastfm')),
              onPressed: () => showLastFmDetails(context, artist: a.name),
            ),
        ],
      ),
      tracks: tracks,
      before: [
        _sectionTitle(context, tr('nav.albums')),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          sliver: _gridSliver([
            for (final al in albums)
              _Tile(
                al.name,
                '${al.year ?? ''}',
                al.tracks.first,
                () => app.go(Kind.album, al.key),
                (SelKind.album, al.key),
              ),
          ]),
        ),
        _sectionTitle(context, tr('nav.tracks')),
      ],
    );
  }
}

class GenreView extends StatelessWidget {
  const GenreView(this.name, {super.key});
  final String name;
  @override
  Widget build(BuildContext context) {
    final g = app.lib.genres[name];
    if (g == null) return const EmptyState(Icons.error_outline, '404');
    final tracks = genreTracks(g);
    return TrackPage(
      header: PageHeader(
        g.name,
        badge: tr('nav.genres'),
        cover: g.tracks.first,
        subtitle: count('track', tracks.length),
        actions: playActions(tracks),
      ),
      tracks: tracks,
    );
  }
}

class SimpleListView extends StatelessWidget {
  const SimpleListView(
    this.title,
    this.tracks,
    this.icon,
    this.emptyText, {
    super.key,
    this.note,
    this.extraActions = const [],
    this.extra,
    this.nowWhenPlaying = false,
  });
  final String title, emptyText;
  final List<Track> tracks;
  final IconData icon;
  final String Function(Track)? extra;
  final bool nowWhenPlaying;

  /// Extra line under the count, e.g. where the list comes from.
  final String? note;
  final List<Widget> extraActions;
  @override
  Widget build(BuildContext context) => TrackPage(
    header: PageHeader(
      title,
      subtitle: [count('track', tracks.length), ?note].join(' · '),
      actions: [if (tracks.isNotEmpty) ...playActions(tracks), ...extraActions],
    ),
    tracks: tracks,
    extra: extra,
    nowWhenPlaying: nowWhenPlaying,
    empty: EmptyState(icon, title, emptyText),
  );
}

/// Recently played / Most played. With Last.fm connected (and enabled in Settings) they list everything Last.fm has in
/// your history, newest / most played first; songs that are in the library play, the others are shown but dimmed. Without
/// it they list the library files played here, with when (or how often).
Widget historyPage({required bool recent}) {
  final fm = app.lastfm;
  final title = tr(recent ? 'nav.recent' : 'nav.mostPlayed');
  final icon = recent ? Icons.history : Icons.queue_music;
  if (!fm.historyActive) {
    return SimpleListView(
      title,
      recent ? app.lib.recent : app.lib.mostPlayed,
      icon,
      tr('empty.recent'),
      extra: (t) =>
          recent ? fmtWhen(t.lastPlayed ?? 0) : count('play', t.plays),
      nowWhenPlaying: recent,
    );
  }
  final items = app.lib.historyItems(recent ? fm.recent : fm.top);
  final playable = <Track>[];
  final slot = <String, int>{}; // path → index in [playable]
  for (final it in items) {
    final t = it.track;
    if (t != null && !slot.containsKey(t.path)) {
      slot[t.path] = playable.length;
      playable.add(t);
    }
  }

  /// "Now" for what Last.fm reports as playing at the last refresh, else the later of Last.fm's time and the local one.
  String when(FmEntry e, Track? t) {
    final at = fm.historyAt;
    if (e.nowPlaying &&
        at != null &&
        DateTime.now().difference(at) < const Duration(minutes: 4)) {
      return tr('when.playingNow');
    }
    var ms = e.playedAt == null ? null : e.playedAt! * 1000;
    final local = t?.lastPlayed;
    if (local != null && (ms == null || local > ms)) ms = local;
    return ms == null ? '' : fmtWhen(ms);
  }

  final tracksText = count('track', items.length);
  final subtitle = fm.loadingHistory
      ? '$tracksText · ${tr('lastfm.history.loading')}'
      : fm.historyAt == null
      ? '$tracksText · ${fm.lastError ?? tr('lastfm.history.none')}'
      : tr('lastfm.history.note', {'tracks': tracksText, 'n': playable.length});
  return TrackPage(
    header: PageHeader(
      title,
      subtitle: subtitle,
      actions: [
        if (playable.isNotEmpty) ...playActions(playable),
        OutlinedButton.icon(
          key: const ValueKey('lastfm-refresh'),
          onPressed: fm.loadingHistory ? null : fm.refreshHistory,
          icon: const Icon(Icons.refresh),
          label: Text(tr('lastfm.history.refresh')),
        ),
      ],
    ),
    tracks: playable,
    nowWhenPlaying: recent,
    rowCount: items.length,
    empty: EmptyState(icon, title, tr('lastfm.history.empty')),
    rowBuilder: (i) {
      final e = items[i].entry, t = items[i].track;
      final String Function()? extra = recent
          ? () => when(e, t)
          : e.playcount == null
          ? null
          : () => count('play', e.playcount!);
      return t == null
          ? FmRow(
              key: ValueKey('${e.artist}\t${e.title}'),
              entry: e,
              extra: extra,
              nowStyle: recent && e.nowPlaying,
            )
          : TrackRow(
              key: ValueKey('${e.artist}\t${e.title}'),
              track: t,
              index: slot[t.path]!,
              list: playable,
              extra: extra,
              nowWhenPlaying: recent,
            );
    },
  );
}

class SearchView extends StatelessWidget {
  const SearchView(this.q, {super.key});
  final String q;
  @override
  Widget build(BuildContext context) {
    final lib = app.lib;
    final toks = norm(q).split(RegExp(r'\s+')).where((s) => s.isNotEmpty);
    final tracks = lib.search(q);
    final albums = lib.albums.values
        .where((a) => toks.every(norm('${a.name} ${a.artist}').contains))
        .toList();
    final artists = lib.artists.values
        .where((a) => toks.every(norm(a.name).contains))
        .toList();
    if (tracks.isEmpty && albums.isEmpty && artists.isEmpty) {
      return Column(
        children: [
          PageHeader(tr('nav.tracks')),
          Expanded(
            child: EmptyState(Icons.search_off, tr('search.none', {'q': q})),
          ),
        ],
      );
    }
    return TrackPage(
      header: PageHeader(
        '“$q”',
        actions: tracks.isEmpty ? const [] : playActions(tracks),
      ),
      tracks: tracks,
      before: [
        if (artists.isNotEmpty) ...[
          _sectionTitle(context, tr('nav.artists')),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            sliver: _gridSliver([
              for (final a in artists)
                _Tile(
                  a.name,
                  count('track', a.tracks.length),
                  a.tracks.first,
                  () => app.go(Kind.artist, a.name),
                  (SelKind.artist, a.name),
                  round: true,
                  artist: a,
                ),
            ]),
          ),
        ],
        if (albums.isNotEmpty) ...[
          _sectionTitle(context, tr('nav.albums')),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            sliver: _gridSliver([
              for (final a in albums)
                _Tile(
                  a.name,
                  a.artist,
                  a.tracks.first,
                  () => app.go(Kind.album, a.key),
                  (SelKind.album, a.key),
                ),
            ]),
          ),
        ],
        if (tracks.isNotEmpty)
          _sectionTitle(context, '${tr('nav.tracks')} · ${tracks.length}'),
      ],
    );
  }
}
