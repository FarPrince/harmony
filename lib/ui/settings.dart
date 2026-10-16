import 'package:flutter/material.dart';

import '../core/i18n.dart';
import 'app_state.dart';
import 'expressive.dart';
import 'lastfm_section.dart';
import 'widgets.dart';

class SettingsView extends StatelessWidget {
  const SettingsView({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return ListenableBuilder(
      listenable: Listenable.merge([
        app.lib,
        app.player,
        langNotifier,
        app.desktopAccent,
      ]),
      builder: (context, _) {
        final lib = app.lib;
        Widget section(String t) => Padding(
          padding: const EdgeInsets.fromLTRB(8, 28, 8, 10),
          child: Text(t, style: tt.titleMedium?.copyWith(color: cs.primary)),
        );
        Widget box(List<Widget> c) => SegmentedList(children: c);
        // Flexible row (wraps on narrow windows) instead of ListTile.trailing, which breaks with wide controls.
        Widget row(String title, Widget control, {String? sub}) {
          final label = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title),
              if (sub != null)
                Text(
                  sub,
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
            ],
          );
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: LayoutBuilder(
              builder: (c, box) => box.maxWidth > 560
                  ? Row(
                      children: [
                        Expanded(child: label),
                        const SizedBox(width: 16),
                        Flexible(
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: control,
                          ),
                        ),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [label, const SizedBox(height: 8), control],
                    ),
            ),
          );
        }

        final st = [
          ('stats.tracks', '${lib.tracks.length}'),
          ('stats.albums', '${lib.albums.length}'),
          ('stats.artists', '${lib.artists.length}'),
          ('stats.duration', fmtLong(lib.totalDuration)),
          ('stats.plays', '${lib.tracks.fold<int>(0, (s, t) => s + t.plays)}'),
        ];
        const keys = [
          ('Space', 'shortcut.playPause'),
          ('← / →', 'shortcut.seek'),
          ('Shift + ← / →', 'shortcut.skip'),
          ('↑ / ↓', 'shortcut.volume'),
          ('M', 'shortcut.mute'),
          ('S', 'shortcut.shuffle'),
          ('R', 'shortcut.repeat'),
          ('L', 'shortcut.lyrics'),
          ('Q', 'shortcut.queue'),
          ('Ctrl + ← / →', 'shortcut.history'),
          ('B', 'shortcut.sidebar'),
          ('/  or  Ctrl + F', 'shortcut.search'),
        ];
        const tabLabels = {
          Kind.tracks: 'nav.tracks',
          Kind.albums: 'nav.albums',
          Kind.artists: 'nav.artists',
          Kind.genres: 'nav.genres',
          Kind.added: 'nav.added',
          Kind.recent: 'nav.recent',
          Kind.most: 'nav.mostPlayed',
          Kind.charts: 'nav.charts',
        };

        return ListView(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
          children: [
            Text(tr('nav.settings'), style: tt.displaySmall),
            section(tr('settings.library')),
            box([
              row(
                tr('settings.folders'),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      key: const ValueKey('add-folder'),
                      icon: const Icon(Icons.add),
                      label: Text(tr('settings.addFolder')),
                      onPressed: () async {
                        final dir = await pickFolder(
                          context,
                          start: lib.folders.isEmpty ? null : lib.folders.last,
                        );
                        if (dir != null) lib.addFolder(dir);
                      },
                    ),
                  ],
                ),
              ),
              if (lib.folders.isEmpty)
                ListTile(
                  title: Text(
                    tr('settings.noFolders'),
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                ),
              for (final f in lib.folders)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.folder),
                  title: Text(f, overflow: TextOverflow.ellipsis),
                  trailing: IconButton(
                    tooltip: tr('common.remove'),
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => lib.removeFolder(f),
                  ),
                ),
              row(
                tr('settings.refresh'),
                OutlinedButton.icon(
                  key: const ValueKey('refresh-library'),
                  icon: const Icon(Icons.refresh),
                  label: Text(tr('settings.refresh')),
                  onPressed: lib.scanning ? null : lib.refresh,
                ),
                sub: tr('settings.refresh.desc'),
              ),
              row(
                tr('settings.reindex'),
                OutlinedButton.icon(
                  key: const ValueKey('reindex-library'),
                  icon: const Icon(Icons.restart_alt),
                  label: Text(tr('settings.reindex')),
                  onPressed: lib.scanning
                      ? null
                      : () async {
                          if (await confirm(
                            context,
                            title: tr('settings.reindex'),
                            text: tr('settings.reindex.warning'),
                            cta: tr('settings.reindex'),
                          ))
                            lib.reindex();
                        },
                ),
                sub: tr('settings.reindex.desc'),
              ),
              SwitchListTile(
                key: const ValueKey('refresh-on-start'),
                title: Text(tr('settings.refreshOnStart')),
                value: lib.cfgGet('refreshOnStart', true),
                onChanged: (v) => lib.cfgSet('refreshOnStart', v),
              ),
              if (lib.scanning)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                  child: Row(
                    children: [
                      const LoadingShape(size: 40),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              tr('settings.scanning', {
                                'done': lib.scanDone,
                                'total': lib.scanTotal,
                              }),
                            ),
                            const SizedBox(height: 8),
                            ClipRRect(
                              borderRadius: Shapes.r(Shapes.full),
                              child: LinearProgressIndicator(
                                minHeight: 8,
                                value: lib.scanTotal == 0
                                    ? null
                                    : lib.scanDone / lib.scanTotal,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              if (lib.scanError != null)
                ListTile(
                  title: Text(
                    lib.scanError!,
                    style: TextStyle(color: cs.error),
                  ),
                ),
              row(
                tr('settings.lyricsFolders'),
                OutlinedButton.icon(
                  icon: const Icon(Icons.add),
                  label: Text(tr('settings.addFolder')),
                  onPressed: () async {
                    final dir = await pickFolder(context);
                    if (dir != null) lib.addLyricsFolder(dir);
                  },
                ),
                sub: tr('settings.lyricsFolders.desc'),
              ),
              for (final f in lib.lyricsFolders)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.lyrics),
                  title: Text(f, overflow: TextOverflow.ellipsis),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => lib.removeLyricsFolder(f),
                  ),
                ),
              SwitchListTile(
                title: Text(tr('settings.lyricsFiles')),
                value: lib.cfgGet('lyricsFiles', true),
                onChanged: (v) => lib.cfgSet('lyricsFiles', v),
              ),
            ]),
            section(tr('settings.tabs')),
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                tr('settings.tabs.desc'),
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
              ),
            ),
            box([
              for (final k in tabKinds)
                SwitchListTile(
                  key: ValueKey('tab-${k.name}'),
                  title: Text(tr(tabLabels[k]!)),
                  value: app.tabVisible(k),
                  // the last visible tab can't be switched off
                  onChanged: app.tabVisible(k) && app.visibleTabs.length == 1
                      ? null
                      : (v) => app.setTabVisible(k, v),
                ),
            ]),
            section(tr('settings.appearance')),
            box([
              row(
                tr('settings.theme'),
                ConnectedButtonGroup<String>(
                  segments: [
                    for (final v in const ['system', 'dark', 'light'])
                      GroupSegment(v, tr('settings.theme.$v')),
                  ],
                  selected: lib.cfgGet('theme', 'system'),
                  onChanged: (v) => lib.cfgSet('theme', v),
                ),
              ),
              row(
                tr('settings.accent'),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    Tooltip(
                      message: tr('settings.accent.desktop'),
                      child: _Swatch(
                        key: const ValueKey('accent-desktop'),
                        color:
                            app.desktopAccent.color ??
                            cs.surfaceContainerHighest,
                        selected: app.followDesktopAccent,
                        icon: Icons.desktop_windows,
                        onTap: () => lib.cfgSet('accentMode', 'desktop'),
                      ),
                    ),
                    for (final a in accents)
                      _Swatch(
                        key: ValueKey('accent-${a.toARGB32()}'),
                        color: a,
                        selected:
                            !app.followDesktopAccent &&
                            app.customAccent.toARGB32() == a.toARGB32(),
                        onTap: () {
                          lib.cfgSet('accent', a.toARGB32(), notify: false);
                          lib.cfgSet('accentMode', 'custom');
                        },
                      ),
                  ],
                ),
              ),
              SwitchListTile(
                title: Text(tr('settings.artistImages')),
                subtitle: Text(tr('settings.artistImages.desc')),
                value: lib.cfgGet('artistImagesOnline', true),
                onChanged: (v) {
                  lib.cfgSet('artistImagesOnline', v);
                  app.artistImages.reset();
                },
              ),
              SwitchListTile(
                title: Text(tr('settings.dynamicColor')),
                subtitle: Text(tr('settings.dynamicColor.desc')),
                value: app.dynamicColor,
                onChanged: (v) {
                  lib.cfgSet('dynamicColor', v);
                  app.updateDynamicScheme();
                },
              ),
            ]),
            section(tr('settings.nowPlaying')),
            box([
              SwitchListTile(
                key: const ValueKey('np-palette'),
                title: Text(tr('np.palette')),
                value: app.npPalette,
                onChanged: (v) => lib.cfgSet('np.palette', v),
              ),
              SwitchListTile(
                key: const ValueKey('np-autoopen'),
                title: Text(tr('np.autoOpen')),
                value: app.npAutoOpen,
                onChanged: (v) => lib.cfgSet('np.autoOpen', v),
              ),
              SwitchListTile(
                key: const ValueKey('np-format'),
                title: Text(tr('np.audioFormat')),
                value: app.npAudioFormat,
                onChanged: (v) => lib.cfgSet('np.audioFormat', v),
              ),
            ]),
            section(tr('settings.lastfm')),
            const LastFmSection(),
            section(tr('settings.stats')),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final (i, (k, v)) in st.indexed)
                  // identical size and shape, alternating tones; a long value (51 h 18 min) shrinks to fit instead of wrapping
                  Container(
                    key: ValueKey('stat-$k'),
                    width: 168,
                    height: 96,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 14,
                    ),
                    decoration: ShapeDecoration(
                      color: i.isEven
                          ? cs.primaryContainer
                          : cs.tertiaryContainer,
                      shape: Shapes.rect(Shapes.xl),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            v,
                            maxLines: 1,
                            style: tt.headlineSmall?.copyWith(
                              color: i.isEven
                                  ? cs.onPrimaryContainer
                                  : cs.onTertiaryContainer,
                            ),
                          ),
                        ),
                        Text(
                          tr(k),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color:
                                (i.isEven
                                        ? cs.onPrimaryContainer
                                        : cs.onTertiaryContainer)
                                    .withValues(alpha: .8),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            section(tr('settings.shortcuts')),
            box([
              for (final (k, l) in keys)
                ListTile(
                  dense: true,
                  leading: SizedBox(
                    width: 120,
                    child: Text(
                      k,
                      style: const TextStyle(fontFamily: 'monospace'),
                    ),
                  ),
                  title: Text(tr(l)),
                ),
            ]),
            section(tr('settings.about')),
            Text(
              tr('about.text'),
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
          ],
        );
      },
    );
  }
}

/// Color choice: a circle that morphs into a rounded square with a check when selected.
class _Swatch extends StatelessWidget {
  const _Swatch({
    super.key,
    required this.color,
    required this.selected,
    required this.onTap,
    this.icon,
  });
  final Color color;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final fg = ThemeData.estimateBrightnessForColor(color) == Brightness.dark
        ? Colors.white
        : Colors.black;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: selected ? 1.0 : 0.0),
      duration: Motion.fastSpatial.duration,
      curve: Motion.fastSpatial,
      builder: (context, t, _) {
        final shape = RoundedRectangleBorder(
          borderRadius: BorderRadius.circular((18 - 8 * t).clamp(4.0, 18.0)),
        );
        return Material(
          color: color,
          shape: shape,
          clipBehavior: Clip.antiAlias,
          animationDuration: Duration.zero,
          child: InkWell(
            customBorder: shape,
            onTap: onTap,
            child: SizedBox(
              width: 36,
              height: 36,
              child: Center(
                child: selected
                    ? Icon(Icons.check, size: 20, color: fg)
                    : (icon == null
                          ? null
                          : Icon(
                              icon,
                              size: 16,
                              color: fg.withValues(alpha: .8),
                            )),
              ),
            ),
          ),
        );
      },
    );
  }
}
