import 'dart:convert';
import 'dart:io';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/ui/widgets.dart';

import 'helpers.dart';

void main() {
  final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
  );

  Future<(Harness, Directory)> setup(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final h = Harness();
    await tester.runAsync(() => h.init());
    final work = Directory.systemTemp.createTempSync('tagui-');
    addTearDown(() {
      h.dispose();
      work.deleteSync(recursive: true);
    });
    await tester.runAsync(
      () => Process.run('cp', [
        '-r',
        '${testMusicDir().path}/Aurora Fields',
        '${work.path}/',
      ]),
    );
    h.lib.folders.add(work.path);
    await tester.runAsync(() async {
      await h.lib.scan();
    });
    await tester.pump(const Duration(milliseconds: 50));
    return (h, work);
  }

  Widget host(void Function(BuildContext) onTap) => MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (c) =>
            TextButton(onPressed: () => onTap(c), child: const Text('open')),
      ),
    ),
  );

  testWidgets(
    'track tag editor: edit fields and replace cover, persisted to the file',
    (tester) async {
      final (h, work) = await setup(tester);
      final t = h.lib.tracks.firstWhere((x) => x.title == 'Copper Wire');
      File('${work.path}/new-cover.png').writeAsBytesSync(png);

      await tester.pumpWidget(host((c) => editTagsDialog(c, t)));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('tag-title')),
        'Copper Wire (Live)',
      );
      await tester.enterText(
        find.byKey(const ValueKey('tag-albumArtist')),
        'Aurora & Friends',
      );
      await tester.enterText(find.byKey(const ValueKey('tag-disc')), '3');

      await tester.tap(find.byKey(const ValueKey('cover-choose')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('browse-path')),
        work.resolveSymbolicLinksSync(),
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('entry-new-cover.png')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('browse-choose')));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 600)),
      ); // real file read
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(
        find.text('new-cover.png'),
        findsOneWidget,
        reason: 'chosen file name shown',
      );

      await tester.tap(find.byKey(const ValueKey('tags-save')));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      ); // real file writes
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('tags-save')),
        findsNothing,
        reason: 'dialog closed',
      );
      final raw = readAllMetadata(File(t.path)) as Mp3Metadata;
      expect(raw.songName, 'Copper Wire (Live)');
      expect(raw.bandOrOrchestra, 'Aurora & Friends');
      expect(raw.leadPerformer, 'Aurora Fields', reason: 'untouched');
      expect(readMetadata(File(t.path)).discNumber, 3);
      expect(
        readMetadata(File(t.path), getImage: true).pictures.single.bytes,
        png,
      );
      expect(t.title, 'Copper Wire (Live)');
      await tester.pump(const Duration(seconds: 2));
    },
  );

  testWidgets('album editor changes every track and can remove the cover', (
    tester,
  ) async {
    final (h, _) = await setup(tester);
    final album = h.lib.albums.values.firstWhere(
      (a) => a.name == 'Field Notes',
    );
    final tracks = album.tracks.toList();
    expect(tracks.length, 3);

    await tester.pumpWidget(host((c) => editAlbumDialog(c, album)));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('album-genre')))
          .controller!
          .text,
      'Folk',
      reason: 'shared value prefilled',
    );

    await tester.enterText(
      find.byKey(const ValueKey('album-name')),
      'Field Notes II',
    );
    await tester.enterText(find.byKey(const ValueKey('album-year')), '2030');
    await tester.tap(find.byKey(const ValueKey('cover-remove')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('album-save')));
    await tester.pumpAndSettle();

    for (final t in tracks) {
      final md = readMetadata(File(t.path), getImage: true);
      expect(
        [md.album, md.year?.year, md.pictures.length],
        ['Field Notes II', 2030, 0],
        reason: t.title,
      );
    }
    expect(h.lib.albums.keys, contains('Aurora Fields\tField Notes II'));
    await tester.pump(const Duration(seconds: 2));
  });
}
