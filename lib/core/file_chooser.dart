import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart';

/// Result of asking the system for a path. `cancelled` means the user closed the dialog (no fallback wanted);
/// `unavailable` means no native chooser worked, so the caller should use an in-app browser.
enum ChooserStatus { picked, cancelled, unavailable }

class ChooserResult {
  const ChooserResult(this.status, [this.paths = const []]);
  final ChooserStatus status;
  final List<String> paths;
  String? get first => paths.isEmpty ? null : paths.first;
}

/// Opens the desktop's own file/folder chooser (KDE's dialog on Plasma) via the freedesktop FileChooser portal,
/// then falls back to `kdialog` / `zenity`.
class FileChooser {
  FileChooser({DBusClient? client, this.useTools = true}) : _client = client;
  final DBusClient? _client;

  /// Allow the kdialog/zenity fallback (tests turn this off so no real dialog opens).
  final bool useTools;

  static const _portalName = 'org.freedesktop.portal.Desktop';
  static const _portalPath = '/org/freedesktop/portal/desktop';

  Future<ChooserResult> chooseFolder({
    String title = 'Choose a folder',
    String? startDir,
  }) => _choose(title: title, directory: true, startDir: startDir);

  Future<ChooserResult> chooseFile({
    String title = 'Choose a file',
    List<String> extensions = const [],
    String? startDir,
  }) => _choose(
    title: title,
    directory: false,
    extensions: extensions,
    startDir: startDir,
  );

  Future<ChooserResult> _choose({
    required String title,
    required bool directory,
    List<String> extensions = const [],
    String? startDir,
  }) async {
    final viaPortal = await _portal(
      title: title,
      directory: directory,
      extensions: extensions,
    );
    if (viaPortal != null) return viaPortal;
    final viaTool = !useTools
        ? null
        : await _tool(
            title: title,
            directory: directory,
            extensions: extensions,
            startDir: startDir,
          );
    return viaTool ?? const ChooserResult(ChooserStatus.unavailable);
  }

  /// null = portal unusable (try something else); otherwise the user's decision.
  Future<ChooserResult?> _portal({
    required String title,
    required bool directory,
    required List<String> extensions,
  }) async {
    final client = _client ?? DBusClient.session();
    final sub = <StreamSubscription<DBusSignal>>[];
    try {
      // Probe first: no session bus or no portal → fall back immediately (and avoid errors inside signal subscription).
      await client
          .getNameOwner(_portalName)
          .timeout(const Duration(seconds: 3));
      final buffered = <DBusSignal>[];
      final done = Completer<ChooserResult>();
      String? handle;

      void consider(DBusSignal s) {
        if (handle == null || s.path.value != handle || done.isCompleted)
          return;
        final code = (s.values[0] as DBusUint32).value;
        if (code != 0)
          return done.complete(const ChooserResult(ChooserStatus.cancelled));
        final results = (s.values[1] as DBusDict).children.map(
          (k, v) => MapEntry((k as DBusString).value, (v as DBusVariant).value),
        );
        final uris =
            (results['uris'] as DBusArray?)?.children
                .map((e) => (e as DBusString).value)
                .toList() ??
            const [];
        final paths = <String>[];
        for (final u in uris) {
          try {
            paths.add(Uri.parse(u).toFilePath());
          } catch (_) {}
        }
        done.complete(
          paths.isEmpty
              ? const ChooserResult(ChooserStatus.cancelled)
              : ChooserResult(ChooserStatus.picked, paths),
        );
      }

      // Subscribe *before* the call: the Response can arrive before the method reply.
      sub.add(
        DBusSignalStream(
          client,
          sender: _portalName,
          interface: 'org.freedesktop.portal.Request',
          name: 'Response',
        ).listen((s) {
          if (handle == null) {
            buffered.add(s);
          } else {
            consider(s);
          }
        }, onError: (Object _) {}),
      );

      final options = <String, DBusValue>{
        'handle_token': DBusString('harmony${Random().nextInt(1 << 30)}'),
        'modal': DBusBoolean(true),
        if (directory) 'directory': DBusBoolean(true),
        if (!directory && extensions.isNotEmpty)
          'filters': DBusArray(DBusSignature('(sa(us))'), [
            DBusStruct([
              DBusString('Images'),
              DBusArray(DBusSignature('(us)'), [
                for (final e in extensions)
                  DBusStruct([DBusUint32(0), DBusString('*$e')]),
              ]),
            ]),
          ]),
      };
      final remote = DBusRemoteObject(
        client,
        name: _portalName,
        path: DBusObjectPath(_portalPath),
      );
      final r = await remote
          .callMethod('org.freedesktop.portal.FileChooser', 'OpenFile', [
            DBusString(''),
            DBusString(title),
            DBusDict.stringVariant(options),
          ], replySignature: DBusSignature('o'))
          .timeout(const Duration(seconds: 5));
      handle = (r.values.first as DBusObjectPath).value;
      buffered.forEach(consider);
      buffered.clear();
      return await done.future.timeout(
        const Duration(minutes: 30),
        onTimeout: () => const ChooserResult(ChooserStatus.cancelled),
      );
    } catch (e) {
      debugPrint('file chooser portal unavailable: $e');
      return null;
    } finally {
      for (final s in sub) {
        await s.cancel();
      }
      if (_client == null) await client.close();
    }
  }

  Future<ChooserResult?> _tool({
    required String title,
    required bool directory,
    required List<String> extensions,
    String? startDir,
  }) async {
    final start = startDir ?? Platform.environment['HOME'] ?? '/';
    final candidates = <List<String>>[
      [
        'kdialog',
        directory ? '--getexistingdirectory' : '--getopenfilename',
        start,
        if (!directory && extensions.isNotEmpty)
          extensions.map((e) => '*$e').join(' '),
        '--title',
        title,
      ],
      [
        'zenity',
        '--file-selection',
        if (directory) '--directory',
        '--title=$title',
        '--filename=$start/',
      ],
    ];
    for (final c in candidates) {
      try {
        final r = await Process.run(c.first, c.skip(1).toList());
        if (r.exitCode == 0) {
          final out = (r.stdout as String).trim();
          return out.isEmpty
              ? const ChooserResult(ChooserStatus.cancelled)
              : ChooserResult(ChooserStatus.picked, [out.split('\n').first]);
        }
        if (r.exitCode == 1)
          return const ChooserResult(
            ChooserStatus.cancelled,
          ); // user pressed cancel
      } on ProcessException {
        continue; // tool not installed
      }
    }
    return null;
  }
}
