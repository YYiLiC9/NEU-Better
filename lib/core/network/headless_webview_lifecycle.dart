import 'dart:async';

import 'package:flutter/foundation.dart';

/// Serializes headless WebView tasks, disposes the instance after an idle
/// period, and retries instance creation once on failure.
class HeadlessWebViewLifecycle<T> {
  HeadlessWebViewLifecycle(
    this._create,
    this._dispose,
    this._onAfterTask, {
    this.idleDelay = const Duration(minutes: 5),
    this.createRetryDelay = const Duration(milliseconds: 500),
  });

  final Future<T> Function() _create;
  final Future<void> Function(T instance) _dispose;
  final Future<void> Function(T instance) _onAfterTask;
  final Duration idleDelay;
  final Duration createRetryDelay;

  Future<void> _queue = Future<void>.value();
  T? _instance;
  Timer? _idleTimer;
  bool _closed = false;

  Future<R?> run<R>(Future<R?> Function(T instance) body) {
    if (_closed) {
      return Future<R?>.error(StateError('HeadlessWebViewLifecycle is closed'));
    }
    _idleTimer?.cancel();
    _idleTimer = null;

    final completer = Completer<R?>();
    // All work (including idle disposal) runs on the same serialized queue so
    // a timer firing cannot dispose an instance a task is currently using.
    _queue = _queue.then((_) async {
      _idleTimer?.cancel();
      _idleTimer = null;
      R? result;
      Object? error;
      StackTrace? stackTrace;
      try {
        final instance = await _acquire();
        result = await body(instance);
      } catch (e, st) {
        error = e;
        stackTrace = st;
      } finally {
        final instance = _instance;
        if (instance != null) {
          try {
            await _onAfterTask(instance);
          } catch (_) {}
        }
        _scheduleIdleDispose();
      }
      // Complete only after cleanup so a follow-up task from the caller never
      // overlaps in-flight cleanup and sees the idle timer already scheduled.
      if (completer.isCompleted) return;
      if (error != null) {
        completer.completeError(error, stackTrace);
      } else {
        completer.complete(result);
      }
    });
    return completer.future;
  }

  Future<T> _acquire() async {
    final existing = _instance;
    if (existing != null) return existing;
    try {
      final created = await _create();
      _instance = created;
      return created;
    } catch (_) {
      await Future<void>.delayed(createRetryDelay);
      final created = await _create();
      _instance = created;
      return created;
    }
  }

  void _scheduleIdleDispose() {
    _idleTimer?.cancel();
    if (_instance == null || _closed) return;
    _idleTimer = Timer(idleDelay, () {
      _idleTimer = null;
      _queue = _queue.then((_) async {
        final instance = _instance;
        if (instance == null) return;
        // Clear the reference before awaiting native disposal so subsequent
        // tasks never reuse a controller that is being torn down.
        _instance = null;
        try {
          await _dispose(instance);
        } catch (_) {}
      });
    });
  }

  @visibleForTesting
  Future<void> disposeNowForTest() async {
    _closed = true;
    _idleTimer?.cancel();
    _idleTimer = null;
    final done = _queue.then((_) async {
      final instance = _instance;
      _instance = null;
      if (instance != null) {
        await _dispose(instance);
      }
    });
    _queue = done;
    await done;
  }
}
