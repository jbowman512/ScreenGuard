import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:screenguard/api/dispatch.dart';
import 'package:screenguard/services/db.dart';

void main() {
  late Directory tmp;
  late DatabaseService db;
  late ScreenGuardDispatch dispatch;

  setUp(() {
    ensureSqliteLoaded();
    tmp = Directory.systemTemp.createTempSync('sg_policy_filter');
    db = DatabaseService();
    db.init(path: '${tmp.path}/usage.db');
    dispatch = ScreenGuardDispatch(db: db);
  });

  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('isFilterEnabled defaults false', () {
    expect(dispatch.call('policy', 'isFilterEnabled', const {}), isFalse);
  });

  test('setFilterEnabled round-trips', () {
    dispatch.call('policy', 'setFilterEnabled', {'enabled': true});
    expect(dispatch.call('policy', 'isFilterEnabled', const {}), isTrue);
  });

  test('getFilterStatus without a filter service reports not loaded', () {
    final s =
        dispatch.call('policy', 'getFilterStatus', const {}) as Map<String, dynamic>;
    expect(s['loaded'], isFalse);
  });

  test('decommissionFilter disables and records a permanent row', () {
    dispatch.call('policy', 'setFilterEnabled', {'enabled': true});
    dispatch.call('policy', 'decommissionFilter', const {});
    expect(db.isFilterEnabled(), isFalse);
    final rows = db.filterEvents();
    expect(rows.last['kind'], 'decommission');
  });
}
