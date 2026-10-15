import 'dart:io';

import 'package:flutter/material.dart';

import '../core/i18n.dart';
import 'widgets.dart' show count;
import '../core/player.dart';
import 'app_state.dart';
import 'expressive.dart';
import 'panels.dart' show showPopover;

/// The system's default output device, from PipeWire/PulseAudio (`pactl`).
class OutputDevice {
  const OutputDevice({
    required this.name,
    required this.description,
    this.sampleSpec,
    this.port,
    this.bus,
    this.formFactor,
    this.latencyMs,
    this.codec,
    this.profile,
  });
  final String name, description;

  /// e.g. "s32le 2ch 48000Hz"
  final String? sampleSpec, port, bus, formFactor, codec, profile;
  final double? latencyMs;

  bool get bluetooth =>
      name.startsWith('bluez') || (bus ?? '').toLowerCase() == 'bluetooth';

  int? get rate => int.tryParse(
    RegExp(r'(\d+)Hz').firstMatch(sampleSpec ?? '')?.group(1) ?? '',
  );
  String? get bits {
    final f = RegExp(r'^([a-z]+\d*)').firstMatch(sampleSpec ?? '')?.group(1);
    if (f == null) return null;
    return bitDepth(f.replaceAll('le', '').replaceAll('be', ''));
  }

  String? get channels {
    final c = int.tryParse(
      RegExp(r'(\d+)ch').firstMatch(sampleSpec ?? '')?.group(1) ?? '',
    );
    return switch (c) {
      null => null,
      1 => 'Mono',
      2 => 'Stereo',
      _ => '$c channels',
    };
  }
}

/// Typical bit rate of a Bluetooth codec (what the codec runs at, not measured).
String? bluetoothCodecInfo(String? codec) {
  if (codec == null || codec.isEmpty) return null;
  final c = codec.toLowerCase();
  const nominal = {
    'sbc': '328 kb/s',
    'sbc_xq': '551 kb/s',
    'aac': '256 kb/s',
    'ldac': 'up to 990 kb/s',
    'aptx': '352 kb/s',
    'aptx_hd': '576 kb/s',
    'aptx_ll': '352 kb/s',
    'lc3': 'up to 345 kb/s',
    'lc3plus_hr': 'up to 1 Mb/s',
    'faststream': '212 kb/s',
    'opus_05': 'up to 512 kb/s',
    'opus_g': 'up to 512 kb/s',
  };
  final name = c
      .replaceAll('_', ' ')
      .replaceFirst('aptx hd', 'aptX HD')
      .replaceFirst('aptx', 'aptX')
      .replaceFirst('sbc xq', 'SBC-XQ');
  final shown = name == c.replaceAll('_', ' ')
      ? c.toUpperCase().replaceAll('_', ' ')
      : name;
  return nominal.containsKey(c) ? '$shown • ${nominal[c]}' : shown;
}

/// Pure parser (unit-tested): the default sink's block from `pactl list sinks`, plus `pactl list cards` for Bluetooth.
OutputDevice? parseOutputDevice(
  String sinks,
  String defaultName, [
  String cards = '',
]) {
  final blocks = sinks.split(RegExp(r'\n(?=Sink #)'));
  for (final b in blocks) {
    if (!b.contains(
      RegExp('Name: ${RegExp.escape(defaultName)}\\s*\$', multiLine: true),
    ))
      continue;
    String? f(String re) =>
        RegExp(re, multiLine: true).firstMatch(b)?.group(1)?.trim();
    String? prop(String k) => f('${RegExp.escape(k)} = "(.*)"');
    var codec = prop('api.bluez5.codec') ?? prop('bluez5.codec');
    var profile = prop('api.bluez5.profile');
    if (codec == null && defaultName.startsWith('bluez') && cards.isNotEmpty) {
      final mac = RegExp(r'([0-9A-Fa-f]{2}[_:]){5}[0-9A-Fa-f]{2}')
          .firstMatch(defaultName)
          ?.group(0)
          ?.replaceAll(':', '_');
      for (final c in cards.split(RegExp(r'\n(?=Card #)'))) {
        if (mac != null && c.replaceAll(':', '_').contains(mac)) {
          codec = RegExp(r'api\.bluez5\.codec = "(.*)"')
              .firstMatch(c)
              ?.group(1);
          profile ??= RegExp(r'Active Profile: (.+)')
              .firstMatch(c)
              ?.group(1)
              ?.trim();
        }
      }
    }
    final lat = f(r'Latency: [\d.]+ usec, configured ([\d.]+) usec');
    return OutputDevice(
      name: defaultName,
      description: f(r'Description: (.+)') ?? defaultName,
      sampleSpec: f(r'Sample Specification: (.+)'),
      port: RegExp(r'Active Port: (.+)').firstMatch(b)?.group(1)?.trim(),
      bus: prop('device.bus'),
      formFactor: prop('device.form_factor'),
      latencyMs: lat == null ? null : (double.tryParse(lat) ?? 0) / 1000,
      codec: codec,
      profile: profile,
    );
  }
  return null;
}

/// Overridable in tests.
Future<OutputDevice?> Function() outputDeviceLookup = _defaultSink;

Future<OutputDevice?> _defaultSink() async {
  try {
    Future<String> run(List<String> args) async =>
        (await Process.run('timeout', ['2', 'pactl', ...args])).stdout
            as String;
    final name = RegExp(r'Default Sink: (.+)')
        .firstMatch(await run(['info']))
        ?.group(1)
        ?.trim();
    if (name == null) return null;
    final sinks = await run(['list', 'sinks']);
    final cards = name.startsWith('bluez') ? await run(['list', 'cards']) : '';
    return parseOutputDevice(sinks, name, cards);
  } catch (_) {
    return null;
  }
}

/// "s16" → "16 bit", "floatp" → "32 bit float".
String? bitDepth(String fmt) {
  final f = fmt.toLowerCase();
  if (f.isEmpty) return null;
  if (f.startsWith('float')) return '32 bit float';
  if (f.startsWith('double')) return '64 bit float';
  final m = RegExp(r'^[su](\d+)').firstMatch(f);
  return m == null ? null : '${m.group(1)} bit';
}

String _khz(num hz) =>
    '${(hz / 1000).toStringAsFixed(hz % 1000 == 0 ? 0 : 1)} kHz';

class _Stage {
  const _Stage(this.icon, this.title, this.lines);
  final IconData icon;
  final String title;
  final List<(String?, String)> lines; // (small caption or null, text)
}

void showAudioInfo(BuildContext context) =>
    showPopover(context, (c) => const AudioInfoPanel(), width: 400);

class AudioInfoPanel extends StatefulWidget {
  const AudioInfoPanel({super.key});
  @override
  State<AudioInfoPanel> createState() => _AudioInfoPanelState();
}

class _AudioInfoPanelState extends State<AudioInfoPanel> {
  late final Future<(Map<String, String>, OutputDevice?)> data = () async {
    final d = await app.player.audioDetails();
    final dev = await outputDeviceLookup();
    return (d, dev);
  }();

  List<_Stage> _stages(Map<String, String> d, OutputDevice? device) {
    final p = app.player;
    final t = p.current;
    final lib = app.lib;
    String v(String k) => d[k] ?? '';
    final inRate = int.tryParse(v('audio-params/samplerate'));
    final outRate = int.tryParse(v('audio-out-params/samplerate'));
    final inFmt = v('audio-params/format');
    final outFmt = v('audio-out-params/format');
    final stages = <_Stage>[
      _Stage(Icons.library_music, tr('info.library'), [
        (
          null,
          '${tr('info.library.all')} — ${count('track', lib.tracks.length)}',
        ),
      ]),
    ];
    if (t != null) {
      final br = t.effectiveBitrate;
      stages.add(
        _Stage(Icons.audio_file, tr('info.track'), [
          (
            null,
            [
              if (t.format.isNotEmpty) t.format,
              if (v('audio-params/hr-channels').isNotEmpty)
                v('audio-params/hr-channels'),
              if (br != null) '${(br / 1000).round()} kb/s',
            ].join(' • '),
          ),
          if (inRate != null || t.sampleRate != null)
            (null, _khz(inRate ?? t.sampleRate!)),
          if (bitDepth(inFmt) != null) (null, bitDepth(inFmt)!),
        ]),
      );
      final codec = v('audio-codec');
      stages.add(
        _Stage(Icons.memory, tr('info.decoder'), [
          (
            null,
            codec.isNotEmpty
                ? codec
                : (v('audio-codec-name').isEmpty
                      ? '—'
                      : v('audio-codec-name').toUpperCase()),
          ),
          if (v('current-demuxer').isNotEmpty)
            (tr('info.demuxer'), v('current-demuxer')),
        ]),
      );
      final resampled =
          inRate != null &&
          outRate != null &&
          (inRate != outRate || bitDepth(inFmt) != bitDepth(outFmt));
      stages.add(
        _Stage(Icons.swap_vert, tr('info.resampling'), [
          if (!resampled)
            (null, tr('info.resampling.none'))
          else ...[
            if (inRate != outRate)
              (null, '${_khz(inRate)}  →  ${_khz(outRate)}'),
            if (bitDepth(inFmt) != bitDepth(outFmt))
              (
                null,
                '${bitDepth(inFmt) ?? inFmt}  →  ${bitDepth(outFmt) ?? outFmt}',
              ),
          ],
        ]),
      );
    }
    final dsp = <(String?, String)>[
      if (p.speed != 1) (tr('audio.speed'), '${p.speed.toStringAsFixed(2)}×'),
      if (p.pitch != 1) (tr('audio.pitch'), '${p.pitch.toStringAsFixed(2)}×'),
      if (p.replayGain != ReplayGainMode.off)
        (
          tr('audio.replayGain'),
          '${tr('audio.replayGain.${p.replayGain.name}')}, ${tr('audio.preamp')} ${p.preamp.toStringAsFixed(1)} dB',
        ),
      (
        tr('audio.crossfade'),
        p.crossfadeEnabled ? '${p.crossfadeSeconds} s' : tr('info.off'),
      ),
    ];
    stages.add(_Stage(Icons.equalizer, 'DSP', dsp));
    stages.add(
      _Stage(Icons.volume_up, tr('info.volume'), [
        (null, p.muted ? tr('info.muted') : '${(p.volume * 100).round()}%'),
        if (p.boost != 100) (tr('audio.boost'), '${p.boost}%'),
      ]),
    );
    final ao = v('current-ao');
    stages.add(
      _Stage(Icons.output, tr('info.output'), [
        (null, ao.isEmpty ? '—' : ao),
        if (outRate != null) (null, _khz(outRate)),
        if (bitDepth(outFmt) != null) (null, bitDepth(outFmt)!),
        (tr('audio.exclusive'), p.exclusive ? tr('info.on') : tr('info.off')),
      ]),
    );
    stages.add(
      _Stage(
        device?.bluetooth == true ? Icons.bluetooth_audio : Icons.speaker,
        tr('info.device'),
        [
          (null, device?.description ?? tr('info.device.default')),
          if (device != null) ...[
            if (device.bluetooth)
              (
                tr('info.bluetooth'),
                [
                  'Bluetooth',
                  if (bluetoothCodecInfo(device.codec) != null)
                    bluetoothCodecInfo(device.codec)!,
                ].join(' • '),
              ),
            if (device.profile != null && device.bluetooth)
              (tr('info.profile'), device.profile!),
            (
              null,
              [
                if (device.rate != null) _khz(device.rate!),
                ?device.bits,
                ?device.channels,
              ].join(' • '),
            ),
            if (device.port != null) (tr('info.port'), device.port!),
            if (device.latencyMs != null)
              (tr('info.latency'), '${device.latencyMs!.round()} ms'),
          ],
        ].where((e) => e.$2.isNotEmpty).toList(),
      ),
    );
    return stages;
  }

  /// Lossless / lossy and Hi-Res from the file and the decoded sample rate.
  (String, String) _badges(Map<String, String> d) {
    final t = app.player.current;
    const lossless = {'FLAC', 'ALAC', 'WAV', 'AIFF', 'APE', 'WV', 'AIF'};
    final fmt = t?.format ?? '';
    final rate =
        int.tryParse(d['audio-params/samplerate'] ?? '') ?? t?.sampleRate ?? 0;
    final bits = bitDepth(d['audio-params/format'] ?? '');
    final hires =
        lossless.contains(fmt) &&
        (rate > 48000 || (bits != null && bits.startsWith('24')));
    final quality = t == null
        ? '—'
        : hires
        ? tr('info.hires')
        : lossless.contains(fmt)
        ? tr('info.lossless')
        : tr('info.lossy');
    final p = app.player;
    final active = [
      p.speed != 1,
      p.pitch != 1,
      p.boost != 100,
      p.replayGain != ReplayGainMode.off,
      p.crossfadeEnabled,
    ].where((e) => e).length;
    return (quality, '$active');
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Listenable.merge([app.player, app.lib]),
      builder: (context, _) =>
          FutureBuilder<(Map<String, String>, OutputDevice?)>(
            future: data,
            builder: (context, snap) {
              final (d, dev) =
                  snap.data ?? (<String, String>{}, null as OutputDevice?);
              final stages = _stages(d, dev);
              final (quality, dspCount) = _badges(d);
              Widget bubble(String label, String value, bool first) => Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    vertical: 14,
                    horizontal: 18,
                  ),
                  decoration: ShapeDecoration(
                    color: first ? cs.primaryContainer : cs.tertiaryContainer,
                    shape: Shapes.rect(first ? Shapes.xl : Shapes.lgPlus),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: TextStyle(
                          color:
                              (first
                                      ? cs.onPrimaryContainer
                                      : cs.onTertiaryContainer)
                                  .withValues(alpha: .8),
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        value,
                        key: ValueKey('info-$label'),
                        style: Theme.of(context).textTheme.headlineSmall
                            ?.copyWith(
                              color: first
                                  ? cs.onPrimaryContainer
                                  : cs.onTertiaryContainer,
                            ),
                      ),
                    ],
                  ),
                ),
              );
              return SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.graphic_eq, color: cs.primary),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            tr('info.title'),
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ),
                        IconButton(
                          tooltip: tr('common.close'),
                          icon: const Icon(Icons.close),
                          onPressed: () => Navigator.pop(context),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    for (var i = 0; i < stages.length; i++)
                      _StageRow(stage: stages[i], last: i == stages.length - 1),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        bubble(tr('info.quality'), quality, true),
                        const SizedBox(width: 12),
                        bubble('DSP', dspCount, false),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
    );
  }
}

/// One step of the signal path: icon on a vertical rail with an arrow to the next step.
class _StageRow extends StatelessWidget {
  const _StageRow({required this.stage, required this.last});
  final _Stage stage;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 40,
            child: Column(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: ShapeDecoration(
                    color: cs.primaryContainer,
                    shape: Shapes.rect(Shapes.md),
                  ),
                  child: Icon(
                    stage.icon,
                    size: 20,
                    color: cs.onPrimaryContainer,
                  ),
                ),
                if (!last)
                  Expanded(
                    child: Column(
                      children: [
                        Expanded(
                          child: Container(width: 2, color: cs.outlineVariant),
                        ),
                        Icon(
                          Icons.arrow_drop_down,
                          size: 18,
                          color: cs.outline,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: last ? 0 : 14, top: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    stage.title,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                    ),
                  ),
                  for (final (cap, text) in stage.lines) ...[
                    if (cap != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          cap,
                          style: TextStyle(
                            color: cs.onSurfaceVariant,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    Text(text),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
