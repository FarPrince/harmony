import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../core/i18n.dart';
import '../core/lastfm.dart';
import 'app_state.dart';
import 'widgets.dart' show fmtInt, monthAbbr;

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

  @override
  void initState() {
    super.initState();
    // after this frame: the refresh tells its listeners at once, and the page is still being built
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && fm.connected) unawaited(fm.refreshStatsIfStale());
    });
  }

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
    unawaited(fm.refreshStats());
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
                  const Divider(height: 28),
                  _LastFmStats(fm),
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

/// The totals of the connected account: scrobbles, artists, albums and tracks (the figures on the Last.fm profile page).
class _LastFmStats extends StatelessWidget {
  const _LastFmStats(this.fm);
  final LastFm fm;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final st = fm.stats;
    Widget cell(String label, int? n, String key) => Column(
      key: ValueKey(key),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          n == null ? '–' : fmtInt(n),
          style: tt.headlineSmall?.copyWith(color: cs.primary),
        ),
        Text(label, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
      ],
    );
    final since = st?.registered == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(st!.registered! * 1000);
    return Column(
      key: const ValueKey('lastfm-stats'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                tr('lastfm.stats'),
                style: tt.titleSmall?.copyWith(color: cs.primary),
              ),
            ),
            if (fm.loadingStats)
              const Padding(
                padding: EdgeInsets.all(12),
                child: SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else
              IconButton(
                key: const ValueKey('lastfm-stats-refresh'),
                tooltip: tr('lastfm.stats.refresh'),
                icon: const Icon(Icons.refresh, size: 20),
                onPressed: fm.refreshStats,
              ),
          ],
        ),
        Wrap(
          spacing: 32,
          runSpacing: 14,
          children: [
            cell(
              tr('lastfm.stats.scrobbles'),
              st?.scrobbles,
              'lastfm-stat-scrobbles',
            ),
            cell(
              tr('lastfm.stats.artists'),
              st?.artists,
              'lastfm-stat-artists',
            ),
            cell(tr('lastfm.stats.albums'), st?.albums, 'lastfm-stat-albums'),
            cell(tr('lastfm.stats.tracks'), st?.tracks, 'lastfm-stat-tracks'),
          ],
        ),
        if (since != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              tr('lastfm.stats.since', {
                'date':
                    '${monthAbbr[since.month - 1]} ${since.day}, ${since.year}',
              }),
              key: const ValueKey('lastfm-stats-since'),
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
            ),
          ),
        if (fm.statsError != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              fm.statsError!,
              key: const ValueKey('lastfm-stats-error'),
              style: TextStyle(color: cs.error, fontSize: 12),
            ),
          ),
      ],
    );
  }
}
