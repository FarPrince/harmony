import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show HardwareKeyboard;

import '../core/library.dart';
import '../core/models.dart';

enum SelKind { track, album, artist, genre }

/// One selected thing: a track (by path), an album (by key), an artist or a genre (by name).
typedef SelItem = (SelKind, String);

/// The tracks of an artist, as the artist's page lists them: by album, then track number.
List<Track> artistTracks(Group a) => [...a.tracks]
  ..sort((x, y) {
    final c = x.album.compareTo(y.album);
    return c != 0 ? c : (x.trackNo ?? 0).compareTo(y.trackNo ?? 0);
  });

/// The tracks of a genre, as the genre's page lists them: by artist.
List<Track> genreTracks(Group g) =>
    [...g.tracks]..sort((a, b) => a.artist.compareTo(b.artist));

/// What is selected on the current page (tracks, albums, artists, genres, or a mix of them on the search page), for
/// playing them, playing them next or adding them to the queue all at once. Ctrl+click picks one more (or drops it),
/// Shift+click picks everything between the last pick and this one; while anything is selected a plain click picks too.
/// The selection is cleared when the page changes.
class Selection extends ChangeNotifier {
  final _items = <SelItem>{}; // in the order they were picked
  Object? _scope; // the list the last pick was made in, for Shift+click ranges
  int _anchor = -1;

  bool get active => _items.isNotEmpty;
  int get length => _items.length;
  Iterable<SelItem> get items => _items;
  bool contains(SelItem it) => _items.contains(it);

  void toggle(SelItem it, {Object? scope, int index = -1}) {
    if (!_items.remove(it)) _items.add(it);
    _scope = scope;
    _anchor = index;
    notifyListeners();
  }

  /// A click on the [index]th entry of [scope] (whose entries [at] gives). Returns false when the click is not a
  /// selection click (no modifier held and nothing selected yet): the caller does what a click normally does.
  bool tap(Object scope, int index, SelItem Function(int) at) {
    final kb = HardwareKeyboard.instance;
    if (kb.isShiftPressed && identical(scope, _scope) && _anchor >= 0) {
      for (var i = min(_anchor, index); i <= max(_anchor, index); i++) {
        _items.add(at(i));
      }
      _anchor = index;
      notifyListeners();
      return true;
    }
    if (kb.isControlPressed || kb.isShiftPressed || active) {
      toggle(at(index), scope: scope, index: index);
      return true;
    }
    return false;
  }

  void clear() {
    _scope = null;
    _anchor = -1;
    if (_items.isEmpty) return;
    _items.clear();
    notifyListeners();
  }

  /// Every selected track, albums, artists and genres in their pages' order, in the order they were picked; a track
  /// that two picks share (an album and its artist) comes once. What is no longer in [lib] is left out.
  List<Track> tracks(Library lib) {
    final seen = <String>{};
    return [
      for (final (kind, id) in _items)
        for (final t in switch (kind) {
          SelKind.track => [?lib.byPath[id]],
          SelKind.album => lib.albums[id]?.tracks ?? const <Track>[],
          SelKind.artist => switch (lib.artists[id]) {
            final a? => artistTracks(a),
            null => const <Track>[],
          },
          SelKind.genre => switch (lib.genres[id]) {
            final g? => genreTracks(g),
            null => const <Track>[],
          },
        })
          if (seen.add(t.path)) t,
    ];
  }
}
