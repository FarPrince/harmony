import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/ui/audio_info.dart';

const sinks = '''
Sink #65
	State: RUNNING
	Name: alsa_output.pci-0000_c1_00.6.analog-stereo
	Description: Ryzen HD Audio Controller Analog Stereo
	Sample Specification: s32le 2ch 48000Hz
	Latency: 12345 usec, configured 40000 usec
	Properties:
		device.bus = "pci"
		device.form_factor = "internal"
	Active Port: analog-output-speaker

Sink #70
	State: RUNNING
	Name: bluez_output.80_75_BF_B2_FE_88.1
	Description: WH-1000XM4
	Sample Specification: s16le 2ch 44100Hz
	Latency: 0 usec, configured 120000 usec
	Properties:
		device.bus = "bluetooth"
		api.bluez5.codec = "ldac"
		api.bluez5.profile = "a2dp-sink"
''';

void main() {
  test('parses the default sink (built-in speakers)', () {
    final d = parseOutputDevice(
      sinks,
      'alsa_output.pci-0000_c1_00.6.analog-stereo',
    )!;
    expect(d.description, 'Ryzen HD Audio Controller Analog Stereo');
    expect([d.rate, d.bits, d.channels], [48000, '32 bit', 'Stereo']);
    expect(d.port, 'analog-output-speaker');
    expect(d.latencyMs, 40);
    expect(d.bluetooth, isFalse);
  });

  test('Bluetooth sink reports the codec and its nominal bit rate', () {
    final d = parseOutputDevice(sinks, 'bluez_output.80_75_BF_B2_FE_88.1')!;
    expect(d.bluetooth, isTrue);
    expect(d.codec, 'ldac');
    expect(d.profile, 'a2dp-sink');
    expect(bluetoothCodecInfo(d.codec), 'LDAC • up to 990 kb/s');
    expect(bluetoothCodecInfo('aac'), 'AAC • 256 kb/s');
    expect(bluetoothCodecInfo('sbc_xq'), contains('551'));
  });

  test('codec is found on the card when the sink does not carry it', () {
    const noCodec = '''
Sink #70
	Name: bluez_output.80_75_BF_B2_FE_88.1
	Description: Buds
	Sample Specification: s16le 2ch 48000Hz
''';
    const cards = '''
Card #12
	Name: bluez_card.80_75_BF_B2_FE_88
	Active Profile: a2dp-sink
	Properties:
		api.bluez5.codec = "aptx_hd"
''';
    final d = parseOutputDevice(
      noCodec,
      'bluez_output.80_75_BF_B2_FE_88.1',
      cards,
    )!;
    expect(d.codec, 'aptx_hd');
    expect(bluetoothCodecInfo(d.codec), 'aptX HD • 576 kb/s');
  });

  test('unknown sink gives null', () {
    expect(parseOutputDevice(sinks, 'nope'), isNull);
  });
}
