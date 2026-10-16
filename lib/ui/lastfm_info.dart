import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/i18n.dart';
import '../core/lastfm.dart';
import '../core/lastfm_data.dart';
import '../core/library.dart' show norm;
import '../core/models.dart';
import 'app_state.dart';
import 'expressive.dart';
import 'widgets.dart';

/// Looking things up on Last.fm needs an API key, not a login (a login only adds "your scrobbles" and love).
bool get lastFmDetailsAvailable => app.lastfm.hasKeys;

/// Shows what Last.fm knows about a track, its artist and its album. Pass [track] for a track, [album] for an album, or
/// just an [artist]. A track's album is looked up too when Last.fm says which one it is on.
Future<void> showLastFmDetails(
  BuildContext context, {
  required String artist,
  String? track,
  String? album,
}) => showDialog<void>(
  context: context,
  builder: (_) =>
      LastFmDetailsDialog(artist: artist, track: track, album: album),
);

/// The library's artist called [name] (case and accents ignored), if there is one.
Group? libraryArtist(String name) {
  final n = norm(name);
  for (final a in app.lib.artists.values) {
    if (norm(a.name) == n) return a;
  }
  return null;
}

/// The library's album called [album] by [artist], if there is one.
Album? libraryAlbum(String artist, String album) {
  final n = norm(album), a = norm(artist);
  for (final x in app.lib.albums.values) {
    if (norm(x.name) != n) continue;
    final xa = norm(x.artist);
    if (a.isEmpty || xa.contains(a) || a.contains(xa)) return x;
  }
  return null;
}

String _enc(String s) => Uri.encodeComponent(s).replaceAll('%20', '+');

/// The Last.fm page of something, for when Last.fm did not send its address.
String _fallbackUrl(FmKind kind, String artist, String name) => switch (kind) {
  FmKind.artist => 'https://www.last.fm/music/${_enc(artist)}',
  FmKind.album => 'https://www.last.fm/music/${_enc(artist)}/${_enc(name)}',
  FmKind.track => 'https://www.last.fm/music/${_enc(artist)}/_/${_enc(name)}',
};

class LastFmDetailsDialog extends StatefulWidget {
  const LastFmDetailsDialog({
    super.key,
    required this.artist,
    this.track,
    this.album,
  });
  final String artist;
  final String? track, album;
  @override
  State<LastFmDetailsDialog> createState() => _LastFmDetailsDialogState();
}

class _LastFmDetailsDialogState extends State<LastFmDetailsDialog> {
  LastFm get fm => app.lastfm;
  Future<FmDetails>? _track;
  late Future<FmDetails> _artist;

  /// Null result: there is no album to show (a track that Last.fm knows no album for).
  Future<FmDetails?>? _album;

  @override
  void initState() {
    super.initState();
    _loadTrack();
    _loadArtist();
    _loadAlbum();
  }

  void _loadTrack() {
    final t = widget.track;
    _track = t == null ? null : fm.trackDetails(widget.artist, t);
    _track
        ?.ignore(); // an error is shown by the section; do not report it twice
  }

  void _loadArtist() => _artist = fm.artistDetails(widget.artist)..ignore();

  void _loadAlbum() {
    final a = widget.album;
    if (a != null && a.isNotEmpty) {
      _album = fm.albumDetails(widget.artist, a);
    } else if (_track != null) {
      // the track says which album it is on
      _album = _track!
          .then<FmDetails?>((d) {
            if (d.album.isEmpty) return null;
            return fm.albumDetails(
              d.artist.isEmpty ? widget.artist : d.artist,
              d.album,
            );
          })
          .onError<Object>((_, _) => null);
    } else {
      _album = null;
    }
    _album?.ignore();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final size = MediaQuery.sizeOf(context);
    final knownAlbum = widget.album != null && widget.album!.isNotEmpty;
    return Dialog(
      key: const ValueKey('fminfo-dialog'),
      insetPadding: const EdgeInsets.all(24),
      shape: Shapes.rect(Shapes.xl),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 560,
          maxHeight: size.height * .88,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 8, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      tr('fminfo.title'),
                      key: const ValueKey('fminfo-title'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('fminfo-close'),
                    tooltip: tr('common.close'),
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                children: [
                  if (_track != null)
                    _SectionLoader(
                      kind: FmKind.track,
                      sectionKey: const ValueKey('fminfo-track'),
                      name: widget.track!,
                      artist: widget.artist,
                      future: _track!,
                      onRetry: () => setState(() {
                        _loadTrack();
                        _loadAlbum();
                      }),
                    ),
                  _SectionLoader(
                    kind: FmKind.artist,
                    sectionKey: const ValueKey('fminfo-artist'),
                    name: widget.artist,
                    artist: widget.artist,
                    future: _artist,
                    onRetry: () => setState(_loadArtist),
                  ),
                  if (_album != null)
                    _SectionLoader(
                      kind: FmKind.album,
                      sectionKey: const ValueKey('fminfo-album'),
                      name: knownAlbum ? widget.album! : '',
                      artist: widget.artist,
                      future: _album!,
                      // a track's album has no section until Last.fm has said which album it is
                      hideWhileLoading: !knownAlbum,
                      onRetry: () => setState(_loadAlbum),
                    ),
                  if (!fm.connected)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
                      child: Text(
                        tr('fminfo.notConnected'),
                        style: TextStyle(
                          color: cs.onSurfaceVariant,
                          fontSize: 12,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Waits for one lookup and shows it as a section: loading, an error with "Try again", or the details.
class _SectionLoader extends StatelessWidget {
  const _SectionLoader({
    required this.kind,
    required this.sectionKey,
    required this.name,
    required this.artist,
    required this.future,
    required this.onRetry,
    this.hideWhileLoading = false,
  });
  final FmKind kind;
  final Key sectionKey;
  final String name, artist;
  final Future<FmDetails?> future;
  final VoidCallback onRetry;

  final bool hideWhileLoading;

  @override
  Widget build(BuildContext context) => FutureBuilder<FmDetails?>(
    future: future,
    builder: (context, snap) {
      final loading = snap.connectionState != ConnectionState.done;
      if (loading && hideWhileLoading) return const SizedBox.shrink();
      // nothing to show (a track Last.fm knows no album for)
      if (!loading && !snap.hasError && snap.data == null) {
        return const SizedBox.shrink();
      }
      return _InfoSection(
        key: sectionKey,
        kind: kind,
        name: name,
        artist: artist,
        details: snap.data,
        loading: loading,
        error: snap.hasError ? _errorText(snap.error!) : null,
        onRetry: onRetry,
      );
    },
  );

  static String _errorText(Object e) {
    if (e is LastFmException) {
      return e.code == 6 ? tr('fminfo.notFound') : e.message;
    }
    return '$e';
  }
}

class _InfoSection extends StatefulWidget {
  const _InfoSection({
    super.key,
    required this.kind,
    required this.name,
    required this.artist,
    required this.details,
    required this.loading,
    required this.error,
    required this.onRetry,
  });
  final FmKind kind;
  final String name, artist;
  final FmDetails? details;
  final bool loading;
  final String? error;
  final VoidCallback onRetry;

  @override
  State<_InfoSection> createState() => _InfoSectionState();
}

class _InfoSectionState extends State<_InfoSection> {
  bool open = true, textOpen = false;

  FmDetails? get d => widget.details;
  String get title => d != null && d!.name.isNotEmpty ? d!.name : widget.name;

  IconData get _icon => switch (widget.kind) {
    FmKind.track => Icons.music_note,
    FmKind.artist => Icons.mic,
    FmKind.album => Icons.album,
  };

  void _search(BuildContext context) {
    final q = switch (widget.kind) {
      FmKind.track => '$title ${widget.artist}',
      FmKind.artist => title,
      FmKind.album => title,
    };
    Navigator.pop(context);
    app.search(q);
  }

  /// The button that opens the lists of an artist (one popup, a tab each) or of an album (its track list).
  Widget _listButtons(FmDetails det) {
    final name = det.name.isNotEmpty ? det.name : widget.name;
    final lf = app.lastfm;
    Widget button(
      String key,
      IconData icon,
      String label,
      List<_Sub> lists, {
      String? artist,
    }) => OutlinedButton.icon(
      key: ValueKey(key),
      onPressed: () => showDialog<void>(
        context: context,
        builder: (_) => _ListsDialog(
          title: name,
          artist: artist ?? widget.artist,
          lists: lists,
        ),
      ),
      icon: Icon(icon, size: 18),
      label: Text(label),
    );
    final Widget? b = switch (widget.kind) {
      FmKind.artist => button(
        'fminfo-explore',
        Icons.library_music_outlined,
        tr('fminfo.explore'),
        [
          _Sub(
            _SubKind.topTracks,
            tr('fminfo.topTracks'),
            () => lf.artistTopTracks(name),
          ),
          _Sub(
            _SubKind.topAlbums,
            tr('fminfo.topAlbums'),
            () => lf.artistTopAlbums(name),
          ),
          _Sub(
            _SubKind.similar,
            tr('fminfo.similar'),
            () => lf.similarArtists(name),
          ),
        ],
      ),
      FmKind.album when det.tracks.isNotEmpty => button(
        'fminfo-tracklist',
        Icons.format_list_numbered,
        tr('fminfo.trackList'),
        [
          _Sub(
            _SubKind.trackList,
            tr('fminfo.trackList'),
            () async => det.tracks,
            artist: det.artist.isNotEmpty ? det.artist : widget.artist,
            album: title,
          ),
        ],
      ),
      _ => null,
    };
    if (b == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 8),
      child: Align(alignment: Alignment.centerLeft, child: b),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final det = d;
    final url = det != null && det.url.isNotEmpty
        ? det.url
        : _fallbackUrl(widget.kind, widget.artist, title);
    final Widget body = widget.error != null
        ? _error(cs)
        : det == null
        ? const SizedBox(width: double.infinity)
        : Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    IconButton(
                      key: ValueKey('fminfo-open-${widget.kind.name}'),
                      tooltip: tr('fminfo.open'),
                      icon: const Icon(Icons.open_in_new),
                      onPressed: () => openUrl(url),
                    ),
                    IconButton(
                      key: ValueKey('fminfo-search-${widget.kind.name}'),
                      tooltip: tr('fminfo.search'),
                      icon: const Icon(Icons.search),
                      onPressed: () => _search(context),
                    ),
                    IconButton(
                      key: ValueKey('fminfo-copy-${widget.kind.name}'),
                      tooltip: tr('fminfo.copy'),
                      icon: const Icon(Icons.copy_outlined),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: title));
                        app.toast(tr('fminfo.copied'));
                      },
                    ),
                    const Spacer(),
                    if (det.duration != null)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Text(
                          fmtTime(det.duration!),
                          style: TextStyle(color: cs.onSurfaceVariant),
                        ),
                      ),
                  ],
                ),
                if (det.tags.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4, bottom: 8),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 0,
                      children: [
                        for (final t in det.tags)
                          ActionChip(
                            key: ValueKey('fminfo-tag-${widget.kind.name}-$t'),
                            label: Text(t),
                            onPressed: () =>
                                openUrl('https://www.last.fm/tag/${_enc(t)}'),
                          ),
                      ],
                    ),
                  ),
                _listButtons(det),
                _statsRow(cs, tt, det),
                if (det.text.isNotEmpty) _text(cs, det.text),
              ],
            ),
          );
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Material(
            color: cs.secondaryContainer.withValues(alpha: .55),
            shape: Shapes.rect(Shapes.lg),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: ValueKey('fminfo-head-${widget.kind.name}'),
              onTap: () => setState(() => open = !open),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    AnimatedRotation(
                      turns: open ? .25 : 0,
                      duration: const Duration(milliseconds: 180),
                      child: Icon(Icons.arrow_right, color: cs.primary),
                    ),
                    const SizedBox(width: 4),
                    Icon(_icon, color: cs.primary, size: 22),
                    const SizedBox(width: 12),
                    if (widget.kind != FmKind.track) ...[
                      _Picture(
                        kind: widget.kind,
                        name: title,
                        artist: widget.artist,
                        url: det?.image,
                      ),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tt.titleMedium?.copyWith(
                          color: cs.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (widget.loading)
                      const Padding(
                        padding: EdgeInsets.only(right: 8),
                        child: SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          // the section folds up with its content still in it, and is out of the tree once it is shut
          _Collapse(open: open, child: body),
        ],
      ),
    );
  }

  Widget _error(ColorScheme cs) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 10, 8, 0),
    child: Row(
      children: [
        Expanded(
          child: Text(
            widget.error!,
            key: ValueKey('fminfo-error-${widget.kind.name}'),
            style: TextStyle(color: cs.error),
          ),
        ),
        TextButton(
          key: ValueKey('fminfo-retry-${widget.kind.name}'),
          onPressed: widget.onRetry,
          child: Text(tr('fminfo.retry')),
        ),
      ],
    ),
  );

  Widget _statsRow(ColorScheme cs, TextTheme tt, FmDetails det) {
    Widget figure(String label, int? n, String key) => Expanded(
      child: Column(
        key: ValueKey(key),
        children: [
          Text(
            n == null ? '–' : fmtInt(n),
            style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
          Text(label, style: TextStyle(color: cs.onSurfaceVariant)),
        ],
      ),
    );
    final mine = det.userPlaycount;
    final user = app.lastfm.username;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          if (mine != null && user.isNotEmpty)
            Tooltip(
              message: tr('fminfo.yours'),
              child: Container(
                key: ValueKey('fminfo-mine-${widget.kind.name}'),
                width: 84,
                height: 84,
                margin: const EdgeInsets.only(right: 8),
                decoration: ShapeDecoration(
                  shape: CircleBorder(side: BorderSide(color: cs.outline)),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      fmtInt(mine),
                      style: tt.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    CircleAvatar(
                      radius: 12,
                      backgroundColor: cs.primaryContainer,
                      child: Text(
                        String.fromCharCode(user.runes.first).toUpperCase(),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: cs.onPrimaryContainer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          figure(
            tr('fminfo.listeners'),
            det.listeners,
            'fminfo-listeners-${widget.kind.name}',
          ),
          figure(
            tr('fminfo.scrobbles'),
            det.playcount,
            'fminfo-scrobbles-${widget.kind.name}',
          ),
        ],
      ),
    );
  }

  Widget _text(ColorScheme cs, String text) {
    final long = text.length > 160 || text.contains('\n');
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Material(
        color: cs.surfaceContainerHigh,
        shape: Shapes.rect(Shapes.lg),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('fminfo-text-${widget.kind.name}'),
          onTap: long ? () => setState(() => textOpen = !textOpen) : null,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              children: [
                // plain Text, not selectable: a selectable one would take the tap that folds the card
                _FoldingText(text, open: textOpen),
                if (long)
                  Tooltip(
                    message: tr(textOpen ? 'fminfo.less' : 'fminfo.more'),
                    child: Icon(
                      textOpen ? Icons.expand_less : Icons.expand_more,
                      color: cs.primary,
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

/// Gives [child] its height by [open]: it grows and shrinks (with a fade) with the content still in it all the way, and is
/// out of the tree when it is shut. With animations switched off in the system it just opens and shuts.
class _Collapse extends StatefulWidget {
  const _Collapse({required this.open, required this.child});
  final bool open;
  final Widget child;

  @override
  State<_Collapse> createState() => _CollapseState();
}

class _CollapseState extends State<_Collapse>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
    value: widget.open ? 1 : 0,
  );
  late final Animation<double> _size = CurvedAnimation(
    parent: _c,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );

  @override
  void didUpdateWidget(_Collapse old) {
    super.didUpdateWidget(old);
    if (widget.open == old.open) return;
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _c.value = widget.open ? 1 : 0;
    } else {
      widget.open ? _c.forward() : _c.reverse();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    builder: (context, _) => _c.isDismissed
        ? const SizedBox(width: double.infinity)
        : SizeTransition(
            sizeFactor: _size,
            alignment: Alignment.topCenter,
            child: FadeTransition(opacity: _c, child: widget.child),
          ),
  );
}

/// A long text cut to three lines, or all of it ([open]); the box grows and shrinks to the height of the text, and the
/// text is cut to three lines only once it has shrunk (cut at once, the box would shrink round an empty space).
class _FoldingText extends StatefulWidget {
  const _FoldingText(this.text, {required this.open});
  final String text;
  final bool open;

  @override
  State<_FoldingText> createState() => _FoldingTextState();
}

class _FoldingTextState extends State<_FoldingText> {
  late bool _cut = !widget.open;

  @override
  void didUpdateWidget(_FoldingText old) {
    super.didUpdateWidget(old);
    if (widget.open && _cut) _cut = false;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final style = DefaultTextStyle.of(context).style;
      final dir = Directionality.of(context);
      double height(int? lines) => (TextPainter(
        text: TextSpan(text: widget.text, style: style),
        textDirection: dir,
        maxLines: lines,
      )..layout(maxWidth: box.maxWidth)).height;
      final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
      return TweenAnimationBuilder<double>(
        tween: Tween(end: height(widget.open ? null : 3)),
        duration: still ? Duration.zero : const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        onEnd: () {
          if (!widget.open && !_cut) setState(() => _cut = true);
        },
        builder: (context, h, child) => ClipRect(
          child: SizedBox(
            width: double.infinity,
            height: h,
            child: OverflowBox(
              alignment: Alignment.topLeft,
              minHeight: 0,
              maxHeight: double.infinity,
              child: child,
            ),
          ),
        ),
        child: Text(
          widget.text,
          maxLines: _cut ? 3 : null,
          overflow: _cut ? TextOverflow.ellipsis : TextOverflow.visible,
        ),
      );
    },
  );
}

enum _SubKind { topTracks, topAlbums, similar, trackList }

/// One list of a [_ListsDialog]: what it is, the name of its tab, and how to get it.
class _Sub {
  _Sub(this.kind, this.label, this.load, {this.artist = '', this.album = ''});
  final _SubKind kind;
  final String label;
  final Future<List<FmItem>> Function() load;

  /// Who made the tracks of an album list (a track's own artist is used when Last.fm names one), and which album it is.
  final String artist, album;
}

/// A second popup over the details with the lists of an artist or an album: one tab for each list (no tabs when there
/// is only one). A list is fetched when its tab is first shown and kept; a row opens the Last.fm details of it.
class _ListsDialog extends StatefulWidget {
  const _ListsDialog({
    required this.title,
    required this.artist,
    required this.lists,
  });
  final String title, artist;
  final List<_Sub> lists;

  @override
  State<_ListsDialog> createState() => _ListsDialogState();
}

class _ListsDialogState extends State<_ListsDialog> {
  int _tab = 0;
  final _loaded = <int, Future<List<FmItem>>>{};

  Future<List<FmItem>> _items(int i) =>
      _loaded[i] ??= widget.lists[i].load()
        ..ignore(); // the list shows an error

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final tabs = widget.lists.length > 1;
    final sub = widget.lists[_tab];
    final list = _SubList(
      key: ValueKey('fminfo-sub-${sub.kind.name}'),
      sub: sub,
      future: _items(_tab),
      artist: widget.artist,
      onRetry: () => setState(() {
        _loaded.remove(_tab);
      }),
    );
    // with tabs the popup keeps its size while the lists change, so the buttons do not jump
    final maxHeight = size.height * .88;
    return Dialog(
      key: const ValueKey('fminfo-lists-dialog'),
      insetPadding: const EdgeInsets.all(24),
      shape: Shapes.rect(Shapes.xl),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 520, maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 8, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.title,
                      key: const ValueKey('fminfo-lists-title'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('fminfo-lists-close'),
                    tooltip: tr('common.close'),
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            if (tabs)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 4, 24, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: ConnectedButtonGroup<int>(
                    key: const ValueKey('fminfo-lists-tabs'),
                    height: 40,
                    segments: [
                      for (final (i, l) in widget.lists.indexed)
                        GroupSegment(i, l.label),
                    ],
                    selected: _tab,
                    onChanged: (i) => setState(() => _tab = i),
                  ),
                ),
              ),
            if (tabs)
              SizedBox(
                height: (maxHeight - 130).clamp(160.0, 520.0),
                child: AnimatedSwitcher(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 200),
                  // the lists start at the top, not in the middle
                  layoutBuilder: (current, previous) => Stack(
                    fit: StackFit.expand,
                    children: [...previous, ?current],
                  ),
                  child: list,
                ),
              )
            else
              Flexible(child: list),
          ],
        ),
      ),
    );
  }
}

/// The entries of [sub] as rows (loading, an error with "Try again", or the list); a row opens the Last.fm details of it.
class _SubList extends StatelessWidget {
  const _SubList({
    super.key,
    required this.sub,
    required this.future,
    required this.artist,
    required this.onRetry,
  });
  final _Sub sub;
  final Future<List<FmItem>> future;
  final String artist;
  final VoidCallback onRetry;

  /// Last.fm does not know how long every track of an album is: where the library has the album, its tracks say.
  List<FmItem> _withLocalLengths(List<FmItem> items) {
    if (sub.kind != _SubKind.trackList || sub.album.isEmpty) return items;
    final local = libraryAlbum(
      sub.artist.isNotEmpty ? sub.artist : artist,
      sub.album,
    );
    if (local == null) return items;
    final byTitle = {
      for (final t in local.tracks)
        if (t.duration > 0) norm(t.title): t.duration.round(),
    };
    return [
      for (final i in items)
        i.seconds == null && byTitle[norm(i.name)] != null
            ? i.withSeconds(byTitle[norm(i.name)]!)
            : i,
    ];
  }

  void _open(BuildContext context, FmItem it) {
    final who = it.artist.isNotEmpty
        ? it.artist
        : (sub.artist.isNotEmpty ? sub.artist : artist);
    switch (sub.kind) {
      case _SubKind.topTracks || _SubKind.trackList:
        showLastFmDetails(context, artist: who, track: it.name);
      case _SubKind.topAlbums:
        showLastFmDetails(context, artist: who, album: it.name);
      case _SubKind.similar:
        showLastFmDetails(context, artist: it.name);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return FutureBuilder<List<FmItem>>(
      future: future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Padding(
            padding: EdgeInsets.all(40),
            child: Center(child: LoadingShape(size: 36)),
          );
        }
        if (snap.hasError) {
          final e = snap.error!;
          return Padding(
            padding: const EdgeInsets.fromLTRB(24, 16, 16, 24),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    e is LastFmException ? e.message : '$e',
                    key: const ValueKey('fminfo-sub-error'),
                    style: TextStyle(color: cs.error),
                  ),
                ),
                TextButton(
                  key: const ValueKey('fminfo-sub-retry'),
                  onPressed: onRetry,
                  child: Text(tr('fminfo.retry')),
                ),
              ],
            ),
          );
        }
        final items = _withLocalLengths(snap.data!);
        if (items.isEmpty) {
          return Padding(
            padding: const EdgeInsets.all(32),
            child: Text(
              tr('fminfo.sub.empty'),
              key: const ValueKey('fminfo-sub-empty'),
              textAlign: TextAlign.center,
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
          );
        }
        final total = items.fold<int>(0, (s, i) => s + (i.seconds ?? 0));
        // a top track the library has shows its own cover
        final whoOf = [
          for (final it in items)
            it.artist.isNotEmpty
                ? it.artist
                : (sub.artist.isNotEmpty ? sub.artist : artist),
        ];
        final entries = sub.kind == _SubKind.topTracks
            ? [for (final (i, it) in items.indexed) FmEntry(whoOf[i], it.name)]
            : const <FmEntry>[];
        final inLibrary = {
          for (final h in app.lib.historyItems(entries)) h.entry: h.track,
        };
        return ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
          children: [
            for (final (i, it) in items.indexed)
              _SubRow(
                key: ValueKey('fminfo-sub-row-$i'),
                kind: sub.kind,
                item: it,
                artist: whoOf[i],
                local: entries.isEmpty ? null : inLibrary[entries[i]],
                onTap: () => _open(context, it),
              ),
            if (sub.kind == _SubKind.trackList)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                child: Text(
                  total > 0
                      ? '${count('track', items.length)} · ${fmtLong(total.toDouble())}'
                      : count('track', items.length),
                  key: const ValueKey('fminfo-sub-total'),
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _SubRow extends StatelessWidget {
  const _SubRow({
    super.key,
    required this.kind,
    required this.item,
    required this.artist,
    required this.onTap,
    this.local,
  });
  final _SubKind kind;
  final FmItem item;
  final String artist;
  final VoidCallback onTap;

  /// The library's track, for a top track it has.
  final Track? local;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dim = TextStyle(color: cs.onSurfaceVariant, fontSize: 12);
    final Widget lead = switch (kind) {
      _SubKind.topAlbums => _Picture(
        kind: FmKind.album,
        name: item.name,
        artist: artist,
        url: item.image,
      ),
      _SubKind.similar => NamedArtistArt(item.name, size: 44),
      _SubKind.topTracks =>
        local != null
            ? CoverArt(local, size: 44, radius: Shapes.md)
            : _TrackPicture(artist: artist, name: item.name, url: item.image),
      _ => SizedBox(
        width: 44,
        child: Center(
          child: Text(
            '${item.rank}',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: cs.onSurfaceVariant,
            ),
          ),
        ),
      ),
    };
    final String? sub = switch (kind) {
      _SubKind.topTracks when item.listeners != null => tr(
        'fminfo.sub.listeners',
        {'n': fmtInt(item.listeners!)},
      ),
      _ => null,
    };
    final String trailing = switch (kind) {
      _SubKind.topTracks || _SubKind.topAlbums =>
        item.playcount == null
            ? ''
            : tr('fminfo.sub.scrobbles', {'n': fmtInt(item.playcount!)}),
      _SubKind.similar =>
        item.match == null
            ? ''
            : tr('fminfo.match', {'n': (item.match! * 100).round()}),
      _SubKind.trackList => item.seconds == null ? '–' : fmtTime(item.seconds!),
    };
    return Material(
      color: Colors.transparent,
      shape: Shapes.rect(Shapes.lg),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            children: [
              lead,
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w500),
                    ),
                    if (sub != null) Text(sub, style: dim),
                    if (kind == _SubKind.similar && item.match != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4, right: 24),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: LinearProgressIndicator(
                            value: item.match!.clamp(0.0, 1.0),
                            minHeight: 4,
                            backgroundColor: cs.surfaceContainerHighest,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Text(trailing, style: dim),
            ],
          ),
        ),
      ),
    );
  }
}

/// The picture of a track the library does not have: the one Last.fm sent with it, else the cover of the album it is on,
/// which is asked for when the row is shown (Last.fm sends no pictures with an artist's top tracks).
class _TrackPicture extends StatefulWidget {
  const _TrackPicture({required this.artist, required this.name, this.url});
  final String artist, name;
  final String? url;

  @override
  State<_TrackPicture> createState() => _TrackPictureState();
}

class _TrackPictureState extends State<_TrackPicture> {
  Future<String?>? _cover;
  bool _gone = false;

  @override
  void initState() {
    super.initState();
    if (widget.url == null) {
      _cover = app.lastfm.trackCover(
        widget.artist,
        widget.name,
        cancelled: () => _gone,
      );
    }
  }

  @override
  void dispose() {
    _gone = true;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String?>(
    future: _cover,
    initialData: widget.url,
    builder: (context, snap) => FmCover(snap.data, size: 44, radius: Shapes.md),
  );
}

/// The picture of an artist (the library's, else Deezer's) or an album (the library's cover, else Last.fm's).
class _Picture extends StatelessWidget {
  const _Picture({
    required this.kind,
    required this.name,
    required this.artist,
    this.url,
  });
  final FmKind kind;
  final String name, artist;
  final String? url;

  @override
  Widget build(BuildContext context) {
    if (kind == FmKind.album) {
      final local = libraryAlbum(artist, name);
      return local != null && local.tracks.isNotEmpty
          ? CoverArt(local.tracks.first, size: 44, radius: Shapes.md)
          : FmCover(url, size: 44, radius: Shapes.md);
    }
    return NamedArtistArt(name, size: 44);
  }
}

/// An artist's round picture looked up by name: a file beside the library's tracks or Deezer's (see ArtistImages), else
/// a person icon. For artists that are not in the library.
class NamedArtistArt extends StatelessWidget {
  const NamedArtistArt(this.name, {super.key, this.size = 44});
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final placeholder = ColoredBox(
      color: cs.surfaceContainerHighest,
      child: Center(
        child: Icon(
          Icons.person,
          size: size * .5,
          color: cs.onSurfaceVariant.withValues(alpha: .6),
        ),
      ),
    );
    final local = libraryArtist(name);
    if (local != null && local.tracks.isNotEmpty) {
      return ArtistArt(local, size: size);
    }
    return SizedBox(
      width: size,
      height: size,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(size),
        child: FutureBuilder(
          future: app.artistImages.imageFor(name, const []),
          builder: (c, snap) {
            final f = snap.data;
            return f == null
                ? placeholder
                : fadingImage(
                    f,
                    size,
                    size,
                    coverPx(context, size),
                    placeholder,
                  );
          },
        ),
      ),
    );
  }
}
