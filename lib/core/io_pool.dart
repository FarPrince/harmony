import 'dart:async';
import 'dart:isolate';

/// Runs short blocking file-system jobs (stat calls, tag reads, extracting a cover) on background isolates, a few at a
/// time and newest first, so scrolling through a grid of covers never waits on the disk.
///
/// The job must only capture values that can be sent to another isolate (strings, numbers, lists of them).
class IoPool {
  IoPool({this.limit = 3});
  final int limit;

  /// Tests run the job right here (isolate results do not arrive while a widget test pumps fake time).
  static bool inline = false;

  int _running = 0;
  final _queue = <(Completer<Object?>, Object? Function())>[];

  Future<T> run<T>(T Function() job) {
    if (inline) return Future.sync(job);
    final done = Completer<Object?>();
    _queue.add((done, job));
    _pump();
    return done.future.then((v) => v as T);
  }

  void _pump() {
    while (_running < limit && _queue.isNotEmpty) {
      // the most recently requested is the one on screen
      final (done, job) = _queue.removeLast();
      _running++;
      Isolate.run<Object?>(job)
          .then(done.complete, onError: done.completeError)
          .whenComplete(() {
            _running--;
            _pump();
          });
    }
  }
}

/// Shared by covers and artist pictures.
final ioPool = IoPool();
