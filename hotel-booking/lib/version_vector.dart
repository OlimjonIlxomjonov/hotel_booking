library;

enum Order { before, after, equal, concurrent }

class VersionVector {
  const VersionVector([this.counters = const {}]);

  final Map<String, int> counters;

  VersionVector bump(String machine) =>
      VersionVector({...counters, machine: (counters[machine] ?? 0) + 1});

  VersionVector merge(VersionVector other) => VersionVector({
        for (final machine in {...counters.keys, ...other.counters.keys})
          machine: [counters[machine] ?? 0, other.counters[machine] ?? 0]
              .reduce((a, b) => a > b ? a : b),
      });

  Order compare(VersionVector other) {
    var behind = false;
    var ahead = false;
    for (final machine in {...counters.keys, ...other.counters.keys}) {
      final mine = counters[machine] ?? 0;
      final theirs = other.counters[machine] ?? 0;
      if (mine < theirs) behind = true;
      if (mine > theirs) ahead = true;
    }
    if (behind && ahead) return Order.concurrent;
    if (behind) return Order.before;
    if (ahead) return Order.after;
    return Order.equal;
  }

  Map<String, int> toJson() => counters;

  factory VersionVector.fromJson(Map<String, dynamic> json) =>
      VersionVector(json.map((machine, count) => MapEntry(machine, count as int)));

  @override
  String toString() => '{${counters.entries.map((e) => '${e.key}:${e.value}').join(', ')}}';
}

class Version {
  const Version(this.text, this.vector);

  final String text;
  final VersionVector vector;

  Map<String, Object> toJson() => {'text': text, 'vector': vector.toJson()};

  factory Version.fromJson(Map<String, dynamic> json) => Version(json['text'] as String,
      VersionVector.fromJson(json['vector'] as Map<String, dynamic>));
}

enum WriteOutcome { accepted, stale, clash }

({List<Version> kept, WriteOutcome outcome}) applyWrite(List<Version> stored, Version incoming) {
  final orders = [for (final version in stored) incoming.vector.compare(version.vector)];
  if (orders.any((order) => order == Order.before || order == Order.equal)) {
    return (kept: stored, outcome: WriteOutcome.stale);
  }
  final concurrent = [
    for (var i = 0; i < stored.length; i++)
      if (orders[i] == Order.concurrent) stored[i],
  ];
  return (
    kept: [...concurrent, incoming],
    outcome: concurrent.isEmpty ? WriteOutcome.accepted : WriteOutcome.clash,
  );
}

VersionVector contextOf(List<Version> siblings) => siblings.fold(
    const VersionVector(), (context, version) => context.merge(version.vector));
