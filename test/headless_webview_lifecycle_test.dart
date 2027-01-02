import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/core/network/headless_webview_lifecycle.dart';

class _FakeItem {
  _FakeItem(this.id);

  final int id;
  bool disposed = false;
  int afterTaskCalls = 0;
}

void main() {
  test('disposes after idle delay and recreates on next run', () async {
    var createCount = 0;
    var disposeCount = 0;
    final items = <_FakeItem>[];

    final lifecycle = HeadlessWebViewLifecycle<_FakeItem>(
      () async {
        final item = _FakeItem(++createCount);
        items.add(item);
        return item;
      },
      (item) async {
        item.disposed = true;
        disposeCount++;
      },
      (item) async {
        item.afterTaskCalls++;
      },
      idleDelay: const Duration(milliseconds: 120),
      createRetryDelay: const Duration(milliseconds: 10),
    );
    addTearDown(lifecycle.disposeNowForTest);

    final first = await lifecycle.run((item) async => item.id);
    expect(first, 1);
    expect(items.first.afterTaskCalls, 1);
    expect(disposeCount, 0);

    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(items.first.disposed, isTrue);
    expect(disposeCount, 1);

    final second = await lifecycle.run((item) async => item.id);
    expect(second, 2);
    expect(createCount, 2);
  });

  test('reuses instance within idle window and restarts the timer', () async {
    var createCount = 0;
    var disposeCount = 0;

    final lifecycle = HeadlessWebViewLifecycle<_FakeItem>(
      () async => _FakeItem(++createCount),
      (item) async {
        item.disposed = true;
        disposeCount++;
      },
      (item) async {},
      idleDelay: const Duration(milliseconds: 300),
      createRetryDelay: const Duration(milliseconds: 10),
    );
    addTearDown(lifecycle.disposeNowForTest);

    final firstId = await lifecycle.run((item) async => item.id);
    await Future<void>.delayed(const Duration(milliseconds: 180));
    final secondId = await lifecycle.run((item) async => item.id);
    expect(secondId, firstId);
    expect(createCount, 1);

    await Future<void>.delayed(const Duration(milliseconds: 180));
    expect(disposeCount, 0);

    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(disposeCount, 1);
  });

  test('does not dispose an instance while a task is still running', () async {
    var createCount = 0;
    _FakeItem? active;

    final lifecycle = HeadlessWebViewLifecycle<_FakeItem>(
      () async => active = _FakeItem(++createCount),
      (item) async => item.disposed = true,
      (item) async {},
      idleDelay: const Duration(milliseconds: 60),
      createRetryDelay: const Duration(milliseconds: 10),
    );
    addTearDown(lifecycle.disposeNowForTest);

    final pending = lifecycle.run((item) async {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      return item;
    });

    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(active?.disposed, isFalse);

    final finished = await pending;
    expect(finished?.disposed, isFalse);
    expect(createCount, 1);
  });

  test('retries creation once after failure and succeeds', () async {
    var attempts = 0;

    final lifecycle = HeadlessWebViewLifecycle<_FakeItem>(
      () async {
        attempts++;
        if (attempts == 1) throw StateError('transient init failure');
        return _FakeItem(attempts);
      },
      (item) async => item.disposed = true,
      (item) async {},
      idleDelay: const Duration(seconds: 1),
      createRetryDelay: const Duration(milliseconds: 10),
    );
    addTearDown(lifecycle.disposeNowForTest);

    final id = await lifecycle.run((item) async => item.id);
    expect(id, 2);
    expect(attempts, 2);
  });

  test('surfaces error when retry also fails and leaves no timer', () async {
    var attempts = 0;
    var disposeCount = 0;

    final lifecycle = HeadlessWebViewLifecycle<_FakeItem>(
      () async {
        attempts++;
        throw StateError('init failure $attempts');
      },
      (item) async {
        item.disposed = true;
        disposeCount++;
      },
      (item) async {},
      idleDelay: const Duration(milliseconds: 40),
      createRetryDelay: const Duration(milliseconds: 10),
    );

    await expectLater(
      lifecycle.run((item) async => item.id),
      throwsA(isA<StateError>()),
    );
    expect(attempts, 2);
    expect(disposeCount, 0);

    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(disposeCount, 0);
    await lifecycle.disposeNowForTest();
  });

  test('cleanup failure does not fail task result or idle dispose', () async {
    var disposeCount = 0;
    var cleanupCalls = 0;

    final lifecycle = HeadlessWebViewLifecycle<_FakeItem>(
      () async => _FakeItem(1),
      (item) async {
        item.disposed = true;
        disposeCount++;
      },
      (item) async {
        cleanupCalls++;
        throw StateError('about:blank failed');
      },
      idleDelay: const Duration(milliseconds: 60),
      createRetryDelay: const Duration(milliseconds: 10),
    );
    addTearDown(lifecycle.disposeNowForTest);

    final value = await lifecycle.run((item) async => 'ok');
    expect(value, 'ok');
    expect(cleanupCalls, 1);

    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(disposeCount, 1);
  });

  test('completes returned future only after task cleanup finishes', () async {
    var cleanupFinished = false;
    final lifecycle = HeadlessWebViewLifecycle<_FakeItem>(
      () async => _FakeItem(1),
      (item) async => item.disposed = true,
      (item) async {
        await Future<void>.delayed(const Duration(milliseconds: 40));
        cleanupFinished = true;
      },
      idleDelay: const Duration(seconds: 1),
    );
    addTearDown(lifecycle.disposeNowForTest);

    await lifecycle.run((item) async => 'ok');
    expect(cleanupFinished, isTrue);
  });

  test('serializes overlapping runs on one shared instance', () async {
    var createCount = 0;
    final order = <String>[];
    final firstEntered = Completer<void>();
    final releaseFirst = Completer<void>();

    final lifecycle = HeadlessWebViewLifecycle<_FakeItem>(
      () async => _FakeItem(++createCount),
      (item) async => item.disposed = true,
      (item) async {},
      idleDelay: const Duration(seconds: 1),
    );
    addTearDown(lifecycle.disposeNowForTest);

    final first = lifecycle.run((item) async {
      order.add('first-start-${item.id}');
      firstEntered.complete();
      await releaseFirst.future;
      order.add('first-end-${item.id}');
      return item.id;
    });

    await firstEntered.future;
    final second = lifecycle.run((item) async {
      order.add('second-start-${item.id}');
      return item.id;
    });

    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(order, ['first-start-1']);
    releaseFirst.complete();
    final results = await Future.wait([first, second]);

    expect(results, [1, 1]);
    expect(createCount, 1);
    expect(order, ['first-start-1', 'first-end-1', 'second-start-1']);
  });
}
