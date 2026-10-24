import 'package:flutter/material.dart';

import '../core/i18n.dart';
import 'app_state.dart';
import 'expressive.dart';
import 'widgets.dart' show count, showAnchoredMenu;

/// Plays, plays next or queues everything selected, then clears the selection.
void runSelection(String action) {
  final sel = app.selection;
  final tracks = sel.tracks(app.lib);
  sel.clear();
  if (tracks.isEmpty) return;
  final what = count('track', tracks.length);
  switch (action) {
    case 'play':
      app.player.playAll(tracks);
    case 'shuffle':
      app.player.playShuffled(tracks);
    case 'next':
      app.player.playNext(tracks);
      app.toast(tr('sel.next', {'tracks': what}));
    case 'queue':
      app.player.enqueue(tracks);
      app.toast(tr('sel.queued', {'tracks': what}));
  }
}

/// The menu a right click (or long press) on something selected opens: it acts on the whole selection.
Future<void> showSelectionMenu(
  BuildContext context, {
  BuildContext? from,
  Offset? at,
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
  final v = await showAnchoredMenu<String>(
    context: context,
    from: from,
    at: at,
    items: [
      PopupMenuItem(
        enabled: false,
        height: 32,
        child: Text(tr('sel.count', {'n': app.selection.length})),
      ),
      item('play', Icons.play_arrow, tr('menu.play')),
      item('shuffle', Icons.shuffle, tr('common.shuffle')),
      item('next', Icons.skip_next, tr('menu.playNext')),
      item('queue', Icons.queue_music, tr('menu.addQueue')),
      const PopupMenuDivider(),
      item('clear', Icons.close, tr('sel.clear')),
    ],
  );
  if (v == null) return;
  v == 'clear' ? app.selection.clear() : runSelection(v);
}

/// Floats at the bottom of the page while anything is selected: how much, and what to do with it.
class SelectionBar extends StatefulWidget {
  const SelectionBar({super.key});
  @override
  State<SelectionBar> createState() => _SelectionBarState();
}

class _SelectionBarState extends State<SelectionBar> {
  int _shown = 0; // the count it showed last, kept while it slides away

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: app.selection,
      builder: (context, _) {
        final on = app.selection.active;
        if (on) _shown = app.selection.length;
        return IgnorePointer(
          ignoring: !on,
          child: AnimatedSlide(
            offset: on ? Offset.zero : const Offset(0, 1.4),
            duration: Motion.fastSpatial.duration,
            curve: Motion.fastSpatial,
            child: AnimatedOpacity(
              opacity: on ? 1 : 0,
              duration: Motion.fastSpatial.duration,
              child: _shown == 0
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.all(16),
                      child: Material(
                        key: on ? const ValueKey('sel-bar') : null,
                        color: cs.secondaryContainer,
                        elevation: 3,
                        shape: const StadiumBorder(),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                          child: Wrap(
                            spacing: 4,
                            runSpacing: 4,
                            alignment: WrapAlignment.center,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              IconButton(
                                key: const ValueKey('sel-clear'),
                                tooltip: tr('sel.clear'),
                                color: cs.onSecondaryContainer,
                                icon: const Icon(Icons.close),
                                onPressed: app.selection.clear,
                              ),
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: Text(
                                  tr('sel.count', {'n': _shown}),
                                  style: TextStyle(
                                    color: cs.onSecondaryContainer,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              FilledButton.icon(
                                key: const ValueKey('sel-play'),
                                onPressed: () => runSelection('play'),
                                icon: const Icon(Icons.play_arrow),
                                label: Text(tr('common.play')),
                              ),
                              IconButton(
                                key: const ValueKey('sel-shuffle'),
                                tooltip: tr('common.shuffle'),
                                color: cs.onSecondaryContainer,
                                icon: const Icon(Icons.shuffle),
                                onPressed: () => runSelection('shuffle'),
                              ),
                              TextButton.icon(
                                key: const ValueKey('sel-next'),
                                onPressed: () => runSelection('next'),
                                icon: const Icon(Icons.skip_next),
                                label: Text(tr('menu.playNext')),
                              ),
                              TextButton.icon(
                                key: const ValueKey('sel-queue'),
                                onPressed: () => runSelection('queue'),
                                icon: const Icon(Icons.queue_music),
                                label: Text(tr('menu.addQueue')),
                              ),
                            ],
                          ),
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
