import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../core/i18n.dart';

/// In-app file browser (the system picker needs zenity/kdialog and fails silently on some setups).
/// With [pickFileExts] == null it picks a directory; otherwise a file with one of those extensions.
Future<String?> browsePath(
  BuildContext context, {
  String? start,
  List<String>? pickFileExts,
  String? title,
}) {
  final home = Platform.environment['HOME'] ?? '/';
  var initial = start ?? home;
  if (!Directory(initial).existsSync()) initial = home;
  return showDialog<String>(
    context: context,
    builder: (c) => _BrowserDialog(
      start: initial,
      exts: pickFileExts,
      title: title ?? tr(pickFileExts == null ? 'fs.title' : 'fs.titleFile'),
    ),
  );
}

class _BrowserDialog extends StatefulWidget {
  const _BrowserDialog({
    required this.start,
    required this.exts,
    required this.title,
  });
  final String start, title;
  final List<String>? exts;
  @override
  State<_BrowserDialog> createState() => _BrowserDialogState();
}

class _BrowserDialogState extends State<_BrowserDialog> {
  late String dir = widget.start;
  late final TextEditingController path = TextEditingController(text: dir);
  List<FileSystemEntity> items = [];
  String? error;
  String? selectedFile;

  @override
  void initState() {
    super.initState();
    _load(dir);
  }

  void _load(String d) {
    try {
      final list =
          Directory(d)
              .listSync(followLinks: false)
              .where((e) => !p.basename(e.path).startsWith('.'))
              .where((e) {
                if (e is Directory) return true;
                return widget.exts != null &&
                    widget.exts!.contains(p.extension(e.path).toLowerCase());
              })
              .toList()
            ..sort((a, b) {
              final ad = a is Directory, bd = b is Directory;
              if (ad != bd) return ad ? -1 : 1;
              return p
                  .basename(a.path)
                  .toLowerCase()
                  .compareTo(p.basename(b.path).toLowerCase());
            });
      setState(() {
        dir = d;
        path.text = d;
        items = list;
        error = null;
        selectedFile = null;
      });
    } catch (e) {
      setState(() => error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final home = Platform.environment['HOME'] ?? '/';
    final places = {
      Icons.home: home,
      Icons.music_note: p.join(home, 'Music'),
      Icons.download: p.join(home, 'Downloads'),
      Icons.description: p.join(home, 'Documents'),
    }..removeWhere((_, v) => !Directory(v).existsSync());
    final dirMode = widget.exts == null;
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 520,
        height: 420,
        child: Column(
          children: [
            Row(
              children: [
                IconButton(
                  key: const ValueKey('browse-up'),
                  tooltip: tr('fs.up'),
                  icon: const Icon(Icons.arrow_upward),
                  onPressed: dir == '/' ? null : () => _load(p.dirname(dir)),
                ),
                for (final e in places.entries)
                  IconButton(
                    tooltip: p.basename(e.value),
                    icon: Icon(e.key),
                    onPressed: () => _load(e.value),
                  ),
                Expanded(
                  child: TextField(
                    key: const ValueKey('browse-path'),
                    controller: path,
                    decoration: const InputDecoration(isDense: true),
                    onSubmitted: (v) => Directory(v).existsSync()
                        ? _load(v)
                        : setState(() => error = 'Not a directory'),
                  ),
                ),
              ],
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  error!,
                  style: TextStyle(color: cs.error, fontSize: 12),
                ),
              ),
            const SizedBox(height: 8),
            Expanded(
              child: items.isEmpty
                  ? Center(
                      child: Text(
                        tr('fs.empty'),
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                    )
                  : ListView.builder(
                      itemCount: items.length,
                      itemBuilder: (c, i) {
                        final e = items[i];
                        final isDir = e is Directory;
                        final name = p.basename(e.path);
                        return ListTile(
                          key: ValueKey('entry-$name'),
                          dense: true,
                          selected: !isDir && selectedFile == e.path,
                          leading: Icon(isDir ? Icons.folder : Icons.image),
                          title: Text(name, overflow: TextOverflow.ellipsis),
                          onTap: () => isDir
                              ? _load(e.path)
                              : setState(() => selectedFile = e.path),
                          onLongPress: !isDir
                              ? null
                              : () => Navigator.pop(context, e.path),
                        );
                      },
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
        FilledButton(
          key: const ValueKey('browse-choose'),
          onPressed: dirMode
              ? () => Navigator.pop(context, dir)
              : (selectedFile == null
                    ? null
                    : () => Navigator.pop(context, selectedFile)),
          child: Text(tr(dirMode ? 'fs.choose' : 'fs.chooseFile')),
        ),
      ],
    );
  }
}
