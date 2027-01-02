import 'dart:isolate';
import 'dart:ui';

import 'package:chronologe/core/database/database_owner.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a registered owner answers until it is released', () async {
    expect(await isRunning(DatabaseOwner.worker), isFalse);
    claimDatabase(DatabaseOwner.worker);
    expect(await isRunning(DatabaseOwner.worker), isTrue);
    releaseDatabase(DatabaseOwner.worker);
    expect(await isRunning(DatabaseOwner.worker), isFalse);
  });

  test('an owner that stopped answering is cleared', () async {
    // A port nobody listens to, like a worker isolate the OS killed.
    final silent = ReceivePort();
    IsolateNameServer.registerPortWithName(silent.sendPort, 'chronologe_app');
    expect(await isRunning(DatabaseOwner.app), isFalse);
    expect(IsolateNameServer.lookupPortByName('chronologe_app'), isNull);
    silent.close();
  });

  test('the app stops waiting once the worker is done', () async {
    claimDatabase(DatabaseOwner.worker);
    Future<void>.delayed(
      const Duration(milliseconds: 500),
      () => releaseDatabase(DatabaseOwner.worker),
    );
    final watch = Stopwatch()..start();
    await waitForWorker();
    expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
  });

  test('a skipped worker waits while the app does its job', () async {
    claimDatabase(DatabaseOwner.app);
    addTearDown(() => releaseDatabase(DatabaseOwner.app));
    var finished = false;
    onWorkerSkipped = () async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      finished = true;
    };
    addTearDown(() => onWorkerSkipped = null);
    await reportWorkerSkipped();
    expect(finished, isTrue);
  });
}
