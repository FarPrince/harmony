import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/core/library.dart';
import 'package:harmony/core/storage.dart';

/// Settings are saved shortly after they change; closing the app must not lose the ones still waiting.
void main() {
  late Directory tmp;
  late Store store;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('harm-persist-');
    store = Store();
    await store.initAt(tmp.path);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Map<String, dynamic> configOnDisk() =>
      jsonDecode(File('${tmp.path}/config.json').readAsStringSync());

  test('flush writes a setting changed just before quitting', () async {
    final lib = Library(store);
    await lib.load();
    lib.cfgSet('sort.albums', 'year:desc');
    lib.cfgSet('sidebarCollapsed', true);
    expect(File('${tmp.path}/config.json').existsSync(), isFalse);
    await lib.flush();
    expect(configOnDisk(), {
      'sort.albums': 'year:desc',
      'sidebarCollapsed': true,
    });

    final again = Library(store);
    await again.load();
    expect(again.cfgGet<String>('sort.albums', ''), 'year:desc');
    expect(again.cfgGet<bool>('sidebarCollapsed', false), isTrue);
  });

  test('flush with nothing waiting writes nothing', () async {
    final lib = Library(store);
    await lib.load();
    await lib.flush();
    expect(File('${tmp.path}/config.json').existsSync(), isFalse);
  });

  test('writes of one file at the same time keep the last one', () async {
    await Future.wait([
      for (var i = 0; i < 20; i++) store.write('config', {'n': i}),
    ]);
    expect(configOnDisk(), {'n': 19});
    expect(File('${tmp.path}/config.json.tmp').existsSync(), isFalse);
  });
}
