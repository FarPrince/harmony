import 'dart:io';

import 'package:flutter/material.dart';

import '../core/i18n.dart';
import '../core/player.dart';
import 'app_state.dart';
import 'expressive.dart';
import 'now_playing.dart' show editLyrics;
import 'widgets.dart';

/// Overridable in tests; lists installed font families via fontconfig.
Future<List<String>> Function() fontLister = _listFonts;

Future<List<String>> _listFonts() async {
  try {
    final r = await Process.run('fc-list', [':', 'family']);
    if (r.exitCode != 0) return const [];
    final out = <String>{};
    for (final line in (r.stdout as String).split('\n')) {
      for (final f in line.split(',')) {
        final n = f.trim();
        if (n.isNotEmpty) out.add(n);
      }
    }
    return out.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  } catch (_) {
    return const [];
  }
}

/// A popover anchored above the play bar's right edge; tapping outside closes it. It grows out of the corner it is
/// anchored to with a spring.
Future<void> showPopover(
  BuildContext context,
  Widget Function(BuildContext) builder, {
  double width = 380,
}) {
  final screen = MediaQuery.sizeOf(context);
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'close',
    barrierColor: Colors.transparent,
    transitionDuration: Motion.spatial.duration,
    pageBuilder: (c, _, _) => SafeArea(
      child: Align(
        alignment: Alignment.bottomRight,
        child: Padding(
          padding: EdgeInsets.only(
            right: 16,
            bottom: playerBarExtent(screen.width) + 8,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: width,
              maxHeight: screen.height - 140,
            ),
            child: Material(
              elevation: 6,
              shadowColor: Colors.black,
              color: Theme.of(c).colorScheme.surfaceContainerHigh,
              shape: Shapes.rect(Shapes.xl),
              clipBehavior: Clip.antiAlias,
              child: builder(c),
            ),
          ),
        ),
      ),
    ),
    transitionBuilder: (c, anim, _, child) {
      final fade = CurvedAnimation(
        parent: anim,
        curve: Motion.effects,
        reverseCurve: Motion.effects.flipped,
      );
      final move = CurvedAnimation(
        parent: anim,
        curve: Motion.spatial,
        reverseCurve: Motion.spatial.flipped,
      );
      return FadeTransition(
        opacity: fade,
        child: ScaleTransition(
          alignment: Alignment.bottomRight,
          scale: Tween(begin: .86, end: 1.0).animate(move),
          child: child,
        ),
      );
    },
  );
}

Widget _panelHeader(BuildContext c, String title) => Padding(
  padding: const EdgeInsets.fromLTRB(20, 8, 8, 4),
  child: Row(
    children: [
      Expanded(child: Text(title, style: Theme.of(c).textTheme.titleLarge)),
      IconButton(
        tooltip: tr('common.close'),
        icon: const Icon(Icons.close),
        onPressed: () => Navigator.pop(c),
      ),
    ],
  ),
);

/// A numeric text field with an underline that stays in sync with outside changes while not focused.
class NumField extends StatefulWidget {
  const NumField({
    super.key,
    required this.value,
    required this.onSubmit,
    this.decimals = 2,
    this.width = 76,
  });
  final double value;
  final ValueChanged<double> onSubmit;
  final int decimals;
  final double width;
  @override
  State<NumField> createState() => _NumFieldState();
}

class _NumFieldState extends State<NumField> {
  late final TextEditingController ctl = TextEditingController(
    text: _fmt(widget.value),
  );
  final focus = FocusNode();
  String? _inFlight;
  String _fmt(double v) => v.toStringAsFixed(widget.decimals);

  @override
  void didUpdateWidget(NumField old) {
    super.didUpdateWidget(old);
    if (!focus.hasFocus && old.value != widget.value)
      ctl.text = _fmt(widget.value);
  }

  /// Applies the typed number once. Never re-commits stale text: the field is refreshed from the (possibly clamped)
  /// value after the parent has rebuilt, so pressing Enter and then leaving the field cannot undo the change.
  void _commit() {
    final v = double.tryParse(ctl.text.trim().replaceAll(',', '.'));
    // Enter and the focus loss that follows it arrive before the parent has rebuilt: apply each value once.
    if (v != null && _fmt(v) != _fmt(widget.value) && _fmt(v) != _inFlight) {
      _inFlight = _fmt(v);
      widget.onSubmit(v);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _inFlight = null;
      if (mounted) ctl.text = _fmt(widget.value);
    });
  }

  @override
  void dispose() {
    ctl.dispose();
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: widget.width,
    child: Focus(
      onFocusChange: (f) {
        if (!f) _commit();
      },
      child: TextField(
        controller: ctl,
        focusNode: focus,
        textAlign: TextAlign.center,
        keyboardType: const TextInputType.numberWithOptions(
          decimal: true,
          signed: true,
        ),
        decoration: const InputDecoration(
          isDense: true,
          filled: true,
          contentPadding: EdgeInsets.symmetric(vertical: 10),
        ),
        onSubmitted: (_) => _commit(),
      ),
    ),
  );
}

// ───────────── Audio control panel ─────────────

void showAudioPanel(BuildContext context) =>
    showPopover(context, (c) => const AudioPanel());

class AudioPanel extends StatelessWidget {
  const AudioPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Listenable.merge([app.player, app.lib]),
      builder: (context, _) {
        final p = app.player;
        Widget label(String t) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
          child: Text(t),
        );
        Widget sliderRow(
          Key key,
          IconData icon,
          double value,
          double min,
          double max,
          ValueChanged<double> on,
          Widget field, {
          int? divisions,
        }) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
          child: Row(
            children: [
              Icon(icon, size: 22, color: cs.onSurfaceVariant),
              Expanded(
                child: Slider(
                  key: key,
                  value: value.clamp(min, max),
                  min: min,
                  max: max,
                  divisions: divisions,
                  onChanged: on,
                ),
              ),
              field,
            ],
          ),
        );
        final divider = Divider(
          height: 10,
          color: cs.outlineVariant.withValues(alpha: .6),
        );
        return SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _panelHeader(context, tr('audio.title')),
              Divider(
                height: 1,
                color: cs.outlineVariant.withValues(alpha: .6),
              ),
              label(tr('audio.speed')),
              sliderRow(
                const ValueKey('audio-speed'),
                Icons.speed,
                p.speed,
                .5,
                2,
                p.setSpeed,
                NumField(
                  key: const ValueKey('audio-speed-field'),
                  value: p.speed,
                  onSubmit: p.setSpeed,
                ),
                divisions: 150,
              ),
              label(tr('audio.pitch')),
              sliderRow(
                const ValueKey('audio-pitch'),
                Icons.graphic_eq,
                p.pitch,
                .5,
                2,
                p.setPitch,
                NumField(
                  key: const ValueKey('audio-pitch-field'),
                  value: p.pitch,
                  onSubmit: p.setPitch,
                ),
                divisions: 150,
              ),
              label(tr('audio.boost')),
              sliderRow(
                const ValueKey('audio-boost'),
                Icons.speaker_outlined,
                p.boost.toDouble(),
                100,
                300,
                (v) => p.setBoost(v.round()),
                NumField(
                  key: const ValueKey('audio-boost-field'),
                  value: p.boost.toDouble(),
                  decimals: 0,
                  onSubmit: (v) => p.setBoost(v.round()),
                ),
                divisions: 200,
              ),
              divider,
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  children: [
                    Expanded(child: Text(tr('audio.crossfade'))),
                    Switch(
                      key: const ValueKey('audio-crossfade-switch'),
                      value: p.crossfadeEnabled,
                      onChanged: p.setCrossfadeEnabled,
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Slider(
                  key: const ValueKey('audio-crossfade-slider'),
                  value: p.crossfadeSeconds.toDouble(),
                  min: 2,
                  max: 30,
                  divisions: 28,
                  label: '${p.crossfadeSeconds}s',
                  onChanged: p.crossfadeEnabled
                      ? (v) => p.setCrossfadeSeconds(v.round())
                      : null,
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '2s',
                      style: TextStyle(
                        color: cs.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                    if (p.crossfadeEnabled)
                      Text(
                        '${p.crossfadeSeconds}s',
                        style: TextStyle(
                          color: cs.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    Text(
                      '30s',
                      style: TextStyle(
                        color: cs.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              divider,
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  children: [
                    Expanded(child: Text(tr('audio.replayGain'))),
                    ConnectedButtonGroup<ReplayGainMode>(
                      key: const ValueKey('audio-replaygain'),
                      height: 40,
                      segments: [
                        for (final m in ReplayGainMode.values)
                          GroupSegment(m, tr('audio.replayGain.${m.name}')),
                      ],
                      selected: p.replayGain,
                      onChanged: p.setReplayGain,
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                child: Row(
                  children: [
                    Expanded(child: Text(tr('audio.preamp'))),
                    NumField(
                      key: const ValueKey('audio-preamp'),
                      value: p.preamp,
                      onSubmit: p.setPreamp,
                    ),
                  ],
                ),
              ),
              divider,
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Row(
                  children: [
                    Expanded(child: Text(tr('audio.exclusive'))),
                    Switch(
                      key: const ValueKey('audio-exclusive'),
                      value: p.exclusive,
                      onChanged: p.setExclusive,
                    ),
                  ],
                ),
              ),
              divider,
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tr('np.background')),
                    const SizedBox(height: 8),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: ConnectedButtonGroup<NpBackground>(
                        key: const ValueKey('np-background'),
                        height: 40,
                        segments: [
                          GroupSegment(NpBackground.frosty, tr('np.bg.frosty')),
                          GroupSegment(
                            NpBackground.gradient,
                            tr('np.bg.gradient'),
                          ),
                          GroupSegment(NpBackground.images, tr('np.bg.images')),
                        ],
                        selected: app.npBackground,
                        onChanged: (v) =>
                            app.lib.cfgSet('np.background', v.name),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: TextButton(
                  key: const ValueKey('bg-images'),
                  onPressed: () => showBackgroundImagesDialog(context),
                  child: Text(tr('np.bgImages')),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

// ───────────── Lyrics settings ─────────────

void showLyricsSettingsPanel(BuildContext context) =>
    showPopover(context, (c) => const LyricsSettingsPanel(), width: 420);

class LyricsSettingsPanel extends StatelessWidget {
  const LyricsSettingsPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: app.lib,
      builder: (context, _) {
        final small = app.lyricsSmall, big = app.lyricsBig;
        Widget tile(
          Key key,
          IconData icon,
          String title,
          String sub,
          VoidCallback onTap,
        ) => InkWell(
          key: key,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: ShapeDecoration(
                    color: cs.primaryContainer,
                    shape: Shapes.rect(Shapes.lgPlus),
                  ),
                  child: Icon(icon, color: cs.onPrimaryContainer),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title),
                      Text(sub, style: TextStyle(color: cs.onSurfaceVariant)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
        final alignLabel = {
          LyricsAlign.start: tr('common.start'),
          LyricsAlign.center: tr('common.center'),
          LyricsAlign.end: tr('common.end'),
        };
        return SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _panelHeader(context, tr('lyrics.settings')),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
                child: Text(
                  tr('np.subtitle'),
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                ),
              ),
              const SizedBox(height: 14),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Text(
                  tr('np.lyricsSize', {'a': small.round(), 'b': big.round()}),
                  key: const ValueKey('lyrics-size-label'),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: RangeSlider(
                  key: const ValueKey('lyrics-size'),
                  values: RangeValues(small.clamp(12, 128), big.clamp(12, 128)),
                  min: 12,
                  max: 128,
                  divisions: 116,
                  labels: RangeLabels('${small.round()}', '${big.round()}'),
                  onChanged: (v) => app.setLyricsSize(v.start, v.end),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('12', style: TextStyle(color: cs.onSurfaceVariant)),
                    Text('128', style: TextStyle(color: cs.onSurfaceVariant)),
                  ],
                ),
              ),
              Builder(
                builder: (c) => tile(
                  const ValueKey('lyrics-align'),
                  switch (app.lyricsAlign) {
                    LyricsAlign.start => Icons.format_align_left,
                    LyricsAlign.center => Icons.format_align_center,
                    LyricsAlign.end => Icons.format_align_right,
                  },
                  tr('np.alignment'),
                  alignLabel[app.lyricsAlign]!,
                  () async {
                    final box = c.findRenderObject() as RenderBox;
                    final pos = box.localToGlobal(
                      Offset(box.size.width * .5, 0),
                    );
                    final v = await showMenu<LyricsAlign>(
                      context: c,
                      position: RelativeRect.fromLTRB(
                        pos.dx,
                        pos.dy,
                        pos.dx + 1,
                        pos.dy + 1,
                      ),
                      items: [
                        for (final a in LyricsAlign.values)
                          CheckedPopupMenuItem(
                            value: a,
                            checked: a == app.lyricsAlign,
                            child: Text(alignLabel[a]!),
                          ),
                      ],
                    );
                    if (v != null) app.setLyricsAlign(v);
                  },
                ),
              ),
              tile(
                const ValueKey('lyrics-font'),
                Icons.font_download_outlined,
                tr('np.fontFamily'),
                app.lyricsFont ?? tr('common.default'),
                () => showFontPicker(context),
              ),
              if (app.player.current != null)
                tile(
                  const ValueKey('edit-lyrics'),
                  Icons.edit,
                  tr('np.editLyrics'),
                  tr('np.editLyrics.sub'),
                  () => editLyrics(context, app.player.current!),
                ),
              const SizedBox(height: 4),
            ],
          ),
        );
      },
    );
  }
}

Future<void> showFontPicker(BuildContext context) async {
  final fonts = await fontLister();
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (c) => _FontPickerDialog(fonts: fonts),
  );
}

class _FontPickerDialog extends StatefulWidget {
  const _FontPickerDialog({required this.fonts});
  final List<String> fonts;
  @override
  State<_FontPickerDialog> createState() => _FontPickerDialogState();
}

class _FontPickerDialogState extends State<_FontPickerDialog> {
  final search = TextEditingController(); // owned by the dialog's state, disposed with it (after its close animation)

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = search.text.toLowerCase();
    final shown = [
      for (final f in widget.fonts)
        if (f.toLowerCase().contains(q)) f,
    ];
    return AlertDialog(
      title: Text(tr('np.fontFamily')),
      content: SizedBox(
        width: 380,
        height: 420,
        child: Column(
          children: [
            TextField(
              key: const ValueKey('font-search'),
              controller: search,
              autofocus: true,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: tr('np.fontSearch'),
                isDense: true,
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView(
                children: [
                  ListTile(
                    key: const ValueKey('font-default'),
                    dense: true,
                    title: Text(tr('common.default')),
                    selected: app.lyricsFont == null,
                    onTap: () {
                      app.setLyricsFont(null);
                      Navigator.pop(context);
                    },
                  ),
                  for (final f in shown)
                    ListTile(
                      key: ValueKey('font-$f'),
                      dense: true,
                      title: Text(f, style: TextStyle(fontFamily: f)),
                      selected: app.lyricsFont == f,
                      onTap: () {
                        app.setLyricsFont(f);
                        Navigator.pop(context);
                      },
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('common.cancel')),
        ),
      ],
    );
  }
}

/// Images shown (blurred, cross-fading) behind the lyrics when Now playing's background is set to "Images".
Future<void> showBackgroundImagesDialog(BuildContext context) async {
  await showDialog<void>(
    context: context,
    builder: (c) => ListenableBuilder(
      listenable: app.lib,
      builder: (c, _) {
        final images = app.npImages;
        return AlertDialog(
          title: Text(tr('np.bgImages')),
          content: SizedBox(
            width: 420,
            child: images.isEmpty
                ? Text(tr('np.bgImages.empty'))
                : SingleChildScrollView(
                    child: Column(
                      children: [
                        for (final path in images)
                          ListTile(
                            key: ValueKey('bgimg-$path'),
                            dense: true,
                            leading: ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: Image.file(
                                File(path),
                                width: 48,
                                height: 48,
                                fit: BoxFit.cover,
                                cacheWidth: 96,
                                errorBuilder: (_, _, _) => const SizedBox(
                                  width: 48,
                                  height: 48,
                                  child: Icon(Icons.broken_image_outlined),
                                ),
                              ),
                            ),
                            title: Text(
                              path.split('/').last,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: IconButton(
                              tooltip: tr('common.remove'),
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () => app.setNpImages([
                                for (final p in images)
                                  if (p != path) p,
                              ]),
                            ),
                          ),
                      ],
                    ),
                  ),
          ),
          actions: [
            TextButton.icon(
              key: const ValueKey('bgimg-add'),
              icon: const Icon(Icons.add_photo_alternate_outlined),
              label: Text(tr('np.bgImages.add')),
              onPressed: () async {
                final path = await pickImage(c);
                if (path != null && !images.contains(path))
                  app.setNpImages([...images, path]);
              },
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c),
              child: Text(tr('common.close')),
            ),
          ],
        );
      },
    ),
  );
}
