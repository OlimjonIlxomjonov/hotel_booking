import 'dart:convert';
import 'dart:io';

import 'package:hotel_booking/version_vector.dart';
import 'package:postgres/postgres.dart';

final hotel = Pool.withEndpoints([
  Endpoint(
    host: 'localhost',
    port: int.parse(Platform.environment['HOTEL_DB_PORT'] ?? '5432'),
    database: 'hotel',
    username: 'hotel',
    password: 'hotel',
  ),
], settings: PoolSettings(sslMode: SslMode.disable));

Future<List<Version>> load(String id) async {
  final rows = await hotel.execute(
    Sql.named('SELECT siblings::text FROM guest_requests WHERE reservation_id = @id'),
    parameters: {'id': id},
  );
  if (rows.isEmpty) return const [];
  return [
    for (final item in jsonDecode(rows.first.first as String) as List)
      Version.fromJson(item as Map<String, dynamic>),
  ];
}

Future<WriteOutcome> write(String id, String machine, String text, VersionVector context) =>
    hotel.runTx((tx) async {
      final rows = await tx.execute(
        Sql.named(
          'SELECT siblings::text FROM guest_requests WHERE reservation_id = @id FOR UPDATE',
        ),
        parameters: {'id': id},
      );
      final stored = rows.isEmpty
          ? <Version>[]
          : [
              for (final item in jsonDecode(rows.first.first as String) as List)
                Version.fromJson(item as Map<String, dynamic>),
            ];
      final result = applyWrite(stored, Version(text, context.bump(machine)));
      await tx.execute(
        Sql.named(
          'INSERT INTO guest_requests VALUES (@id, @siblings:jsonb) '
          'ON CONFLICT (reservation_id) DO UPDATE SET siblings = EXCLUDED.siblings',
        ),
        parameters: {
          'id': id,
          'siblings': [for (final version in result.kept) version.toJson()],
        },
      );
      return result.outcome;
    });

Future<void> show(String id) async {
  final siblings = await load(id);
  print(
    siblings.length > 1 ? 'CLASH on $id: ${siblings.length} versions kept' : '$id: one version',
  );
  for (final version in siblings) {
    print('  "${version.text}" ${version.vector}');
  }
}

Future<void> main() async {
  const id = 'R101';
  await hotel.execute(
    Sql.named('DELETE FROM guest_requests WHERE reservation_id = @id'),
    parameters: {'id': id},
  );

  print('desk writes the first request');
  print('  ${await write(id, 'desk', 'Late check-in', const VersionVector())}');
  final seenByBoth = contextOf(await load(id));
  print('desk and web both read it: $seenByBoth');

  print('desk (offline) edits it at 10:00');
  print('  ${await write(id, 'desk', 'Late check-in, 23:00', seenByBoth)}');
  print('web edits the version it read, at 10:01');
  print('  ${await write(id, 'web', 'Baby cot, please', seenByBoth)}');
  await show(id);
  print(
    'Last-writer-wins by timestamp would keep only "Baby cot, please" (10:01) '
    'and silently delete the desk\'s 23:00 check-in.',
  );

  print('\na receptionist reads both and writes one answer');
  print(
    '  ${await write(id, 'desk', 'Late check-in 23:00 and a baby cot', contextOf(await load(id)))}',
  );
  await show(id);

  print('\nan old tab sends a write based on the first version');
  print('  ${await write(id, 'web', 'Early check-in', seenByBoth)}');
  await show(id);
  await hotel.close();
}
