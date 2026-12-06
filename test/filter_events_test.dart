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

  test('filter_enabled setting defaults off', () {
    expect(db.isFilterEnabled(), isFalse);
    db.setFilterEnabled(true);
    expect(db.isFilterEnabled(), isTrue);
    db.setFilterEnabled(false);
    expect(db.isFilterEnabled(), isFalse);
  });
}
