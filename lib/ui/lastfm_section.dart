import 'dart:io';

import 'package:flutter/material.dart';

import '../core/i18n.dart';
import '../core/lastfm.dart';
import 'app_state.dart';

/// Settings card for Last.fm: own API key + secret, browser authorisation, status and queue.
const lastFmApiPage = 'https://www.last.fm/api/account/create';

class LastFmSection extends StatefulWidget {
  const LastFmSection({super.key});
  @override
  State<LastFmSection> createState() => _LastFmSectionState();
}

class _LastFmSectionState extends State<LastFmSection> {
  late final TextEditingController key = TextEditingController(
    text: app.lastfm.apiKey,
  );
  late final TextEditingController secret = TextEditingController(
    text: app.lastfm.secret,
  );
  String? token;
  bool busy = false;
  String? message;

  LastFm get fm => app.lastfm;

  bool get _hasBoth =>
      key.text.trim().isNotEmpty && secret.text.trim().isNotEmpty;

  /// Keeps what was typed: saved as you type (not only on Connect), and the notify re-evaluates the Connect button.
  void _edited() => fm.setKeys(key.text, secret.text);

  @override
  void dispose() {
    key.dispose();
    secret.dispose();
    super.dispose();
  }

  Future<void> _guard(Future<void> Function() f) async {
    setState(() {
      busy = true;
      message = null;
    });
    try {
      await f();
    } catch (e) {
      message = e is LastFmException ? e.message : '$e';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _start() => _guard(() async {
    fm.setKeys(key.text, secret.text);
    token = await fm.getToken();
    final url = fm.authUrl(token!);
    try {
      await Process.run('xdg-open', [url]);
    } catch (_) {
      /* user can open the link manually */
    }
    message = tr('lastfm.authorize', {'url': url});
  });

  Future<void> _finish() => _guard(() async {
    await fm.completeAuth(token!);
    token = null;
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: fm,
      builder: (context, _) {
        final pending = fm.queue.length;
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (fm.connected) ...[
                  Row(
                    children: [
                      Icon(Icons.check_circle, color: cs.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          tr('lastfm.connectedAs', {'user': fm.username}),
                          key: const ValueKey('lastfm-status'),
                        ),
                      ),
                      OutlinedButton(
                        onPressed: fm.disconnect,
                        child: Text(tr('lastfm.disconnect')),
                      ),
                    ],
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr('lastfm.scrobble')),
                    value: fm.enabled,
                    onChanged: fm.setEnabled,
                  ),
                  SwitchListTile(
                    key: const ValueKey('lastfm-history'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr('lastfm.history.use')),
                    subtitle: Text(tr('lastfm.history.use.desc')),
                    value: fm.useHistory,
                    onChanged: fm.setUseHistory,
                  ),
                  if (pending > 0)
                    Text(
                      tr('lastfm.pending', {'n': pending}),
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
                ] else ...[
                  Text(
                    tr('lastfm.help'),
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      key: const ValueKey('lastfm-get-key'),
                      onPressed: () => Process.run('xdg-open', [lastFmApiPage]),
                      icon: const Icon(Icons.open_in_new, size: 16),
                      label: Text(tr('lastfm.getKey')),
                    ),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    key: const ValueKey('lastfm-key'),
                    controller: key,
                    onChanged: (_) => _edited(),
                    decoration: InputDecoration(
                      labelText: tr('lastfm.apiKey'),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    key: const ValueKey('lastfm-secret'),
                    controller: secret,
                    obscureText: true,
                    onChanged: (_) => _edited(),
                    decoration: InputDecoration(
                      labelText: tr('lastfm.secret'),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton(
                        key: const ValueKey('lastfm-connect'),
                        onPressed: busy || !_hasBoth ? null : _start,
                        child: Text(tr('lastfm.connect')),
                      ),
                      if (token != null)
                        FilledButton.tonal(
                          key: const ValueKey('lastfm-finish'),
                          onPressed: busy ? null : _finish,
                          child: Text(tr('lastfm.finish')),
                        ),
                    ],
                  ),
                ],
                if (message != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: SelectableText(
                      message!,
                      style: TextStyle(
                        color: token != null ? cs.onSurface : cs.error,
                        fontSize: 12,
                      ),
                    ),
                  ),
                if (fm.lastError != null && fm.connected)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      fm.lastError!,
                      style: TextStyle(color: cs.error, fontSize: 12),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
