import 'package:hotel_booking/two_phase.dart';
import 'package:test/test.dart';

class MemoryLog implements DecisionLog {
  final Map<String, Decision> decisions = {};

  @override
  Future<void> write(String gid, Decision decision) async => decisions[gid] = decision;

  @override
  Future<Decision?> read(String gid) async => decisions[gid];
}

class FakeParticipant implements Participant {
  FakeParticipant(this.name, {this.refuses = false});

  @override
  final String name;
  final bool refuses;
  final List<String> calls = [];

  @override
  Future<void> prepare(String gid) async {
    if (refuses) throw StateError('$name refused to prepare');
    calls.add('prepare');
  }

  @override
  Future<void> commit(String gid) async => calls.add('commit');

  @override
  Future<void> rollback(String gid) async => calls.add('rollback');
}

void main() {
  test('both participants prepare, then both commit', () async {
    final log = MemoryLog();
    final bookings = FakeParticipant('bookings');
    final payments = FakeParticipant('payments');

    final committed = await TwoPhaseCoordinator(log).run('booking-R101', [bookings, payments]);

    expect(committed, isTrue);
    expect(bookings.calls, ['prepare', 'commit']);
    expect(payments.calls, ['prepare', 'commit']);
    expect(log.decisions['booking-R101'], Decision.commit);
  });

  test('a participant that cannot prepare rolls back the one that did', () async {
    final log = MemoryLog();
    final bookings = FakeParticipant('bookings');
    final payments = FakeParticipant('payments', refuses: true);

    final committed = await TwoPhaseCoordinator(log).run('booking-R101', [bookings, payments]);

    expect(committed, isFalse);
    expect(bookings.calls, ['prepare', 'rollback']);
    expect(payments.calls, isEmpty);
    expect(log.decisions['booking-R101'], Decision.abort);
  });

  test('after a crash the decision log finishes what was prepared', () async {
    final log = MemoryLog();
    final bookings = FakeParticipant('bookings');
    final payments = FakeParticipant('payments');

    await expectLater(
        TwoPhaseCoordinator(log).run('booking-R101', [bookings, payments],
            afterDecision: () async => throw StateError('the coordinator was killed')),
        throwsStateError);
    expect(bookings.calls, ['prepare'], reason: 'prepared, and nobody told it the decision');

    final decision = await TwoPhaseCoordinator(log).recover('booking-R101', [bookings, payments]);

    expect(decision, Decision.commit);
    expect(bookings.calls, ['prepare', 'commit']);
    expect(payments.calls, ['prepare', 'commit']);
  });

  test('a prepared transaction with no decision in the log is rolled back', () async {
    final bookings = FakeParticipant('bookings');
    final decision = await TwoPhaseCoordinator(MemoryLog()).recover('booking-R999', [bookings]);

    expect(decision, Decision.abort);
    expect(bookings.calls, ['rollback']);
  });
}
