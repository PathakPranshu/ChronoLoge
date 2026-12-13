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

String _name(DatabaseOwner owner) => 'chronologe_${owner.name}';

/// Registers this isolate as [owner] and answers [isRunning] while it lives.
void claimDatabase(DatabaseOwner owner) {
  _answering.remove(owner)?.close();
  final port = ReceivePort()
    ..listen((message) {
      if (message is SendPort) message.send(true);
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
