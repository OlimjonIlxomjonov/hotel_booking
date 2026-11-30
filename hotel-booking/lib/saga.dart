library;

import 'package:postgres/postgres.dart';

class SagaStep {
  SagaStep(this.name, this.action, [this.compensation]);

  final String name;
  final Future<void> Function() action;
  final Future<void> Function()? compensation;
}

typedef StuckRun = ({String id, String step, String error});

abstract interface class SagaLog {
  Future<void> started(String runId);

  Future<void> record(String runId, String step, String outcome);

  Future<void> finish(String runId, String status, {String? step, String? error});

  Future<List<StuckRun>> inTray();
}

class SagaCoordinator {
  SagaCoordinator(this._log);

  final SagaLog _log;

  Future<String> run(String runId, List<SagaStep> steps) async {
    await _log.started(runId);
    final done = <SagaStep>[];
    for (final step in steps) {
      try {
        await step.action();
        await _log.record(runId, step.name, 'done');
        done.add(step);
      } catch (failure) {
        await _log.record(runId, step.name, 'failed: $failure');
        for (final finished in done.reversed) {
          final undo = finished.compensation;
          if (undo == null) continue;
          try {
            await undo();
            await _log.record(runId, 'undo ${finished.name}', 'done');
          } catch (undoFailure) {
            await _log.record(runId, 'undo ${finished.name}', 'failed: $undoFailure');
            await _log.finish(runId, 'NeedsAttention',
                step: 'undo ${finished.name}', error: '$undoFailure');
            return 'NeedsAttention';
          }
        }
        await _log.finish(runId, 'Compensated', step: step.name, error: '$failure');
        return 'Compensated';
      }
    }
    await _log.finish(runId, 'Completed');
    return 'Completed';
  }
}

class PostgresSagaLog implements SagaLog {
  PostgresSagaLog(this._db);

  final Session _db;

  @override
  Future<void> started(String runId) => _db.execute(
      Sql.named("INSERT INTO saga_runs (id, status) VALUES (@id, 'Running')"),
      parameters: {'id': runId});

  @override
  Future<void> record(String runId, String step, String outcome) => _db.execute(
      Sql.named('INSERT INTO saga_log (run_id, step, outcome) VALUES (@id, @step, @outcome)'),
      parameters: {'id': runId, 'step': step, 'outcome': outcome});

  @override
  Future<void> finish(String runId, String status, {String? step, String? error}) => _db.execute(
      Sql.named('UPDATE saga_runs SET status = @status, step = @step, error = @error, '
          'updated_at = now() WHERE id = @id'),
      parameters: {'id': runId, 'status': status, 'step': step, 'error': error});

  @override
  Future<List<StuckRun>> inTray() async => [
        for (final [id, step, error] in await _db.execute(
            "SELECT id, step, error FROM saga_runs WHERE status = 'NeedsAttention' ORDER BY id"))
          (id: id as String, step: step as String, error: error as String),
      ];
}
