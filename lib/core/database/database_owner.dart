import 'dart:async';
import 'dart:isolate';
import 'dart:ui';

/// Who has the diary open in this process: the app or the hourly worker.
///
/// The database plugin runs every connection in the process on one native
/// thread. If the app and the worker both have the diary open, a query that
/// waits on the other's lock blocks that thread, the other can never finish,
/// and both hang (the app stuck on "Checking for your diary..."). So only one
/// of them uses it at a time: the worker skips a run while the app is open,
/// and the app waits for a run that already started.
enum DatabaseOwner { app, worker }

final _answering = <DatabaseOwner, ReceivePort>{};

/// What the app does when the worker skips a run because the app is alive:
/// write the finished day's summary. The app can be alive for days with its
/// screen closed, so it can't wait for the user to open it.
Future<void> Function()? onWorkerSkipped;

String _name(DatabaseOwner owner) => 'chronologe_${owner.name}';

/// Registers this isolate as [owner] and answers [isRunning] while it lives.
void claimDatabase(DatabaseOwner owner) {
  _answering.remove(owner)?.close();
  final port = ReceivePort()
    ..listen((message) async {
      if (message is SendPort) message.send(true);
      if (message case (workerSkipped: final SendPort done)) {
        await onWorkerSkipped?.call();
        done.send(true);
      }
    });
  _answering[owner] = port;
  IsolateNameServer.removePortNameMapping(_name(owner));
  IsolateNameServer.registerPortWithName(port.sendPort, _name(owner));
}

void releaseDatabase(DatabaseOwner owner) {
  IsolateNameServer.removePortNameMapping(_name(owner));
  _answering.remove(owner)?.close();
}

/// Whether [owner] is registered and still answers. One that crashed stops
/// answering, and its stale name is cleared.
Future<bool> isRunning(DatabaseOwner owner) async {
  final port = IsolateNameServer.lookupPortByName(_name(owner));
  if (port == null) return false;
  final reply = ReceivePort();
  try {
    port.send(reply.sendPort);
    await reply.first.timeout(const Duration(seconds: 1));
    return true;
  } on TimeoutException {
    IsolateNameServer.removePortNameMapping(_name(owner));
    return false;
  } finally {
    reply.close();
  }
}

/// Tells the app that the worker skipped its run, and waits for what the app
/// does about it: Android may cut the network off once the worker returns.
Future<void> reportWorkerSkipped() async {
  final app = IsolateNameServer.lookupPortByName(_name(DatabaseOwner.app));
  final done = ReceivePort();
  try {
    app?.send((workerSkipped: done.sendPort));
    await done.first.timeout(const Duration(minutes: 1));
  } on TimeoutException {
    // The app goes on by itself, or tries again next hour.
  } finally {
    done.close();
  }
}

/// Waits, at most [limit], for a worker run that already started.
Future<void> waitForWorker({
  Duration limit = const Duration(minutes: 2),
}) async {
  final until = DateTime.now().add(limit);
  while (DateTime.now().isBefore(until) &&
      await isRunning(DatabaseOwner.worker)) {
    await Future<void>.delayed(const Duration(milliseconds: 300));
  }
}
