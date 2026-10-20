import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/core/lrc.dart';

void main() {
  test('parses synced lyrics, metadata tags and multi-stamps', () {
    final l = Lyrics.parse(
      '[ti:Song]\n[ar:X]\n[00:01.50]one\n[00:03.00][00:09.00]chorus\n[01:00.25]last',
    );
    expect(l.synced, isTrue);
    expect(l.lines.map((e) => e.text), ['one', 'chorus', 'chorus', 'last']);
    expect(l.lines.first.time, 1.5);
    expect(l.lines.last.time, 60.25);
  });

  test('activeAt finds the right line', () {
    final l = Lyrics.parse('[00:01.00]a\n[00:05.00]b\n[00:10.00]c');
    expect(l.activeAt(0), -1);
    expect(l.activeAt(1.0), 0);
    expect(l.activeAt(7), 1);
    expect(l.activeAt(99), 2);
  });

  test('applies [offset:] and handles plain text', () {
    final o = Lyrics.parse('[offset:500]\n[00:02.00]x');
    expect(o.lines.single.time, 1.5);
    final p = Lyrics.parse('just words\nmore words');
    expect(p.synced, isFalse);
    expect(p.lines.length, 2);
    expect(p.activeAt(5), -1);
  });

  test('reads the [ti:]/[ar:]/[al:]/[length:] header', () {
    final h = LrcTags.parse(
      '\ufeff[ti:River Lea]\r\n[al:25]\n[ar:Adele]\n[length: 03:45.43]\n[00:01.00]line\n[ti:not header]',
    )!;
    expect([h.title, h.artist, h.album], ['River Lea', 'Adele', '25']);
    expect(h.length, closeTo(225.43, 1e-9));
    expect(LrcTags.parse('[00:01.00]no header'), isNull);
    expect(LrcTags.parse('[ti:]\n[by:someone]'), isNull);
  });
}
