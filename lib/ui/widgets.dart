import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'flight.dart';
import 'lastfm_info.dart';
import '../core/backend.dart' show AudioInfo;
import '../core/file_chooser.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import 'app_state.dart';
import 'browser.dart';
import 'selection.dart';
import 'expressive.dart';

String fmtTime(num sec) {
  final s = sec.isFinite && sec > 0 ? sec.floor() : 0;
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, r = s % 60;
  final rr = r.toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$rr' : '$m:$rr';
}

String fmtLong(double sec) {
  final h = sec ~/ 3600, m = ((sec % 3600) / 60).round();
  return h > 0 ? '$h h $m min' : '$m min';
}

String count(String kind, int n) => tr('count.$kind', {'n': n});

/// A whole number with thousands separators: 20138316 → "20,138,316".
String fmtInt(int n) {
  final s = '$n', start = n < 0 ? 1 : 0, digits = s.length - start;
  if (digits <= 3) return s;
  final out = StringBuffer(s.substring(0, start));
  var at = start + (digits % 3 == 0 ? 3 : digits % 3);
  out.write(s.substring(start, at));
  for (; at < s.length; at += 3) {
    out
      ..write(',')
      ..write(s.substring(at, at + 3));
  }
  return out.toString();
}

/// Opens a web page in the user's browser. Tests replace it, so they never launch one.
Future<void> Function(String url) openUrl = (url) async {
  try {
    await Process.run('xdg-open', [url]);
  } catch (_) {
    /* no browser to open: nothing to do */
  }
};

const monthAbbr = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// When something was played, relative to now: "Just now", "3 min ago", "2 h ago", "Yesterday", "5 days ago", then a date.
String fmtWhen(int epochMs, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final at = DateTime.fromMillisecondsSinceEpoch(epochMs);
  final d = n.difference(at);
  if (d.inMinutes < 1) return tr('when.now');
  if (d.inMinutes < 60) return tr('when.min', {'n': d.inMinutes});
  if (d.inHours < 24) return tr('when.hour', {'n': d.inHours});
  final days = DateTime(
    n.year,
    n.month,
    n.day,
  ).difference(DateTime(at.year, at.month, at.day)).inDays;
  if (days == 1) return tr('when.yesterday');
  if (days < 7) return tr('when.days', {'n': days});
  final date = '${monthAbbr[at.month - 1]} ${at.day}';
  return at.year == n.year ? date : '$date, ${at.year}';
}

/// Ticks every 20 s, but only while something listens, so "3 min ago" labels stay current without an idle timer.
class _Ticker extends ChangeNotifier {
  Timer? _t;
  @override
  void addListener(VoidCallback l) {
    super.addListener(l);
    _t ??= Timer.periodic(
      const Duration(seconds: 20),
      (_) => notifyListeners(),
    );
  }

  @override
  void removeListener(VoidCallback l) {
    super.removeListener(l);
    if (!hasListeners) {
      _t?.cancel();
      _t = null;
    }
  }
}

final _ticker = _Ticker();

/// A short label that is worked out again every 20 s while it is on screen (relative times).
class WhenText extends StatelessWidget {
  const WhenText(this.label, {super.key, this.style});
  final String Function() label;
  final TextStyle? style;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _ticker,
    builder: (context, _) => Text(
      label(),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.right,
      style: style,
    ),
  );
}

/// The player bar is a rounded dock floating above the bottom edge.
const double playerBarMargin = 12;

/// Height of the dock itself.
double playerBarDock(bool narrow, bool integrated) =>
    narrow ? (integrated ? 148 : 160) : 108;

/// Space the bar takes at the bottom of the window (dock + margin).
double playerBarExtent(double windowWidth) =>
    playerBarDock(windowWidth < 900, false) + playerBarMargin;

/// Decode size for a cover shown [logical] px wide: a few fixed buckets instead of "exactly what fits", so resizing a
/// grid (window drag, sidebar animation) does not make every tile decode its image again on every frame.
int coverPx(BuildContext context, double logical) {
  final px = logical * MediaQuery.devicePixelRatioOf(context);
  for (final b in const [96, 160, 256, 384, 512, 768]) {
    if (px <= b) return b;
  }
  return 1024;
}

/// Frame builder that fades an image in when it had to be decoded (an already-decoded one is drawn at once).
ImageFrameBuilder _fadeIn(Widget placeholder) => (context, child, frame, sync) {
  if (sync) return child;
  return Stack(
    fit: StackFit.expand,
    children: [
      frame == null ? placeholder : const SizedBox.shrink(),
      AnimatedOpacity(
        opacity: frame == null ? 0 : 1,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        child: child,
      ),
    ],
  );
};

/// Image that fades in when it had to be decoded (an already-decoded one is drawn at once, so scrolling does not flicker).
Widget fadingImage(
  File f,
  double w,
  double h,
  int cacheWidth,
  Widget placeholder,
) => Image.file(
  f,
  width: w,
  height: h,
  fit: BoxFit.cover,
  cacheWidth: cacheWidth,
  gaplessPlayback: true,
  errorBuilder: (_, _, _) => placeholder,
  frameBuilder: _fadeIn(placeholder),
);

/// A cover from Last.fm (a picture on their servers) for a history entry that is not in the library.
class FmCover extends StatelessWidget {
  const FmCover(this.url, {super.key, this.size = 48, this.radius = 12});
  final String? url;
  final double size, radius;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final placeholder = ColoredBox(
      color: cs.surfaceContainerHighest,
      child: Center(
        child: Icon(
          Icons.music_note,
          size: size * 0.45,
          color: cs.onSurfaceVariant.withValues(alpha: .6),
        ),
      ),
    );
    final u = url;
    return SizedBox(
      width: size,
      height: size,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: u == null
            ? placeholder
            : Image.network(
                u,
                width: size,
                height: size,
                fit: BoxFit.cover,
                cacheWidth: coverPx(context, size),
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => placeholder,
                frameBuilder: _fadeIn(placeholder),
              ),
      ),
    );
  }
}

/// Cover art with graceful placeholder; resolves via the library's cover cache.
class CoverArt extends StatelessWidget {
  const CoverArt(
    this.track, {
    super.key,
    this.size = 48,
    this.radius = 12,
    this.round = false,
  });
  final Track? track;
  final double size, radius;
  final bool round;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final placeholder = ColoredBox(
      color: cs.surfaceContainerHighest,
      child: Center(
        child: Icon(
          Icons.music_note,
          size: size * 0.45,
          color: cs.onSurfaceVariant.withValues(alpha: .6),
        ),
      ),
    );
    Widget child = placeholder;
    final t = track;
    if (t != null) {
      final px = coverPx(context, size);
      final now = app.lib.coverNow(t);
      if (now.known) {
        if (now.file != null)
          child = fadingImage(now.file!, size, size, px, placeholder);
      } else {
        child = FutureBuilder<File?>(
          future: app.lib.coverFor(t),
          builder: (c, snap) {
            final f = snap.data;
            return f == null
                ? placeholder
                : fadingImage(f, size, size, px, placeholder);
          },
        );
      }
    }
    return SizedBox(
      width: size,
      height: size,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(round ? size : radius),
        child: child,
      ),
    );
  }
}

/// Artist picture (local file or fetched), falling back to the artist's first album cover while loading / if none.
class ArtistArt extends StatelessWidget {
  const ArtistArt(this.artist, {super.key, this.size = 48, this.round = true});
  final Group artist;
  final double size;
  final bool round;

  @override
  Widget build(BuildContext context) {
    final fallback = CoverArt(
      artist.tracks.first,
      size: size,
      radius: Shapes.md,
      round: round,
    );
    final px = coverPx(context, size);
    return FutureBuilder<File?>(
      future: app.artistImages.imageFor(artist.name, artist.tracks),
      builder: (c, snap) {
        final f = snap.data;
        if (f == null) return fallback;
        return SizedBox(
          width: size,
          height: size,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(round ? size : Shapes.md),
            child: fadingImage(f, size, size, px, fallback),
          ),
        );
      },
    );
  }
}

Future<String?> promptText(
  BuildContext context, {
  required String title,
  required String label,
  String value = '',
  String? cta,
}) {
  final ctl = TextEditingController(text: value)
    ..selection = TextSelection(baseOffset: 0, extentOffset: value.length);
  return showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: ctl,
        autofocus: true,
        decoration: InputDecoration(labelText: label),
        onSubmitted: (v) =>
            v.trim().isEmpty ? null : Navigator.pop(c, v.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: Text(tr('common.cancel')),
        ),
        FilledButton(
          onPressed: () => ctl.text.trim().isEmpty
              ? null
              : Navigator.pop(c, ctl.text.trim()),
          child: Text(cta ?? tr('common.save')),
        ),
      ],
    ),
  );
}

Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String text,
  required String cta,
}) async =>
    (await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(tr('common.cancel')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(c).colorScheme.error,
              foregroundColor: Theme.of(c).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(c, true),
            child: Text(cta),
          ),
        ],
      ),
    )) ??
    false;

/// Cover choice inside the tag dialogs: keep as is, replace with a chosen image, or remove.
class _CoverChoice {
  List<int>? bytes;
  String mime = 'image/jpeg';
  String? name;
  bool remove = false;
}

Widget _tagField(
  TextEditingController c,
  String label, {
  bool num = false,
  Key? key,
}) => Padding(
  padding: const EdgeInsets.only(bottom: 10),
  child: TextField(
    key: key,
    controller: c,
    keyboardType: num ? TextInputType.number : null,
    decoration: InputDecoration(labelText: label, isDense: true),
  ),
);

String? _nz(TextEditingController c) =>
    c.text.trim().isEmpty ? null : c.text.trim();

Widget _coverEditor(
  BuildContext context,
  StateSetter set,
  _CoverChoice cover,
  Track preview,
) {
  final cs = Theme.of(context).colorScheme;
  return Row(
    children: [
      if (cover.bytes != null)
        ClipRRect(
          borderRadius: BorderRadius.circular(Shapes.md),
          child: Image.memory(
            Uint8List.fromList(cover.bytes!),
            width: 72,
            height: 72,
            fit: BoxFit.cover,
          ),
        )
      else if (cover.remove)
        Container(
          width: 72,
          height: 72,
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(Shapes.md),
          ),
          child: const Icon(Icons.hide_image_outlined),
        )
      else
        CoverArt(preview, size: 72, radius: Shapes.md),
      const SizedBox(width: 12),
      Expanded(
        child: Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            OutlinedButton.icon(
              key: const ValueKey('cover-choose'),
              icon: const Icon(Icons.image_outlined),
              label: Text(tr('tags.cover.choose')),
              onPressed: () async {
                final path = await pickImage(context);
                if (path == null) return;
                final bytes = File(path).readAsBytesSync();
                set(() {
                  cover.bytes = bytes;
                  cover.mime = path.toLowerCase().endsWith('.png')
                      ? 'image/png'
                      : 'image/jpeg';
                  cover.name = path.split('/').last;
                  cover.remove = false;
                });
              },
            ),
            TextButton(
              key: const ValueKey('cover-remove'),
              onPressed: () => set(() {
                cover.bytes = null;
                cover.remove = true;
              }),
              child: Text(tr('tags.cover.remove')),
            ),
            if (cover.name != null)
              Text(
                cover.name!,
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
          ],
        ),
      ),
    ],
  );
}

Future<void> editTagsDialog(BuildContext context, Track t) async {
  final f = {
    'title': TextEditingController(text: t.title),
    'artist': TextEditingController(text: t.artist),
    'album': TextEditingController(text: t.album),
    'albumArtist': TextEditingController(text: t.albumArtist),
    'genre': TextEditingController(text: t.genre),
    'year': TextEditingController(text: t.year?.toString() ?? ''),
    'track': TextEditingController(text: t.trackNo?.toString() ?? ''),
    'disc': TextEditingController(text: t.discNo?.toString() ?? ''),
  };
  final cover = _CoverChoice();
  await showDialog<void>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: Text(tr('tags.title')),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('tags.warn'), style: Theme.of(c).textTheme.bodySmall),
                const SizedBox(height: 12),
                _coverEditor(c, set, cover, t),
                const SizedBox(height: 14),
                _tagField(
                  f['title']!,
                  tr('tags.title.f'),
                  key: const ValueKey('tag-title'),
                ),
                _tagField(
                  f['artist']!,
                  tr('tags.artist.f'),
                  key: const ValueKey('tag-artist'),
                ),
                _tagField(
                  f['album']!,
                  tr('tags.album.f'),
                  key: const ValueKey('tag-album'),
                ),
                _tagField(
                  f['albumArtist']!,
                  tr('tags.albumArtist.f'),
                  key: const ValueKey('tag-albumArtist'),
                ),
                _tagField(
                  f['genre']!,
                  tr('tags.genre.f'),
                  key: const ValueKey('tag-genre'),
                ),
                Row(
                  children: [
                    Expanded(
                      child: _tagField(
                        f['year']!,
                        tr('tags.year.f'),
                        num: true,
                        key: const ValueKey('tag-year'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _tagField(
                        f['track']!,
                        tr('tags.track.f'),
                        num: true,
                        key: const ValueKey('tag-track'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _tagField(
                        f['disc']!,
                        tr('tags.disc.f'),
                        num: true,
                        key: const ValueKey('tag-disc'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text(tr('common.cancel')),
          ),
          FilledButton(
            key: const ValueKey('tags-save'),
            onPressed: () async {
              try {
                await app.lib.editTags(
                  t,
                  title: _nz(f['title']!),
                  artist: _nz(f['artist']!),
                  album: _nz(f['album']!),
                  albumArtist: _nz(f['albumArtist']!),
                  genre: _nz(f['genre']!),
                  year: int.tryParse(f['year']!.text),
                  trackNo: int.tryParse(f['track']!.text),
                  discNo: int.tryParse(f['disc']!.text),
                  coverBytes: cover.bytes,
                  coverMime: cover.mime,
                  removeCover: cover.remove,
                );
                if (c.mounted) Navigator.pop(c);
                app.toast(tr('tags.saved'));
              } catch (e) {
                app.toast(tr('toast.error', {'msg': '$e'}));
              }
            },
            child: Text(tr('common.save')),
          ),
        ],
      ),
    ),
  );
}

/// Edits fields shared by every track of an album (name, album artist, genre, year, cover).
Future<void> editAlbumDialog(BuildContext context, Album album) async {
  String? same(String? Function(Track) get) {
    final v = album.tracks.map(get).toSet();
    return v.length == 1 ? v.first : null;
  }

  final f = {
    'album': TextEditingController(text: album.name),
    'albumArtist': TextEditingController(text: album.artist),
    'genre': TextEditingController(text: same((t) => t.genre) ?? ''),
    'year': TextEditingController(text: same((t) => t.year?.toString()) ?? ''),
  };
  final cover = _CoverChoice();
  await showDialog<void>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: Text(tr('tags.album.title', {'n': album.tracks.length})),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('tags.warn'), style: Theme.of(c).textTheme.bodySmall),
                const SizedBox(height: 12),
                _coverEditor(c, set, cover, album.tracks.first),
                const SizedBox(height: 14),
                _tagField(
                  f['album']!,
                  tr('tags.album.f'),
                  key: const ValueKey('album-name'),
                ),
                _tagField(
                  f['albumArtist']!,
                  tr('tags.albumArtist.f'),
                  key: const ValueKey('album-artist'),
                ),
                _tagField(
                  f['genre']!,
                  tr('tags.genre.f'),
                  key: const ValueKey('album-genre'),
                ),
                _tagField(
                  f['year']!,
                  tr('tags.year.f'),
                  num: true,
                  key: const ValueKey('album-year'),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text(tr('common.cancel')),
          ),
          FilledButton(
            key: const ValueKey('album-save'),
            onPressed: () async {
              try {
                final newKey =
                    '${_nz(f['albumArtist']!) ?? album.artist}\t${_nz(f['album']!) ?? album.name}';
                await app.lib.editAlbum(
                  album.tracks.toList(),
                  album: _nz(f['album']!),
                  albumArtist: _nz(f['albumArtist']!),
                  genre: _nz(f['genre']!),
                  year: int.tryParse(f['year']!.text),
                  coverBytes: cover.bytes,
                  coverMime: cover.mime,
                  removeCover: cover.remove,
                );
                if (c.mounted) Navigator.pop(c);
                if (app.dest.kind == Kind.album && newKey != album.key) {
                  app.stack[app.stack.length - 1] = Dest(
                    Kind.album,
                    newKey,
                  ); // the page now lives under its new key
                  app.go(Kind.album, newKey);
                }
                app.toast(tr('tags.saved'));
              } catch (e) {
                app.toast(tr('toast.error', {'msg': '$e'}));
              }
            },
            child: Text(tr('common.save')),
          ),
        ],
      ),
    ),
  );
}

void trackInfoDialog(BuildContext context, Track t) {
  Widget row(String k, String v) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 90,
          child: Text(
            k,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Expanded(child: SelectableText(v)),
      ],
    ),
  );
  showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(t.title),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            row(tr('info.path'), t.path),
            row(tr('info.format'), audioFormatLine(t) ?? t.format),
            row(tr('info.genre'), t.genre),
            row(tr('info.plays'), '${t.plays}'),
          ],
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(c),
          child: Text(tr('common.close')),
        ),
      ],
    ),
  );
}

/// Shows a menu right next to what opened it: [from] is the button (its box is the anchor), [at] a point such as the pointer.
/// The menu goes under the anchor, with its right edge level with the anchor's when the anchor is in the right half of the
/// window and its left edge otherwise (so a button at the end of a row gets a menu that grows leftwards from it). With no
/// room below it goes above; with room in neither it takes the side with more room and scrolls, so it never covers the
/// button that opened it.
Future<T?> showAnchoredMenu<T>({
  required BuildContext context,
  required List<PopupMenuEntry<T>> items,
  BuildContext? from,
  Offset? at,
}) {
  assert(from != null || at != null);
  final overlay =
      Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
  final Rect anchor;
  if (from != null) {
    final box = from.findRenderObject()! as RenderBox;
    anchor = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
  } else {
    anchor = overlay.globalToLocal(at!) & Size.zero;
  }
  const margin = 8.0; // the menu keeps this far from the edge of the window
  final height = overlay.size.height;
  final wanted = items.fold<double>(16, (h, i) => h + i.height);
  final below = height - anchor.bottom - margin;
  final above = anchor.top - margin;
  final double top, room;
  if (wanted <= below || (below >= above && wanted > above)) {
    top = anchor.bottom;
    room = below;
  } else {
    // above: the menu's bottom edge is at the anchor's top edge
    room = above;
    top = wanted <= above ? anchor.top - wanted : margin;
  }
  return showMenu<T>(
    context: context,
    constraints: BoxConstraints(maxHeight: room.clamp(112.0, double.infinity)),
    position: RelativeRect.fromLTRB(
      anchor.left,
      top,
      overlay.size.width - anchor.right,
      height - top,
    ),
    items: items,
  );
}

/// Shows the track context menu next to [from] (the button that opened it) or at [at] (the pointer). [list]/[index] give the
/// "Play" action its queue context.
Future<void> showTrackMenu(
  BuildContext context,
  Track t, {
  BuildContext? from,
  Offset? at,
  List<Track>? list,
  int index = 0,
}) async {
  PopupMenuItem<String> item(String v, IconData ic, String label) =>
      PopupMenuItem(
        value: v,
        height: 40,
        child: Row(
          children: [
            Icon(ic, size: 18),
            const SizedBox(width: 12),
            Text(label),
          ],
        ),
      );
  final artists = t.artists;
  final v = await showAnchoredMenu<String>(
    context: context,
    from: from,
    at: at,
    items: [
      item('play', Icons.play_arrow, tr('menu.play')),
      item('next', Icons.skip_next, tr('menu.playNext')),
      item('queue', Icons.queue_music, tr('menu.addQueue')),
      item('select', Icons.check_circle_outline, tr('menu.select')),
      const PopupMenuDivider(),
      item('album', Icons.album, tr('menu.goAlbum')),
      for (var i = 0; i < artists.length; i++)
        item(
          'artist:$i',
          Icons.person,
          artists.length == 1
              ? tr('menu.goArtist')
              : '${tr('menu.goArtist')}: ${artists[i]}',
        ),
      item('genre', Icons.sell, tr('menu.goGenre')),
      item('lyrics', Icons.lyrics, tr('player.lyrics')),
      item('tags', Icons.edit, tr('menu.editTags')),
      item('info', Icons.info_outline, tr('menu.info')),
      if (lastFmDetailsAvailable && !artists.first.startsWith('Unknown'))
        item('lastfm', Icons.query_stats, tr('menu.lastfm')),
    ],
  );
  if (v == null || !context.mounted) return;
  if (v.startsWith('artist:')) {
    app.go(Kind.artist, artists[int.parse(v.substring(7))]);
    return;
  }
  switch (v) {
    case 'play':
      app.player.playList(list ?? [t], list == null ? 0 : index);
    case 'next':
      app.player.playNext([t]);
      app.toast(tr('menu.playNext'));
    case 'queue':
      app.player.enqueue([t]);
      app.toast(tr('menu.addQueue'));
    case 'select':
      app.selection.toggle(
        (SelKind.track, t.path),
        scope: list,
        index: list == null ? -1 : index,
      );
    case 'album':
      app.go(Kind.album, t.albumKey);
    case 'genre':
      app.go(Kind.genre, t.genre);
    case 'lyrics':
      if (app.player.current != t) await app.player.playList([t], 0);
      app.openNowPlaying('lyrics');
    case 'tags':
      await editTagsDialog(context, t);
    case 'info':
      trackInfoDialog(context, t);
    case 'lastfm':
      await showLastFmDetails(
        context,
        artist: artists.first,
        track: t.title,
        album: t.album.isEmpty || t.album.startsWith('Unknown')
            ? null
            : t.album,
      );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState(
    this.icon,
    this.title, [
    this.desc,
    this.cta,
    this.onCta,
    Key? key,
  ]) : super(key: key);
  final IconData icon;
  final String title;
  final String? desc, cta;
  final VoidCallback? onCta;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 112,
              height: 112,
              decoration: ShapeDecoration(
                color: cs.secondaryContainer,
                shape: Shapes.rect(40),
              ),
              child: Icon(icon, size: 52, color: cs.onSecondaryContainer),
            ),
            const SizedBox(height: 20),
            Text(
              title,
              style: Theme.of(context).textTheme.headlineSmall,
              textAlign: TextAlign.center,
            ),
            if (desc != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  desc!,
                  style: TextStyle(color: cs.onSurfaceVariant),
                  textAlign: TextAlign.center,
                ),
              ),
            if (cta != null)
              Padding(
                padding: const EdgeInsets.only(top: 20),
                child: FilledButton.icon(
                  onPressed: onCta,
                  icon: const Icon(Icons.folder_open),
                  label: Text(cta!),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ───────────── system file chooser with fallback ─────────────

/// Folder chooser: the desktop's own dialog (portal / kdialog / zenity), else the in-app browser.
Future<String?> pickFolder(BuildContext context, {String? start}) async {
  final r = await app.chooser.chooseFolder(
    title: tr('fs.chooser.folder'),
    startDir: start,
  );
  if (r.status == ChooserStatus.picked) return r.first;
  if (r.status == ChooserStatus.cancelled || !context.mounted) return null;
  return browsePath(context, start: start);
}

Future<String?> pickImage(BuildContext context, {String? start}) async {
  const exts = ['.jpg', '.jpeg', '.png', '.webp'];
  final r = await app.chooser.chooseFile(
    title: tr('fs.chooser.image'),
    extensions: exts,
    startDir: start,
  );
  if (r.status == ChooserStatus.picked) return r.first;
  if (r.status == ChooserStatus.cancelled || !context.mounted) return null;
  return browsePath(
    context,
    start: start,
    pickFileExts: exts,
    title: tr('fs.chooser.image'),
  );
}

// ───────────── audio format line ─────────────

/// "FLAC • 906 kb/s • 44.1 kHz • Stereo" (parts are omitted when unknown). [info] is the live stream info for the playing track.
String? audioFormatLine(Track t, [AudioInfo? info]) {
  final parts = <String>[];
  if (t.format.isNotEmpty) parts.add(t.format);
  final br = t.effectiveBitrate;
  if (br != null) parts.add('${(br / 1000).round()} kb/s');
  final sr = info?.sampleRate ?? t.sampleRate;
  if (sr != null && sr > 0)
    parts.add('${(sr / 1000).toStringAsFixed(sr % 1000 == 0 ? 0 : 1)} kHz');
  final ch = info?.channels;
  if (ch != null && ch.isNotEmpty)
    parts.add('${ch[0].toUpperCase()}${ch.substring(1)}');
  return parts.isEmpty ? null : parts.join(' • ');
}

// ───────────── clickable text ─────────────

/// Text that behaves like a link: pointer cursor, underline on hover.
class LinkText extends StatefulWidget {
  const LinkText(
    this.text, {
    super.key,
    required this.onTap,
    this.style,
    this.maxLines = 1,
  });
  final String text;
  final VoidCallback onTap;
  final TextStyle? style;
  final int maxLines;
  @override
  State<LinkText> createState() => _LinkTextState();
}

class _LinkTextState extends State<LinkText> {
  bool hover = false;
  @override
  Widget build(BuildContext context) {
    final base = widget.style ?? DefaultTextStyle.of(context).style;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => hover = true),
      onExit: (_) => setState(() => hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Text(
          widget.text,
          maxLines: widget.maxLines,
          overflow: TextOverflow.ellipsis,
          style: base.copyWith(
            decoration: hover ? TextDecoration.underline : TextDecoration.none,
          ),
        ),
      ),
    );
  }
}

/// "RAYE, Al Green": every artist is its own link to that artist's page.
class ArtistLinks extends StatelessWidget {
  const ArtistLinks(this.track, {super.key, this.style});
  final Track track;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final artists = track.artists;
    final base = style ?? DefaultTextStyle.of(context).style;
    return ClipRect(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < artists.length; i++) ...[
            if (i > 0) Text(', ', style: base),
            Flexible(
              child: LinkText(
                artists[i],
                style: base,
                onTap: () => app.go(Kind.artist, artists[i]),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Soft pill behind a piece of text or a group of controls (title, time, format…), PowerAmp-style.
class Bubble extends StatelessWidget {
  const Bubble({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
    this.radius = 999,
    this.alpha = .10,
    this.onTap,
    this.slot,
  });

  /// When set, the bubble takes part in the play bar ↔ Now playing flight (see flight.dart).
  final String? slot;
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius, alpha;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final box = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: cs.onSurface.withValues(alpha: alpha),
        borderRadius: BorderRadius.circular(radius),
      ),
      child: child,
    );
    final w = onTap == null
        ? box
        : MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(onTap: onTap, child: box),
          );
    return slot == null ? w : FlightHide(child: Probe(slot!, child: w));
  }
}
