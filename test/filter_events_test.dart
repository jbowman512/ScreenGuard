import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:screenguard/services/db.dart';
import 'package:screenguard/services/filter/filter_events.dart';

void main() {
  late Directory tmp;
  late DatabaseService db;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('sg_filter_events');
    db = DatabaseService();
    db.init(path: '${tmp.path}/usage.db');
  });

  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('first row chains from genesis', () {
    db.recordFilterEvent('block', app: 'firefox', rule: 'domain_block');
    final rows = db.filterEvents();
    expect(rows, hasLength(1));
    expect(rows.first['prev_hash'], FilterEventHasher.genesisHash);
    expect(rows.first['hash'], isNotEmpty);
  });

  test('second row chains from first', () {
    db.recordFilterEvent('block', app: 'firefox', rule: 'domain_block');
    db.recordFilterEvent('block', app: 'chromium', rule: 'pornstar_exact');
    final rows = db.filterEvents();
    expect(rows[1]['prev_hash'], rows[0]['hash']);
  });

  test('intact chain verifies', () {
    db.recordFilterEvent('block', app: 'firefox', rule: 'domain_block');
    db.recordFilterEvent('list_check');
    db.recordFilterEvent('decommission');
    expect(verifyChain(db.filterEvents()), isNull);
  });

  test('edited middle row is detected', () {
    db.recordFilterEvent('block', app: 'firefox', rule: 'domain_block');
    db.recordFilterEvent('block', app: 'chromium', rule: 'pornstar_exact');
    db.recordFilterEvent('block', app: 'firefox', rule: 'category_explicit');
    final rows = db.filterEvents();
    final middle = rows[1];
    middle['rule'] = 'domain_block'; // simulate tampering
    expect(verifyChain(rows), isNotNull);
  });

  test('deleted row is detected', () {
    db.recordFilterEvent('block', app: 'firefox', rule: 'domain_block');
    db.recordFilterEvent('block', app: 'chromium', rule: 'pornstar_exact');
    db.recordFilterEvent('block', app: 'firefox', rule: 'category_explicit');
    final rows = db.filterEvents()..removeAt(1);
    expect(verifyChain(rows), isNotNull);
  });

  test('pruned head (non-genesis prev_hash) still verifies', () {
    db.recordFilterEvent('block', app: 'firefox', rule: 'domain_block');
    db.recordFilterEvent('block', app: 'chromium', rule: 'pornstar_exact');
    db.recordFilterEvent('decommission');
    final rows = db.filterEvents();
    // Simulate a prior prune: the head row's prev_hash no longer points at
    // genesis, and the whole chain is recomputed from that anchor so every
    // row is internally consistent but not genesis-rooted.
    final anchor = 'a' * 64;
    rows[0]['prev_hash'] = anchor;
    for (var i = 0; i < rows.length; i++) {
      final r = rows[i];
      final prevHash = i == 0 ? anchor : rows[i - 1]['hash'] as String;
      r['prev_hash'] = prevHash;
      r['hash'] = FilterEventHasher.compute(
        prevHash: prevHash,
        id: r['id'] as int,
        at: r['at'] as String,
        kind: r['kind'] as String,
        app: r['app'] as String?,
        domain: r['domain'] as String?,
        rule: r['rule'] as String?,
        matchedTerm: r['matched_term'] as String?,
        title: r['title'] as String?,
        detail: r['detail'] as String?,
      );
    }
    expect(verifyChain(rows), isNull);
  });

  test('pruned head (oldest row deleted) still verifies', () {
    db.recordFilterEvent('block', app: 'firefox', rule: 'domain_block');
    db.recordFilterEvent('block', app: 'chromium', rule: 'pornstar_exact');
    db.recordFilterEvent('decommission');
    // A 90-day prune drops the oldest non-decommission rows; the surviving
    // head's prev_hash points at a deleted row, not genesis.
    final rows = db.filterEvents()..removeAt(0);
    expect(verifyChain(rows), isNull);
  });

  test('tampered head row is detected', () {
    db.recordFilterEvent('block', app: 'firefox', rule: 'domain_block');
    db.recordFilterEvent('block', app: 'chromium', rule: 'pornstar_exact');
    final rows = db.filterEvents();
    rows[0]['app'] = 'tampered'; // edit without recomputing the hash
    expect(verifyChain(rows), rows[0]['id']);
  });

  test('filter_enabled setting defaults off', () {
    expect(db.isFilterEnabled(), isFalse);
    db.setFilterEnabled(true);
    expect(db.isFilterEnabled(), isTrue);
    db.setFilterEnabled(false);
    expect(db.isFilterEnabled(), isFalse);
  });
}
