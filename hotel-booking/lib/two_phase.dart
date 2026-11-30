library;

import 'dart:io';

import 'package:postgres/postgres.dart';

enum Decision { commit, abort }

abstract interface class Participant {
  String get name;

  Future<void> prepare(String gid);

  Future<void> commit(String gid);

  Future<void> rollback(String gid);
}

abstract interface class DecisionLog {
  Future<void> write(String gid, Decision decision);

  Future<Decision?> read(String gid);
}

class FileDecisionLog implements DecisionLog {
  FileDecisionLog(this._file);

  final File _file;

  @override
  Future<void> write(String gid, Decision decision) =>
      _file.writeAsString('$gid ${decision.name}\n', mode: FileMode.append, flush: true);

  @override
  Future<Decision?> read(String gid) async {
    if (!await _file.exists()) return null;
    Decision? found;
    for (final line in await _file.readAsLines()) {
      final [id, name] = line.split(' ');
      if (id == gid) found = Decision.values.byName(name);
    }
    return found;
  }
}

class TwoPhaseCoordinator {
  TwoPhaseCoordinator(this._log);

  final DecisionLog _log;

  Future<bool> run(String gid, List<Participant> participants,
      {Future<void> Function()? afterDecision}) async {
    final prepared = <Participant>[];
    try {
      for (final participant in participants) {
        await participant.prepare(gid);
        prepared.add(participant);
      }
    } catch (failure) {
      await _log.write(gid, Decision.abort);
      for (final participant in prepared) {
        await participant.rollback(gid);
      }
      return false;
    }
    await _log.write(gid, Decision.commit);
    await afterDecision?.call();
    for (final participant in participants) {
      await participant.commit(gid);
    }
    return true;
  }

  Future<Decision> recover(String gid, List<Participant> participants) async {
    final decision = await _log.read(gid) ?? Decision.abort;
    for (final participant in participants) {
      if (decision == Decision.commit) {
        await participant.commit(gid);
      } else {
        await participant.rollback(gid);
      }
    }
    return decision;
  }
}

final _safeGid = RegExp(r'^[A-Za-z0-9-]{1,100}$');

class PostgresParticipant implements Participant {
  PostgresParticipant(this.name, this._endpoint, this._work, {Connection? connection})
      : _connection = connection,
        _ownsConnection = connection == null;

  @override
  final String name;
  final Endpoint _endpoint;
  final Future<void> Function(Session session) _work;
  final bool _ownsConnection;
  Connection? _connection;

  Future<Connection> _open() async => _connection ??=
      await Connection.open(_endpoint, settings: ConnectionSettings(sslMode: SslMode.disable));

  String _checked(String gid) {
    final own = '$gid-$name';
    if (!_safeGid.hasMatch(own)) throw ArgumentError.value(own, 'gid', 'letters, digits and -');
    return own;
  }

  @override
  Future<void> prepare(String gid) async {
    final connection = await _open();
    await connection.execute('BEGIN');
    try {
      await _work(connection);
      await connection.execute("PREPARE TRANSACTION '${_checked(gid)}'");
    } catch (failure) {
      await connection.execute('ROLLBACK');
      rethrow;
    }
  }

  @override
  Future<void> commit(String gid) async =>
      (await _open()).execute("COMMIT PREPARED '${_checked(gid)}'");

  @override
  Future<void> rollback(String gid) async =>
      (await _open()).execute("ROLLBACK PREPARED '${_checked(gid)}'");

  Future<void> close() async {
    if (_ownsConnection) await _connection?.close();
  }
}
