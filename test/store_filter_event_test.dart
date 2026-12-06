import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:screenguard/api/transport.dart';
import 'package:screenguard/services/db.dart';
import 'package:screenguard/services/filter/filter_events.dart';
import 'package:screenguard/services/store_backend.dart';

String? _findCompiler() {
  for (final c in ['cc', 'gcc', 'clang']) {
    try {
      final r = Process.runSync(c, ['--version']);
      if (r.exitCode == 0) return c;
    } catch (_) {}
  }
  return null;
}

void main() {
  final compiler = _findCompiler();

  late Directory tmp;
  late String socketPath;
  late String binary;
  late String dbPath;
  late Process worker;

  group('digiwelld-store filter_events',
      skip: compiler == null ? 'no C compiler' : null, () {
    setUpAll(() async {
      tmp = Directory.systemTemp.createTempSync('sg_store_filter');
      socketPath = '${tmp.path}/store.sock';
      binary = '${tmp.path}/digiwelld-store';
      dbPath = '${tmp.path}/usage.db';
      final build = Process.runSync(compiler!, [
        '-O2', '-Wall', '-Wextra', '-std=c99',
        '-o', binary,
        '${Directory.current.path}/src/store.c',
        '-lsqlite3',
      ]);
      expect(build.exitCode, 0,
          reason: 'cc failed:\n${build.stdout}\n${build.stderr}');
      worker =
          await Process.start(binary, ['--runtime', tmp.path, '--db', dbPath]);
      worker.stdout.drain<void>();
      worker.stderr.drain<void>();
      for (var i = 0; i < 50 && !File(socketPath).existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(File(socketPath).existsSync(), isTrue);
    });

    tearDownAll(() {
      worker.kill(ProcessSignal.sigterm);
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('schema has filter_events and rows chain across the wire', () async {
      final t = BrokerTransport(socketPath: socketPath);
      t.call('storage', 'init', const {});
      final sink = StoreWriteSink(t);
      sink.recordFilterEvent('block',
          app: 'firefox', domain: 'bad.example', rule: 'domain_block');
      sink.recordFilterEvent('block',
          app: 'chromium', rule: 'pornstar_exact', matchedTerm: 'rileyreid');
      sink.recordFilterEvent('decommission');

      final db = DatabaseService();
      db.init(path: dbPath);
      final rows = db.filterEvents();
      expect(rows, hasLength(3));
      expect(rows.first['prev_hash'], FilterEventHasher.genesisHash);
      expect(rows[1]['prev_hash'], rows[0]['hash']);
      expect(rows[2]['prev_hash'], rows[1]['hash']);
      // The Dart verifier must accept the C-written chain: hash parity.
      expect(verifyChain(rows), isNull);
    });
  });
}
