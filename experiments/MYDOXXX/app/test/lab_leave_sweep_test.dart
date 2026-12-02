import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mydox/models/care_duty_roster.dart';
import 'package:mydox/services/lab_leave_sweep.dart';

/// The test-lab stand-in for the server sweep that approves a short-notice
/// leave the agency did not decline in time.
void main() {
  // 27 Nov 2026, 11:30 India time
  final now = DateTime.utc(2026, 11, 27, 6);

  Map<String, dynamic> leave(String id,
          {int autoInMinutes = -1,
          String status = 'awaiting_agency',
          String type = 'leave',
          String mode = LeaveNotice.declineOnlyMode,
          List<String> pool = const ['r1', 'r2']}) =>
      {
        'id': id,
        'type': type,
        'status': status,
        'leaveMode': mode,
        'autoApproveAt':
            now.add(Duration(minutes: autoInMinutes)).toIso8601String(),
        'pendingPoolUids': pool,
        'poolUids': <String>[],
      };

  List<String> ids(Iterable<Map<String, dynamic>> l) =>
      [for (final r in l) r['id'].toString()];

  group('which requests are approved', () {
    test('a short-notice leave whose time is up', () {
      expect(ids(LabLeaveSweep.due([leave('a')], now)), ['a']);
      // exactly at the time counts, as on the server (at <= now)
      expect(ids(LabLeaveSweep.due([leave('a', autoInMinutes: 0)], now)), ['a']);
    });

    test('not before its time', () {
      expect(LabLeaveSweep.due([leave('a', autoInMinutes: 1)], now), isEmpty);
    });

    test('not a leave the agency must approve (48 hours or more ahead)', () {
      expect(
          LabLeaveSweep.due([leave('a', mode: LeaveNotice.approveMode)], now),
          isEmpty);
      // an old record with no mode at all
      expect(
          LabLeaveSweep.due([
            {'id': 'old', 'type': 'leave', 'status': 'awaiting_agency'}
          ], now),
          isEmpty);
    });

    test('not one that was declined, withdrawn or already approved', () {
      for (final status in [
        'declined',
        'withdrawn',
        'pending',
        'accepted',
        'awaiting_hospital'
      ]) {
        expect(LabLeaveSweep.due([leave('a', status: status)], now), isEmpty,
            reason: status);
      }
    });

    test('never a swap', () {
      expect(LabLeaveSweep.due([leave('a', type: 'swap')], now), isEmpty);
    });

    test('the same answer for a real instant and India wall-clock time', () {
      // 11:29 and 11:31 India time as plain (wall-clock) values
      final before = DateTime(2026, 11, 27, 11, 29);
      final after = DateTime(2026, 11, 27, 11, 31);
      final r = leave('a', autoInMinutes: 0); // due at 11:30 India time
      expect(LabLeaveSweep.due([r], before), isEmpty);
      expect(ids(LabLeaveSweep.due([r], after)), ['a']);
    });
  });

  test('the approval is what the server sweep writes', () {
    final at = DateTime(2026, 11, 27, 11, 31);
    expect(LabLeaveSweep.approval(leave('a'), at), {
      'status': 'pending',
      'poolUids': ['r1', 'r2'],
      'approvedAt': '2026-11-27T11:31:00.000',
      'autoApproved': true,
    });
    expect(LabLeaveSweep.approval({'id': 'x'}, at)['poolUids'], isEmpty);
  });

  group('watching a list of requests', () {
    Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 30));

    test('a normal build hands the stream back untouched', () async {
      final source = Stream.value([leave('a')]);
      var approved = 0;
      final watched = LabLeaveSweep.watch(source, (_) async => approved++,
          active: false, clock: () => now);
      expect(identical(watched, source), isTrue);
      await watched.drain<void>();
      expect(approved, 0);
    });

    test('in the test lab, due requests are approved and events pass through',
        () async {
      final source = StreamController<List<Map<String, dynamic>>>();
      final approved = <String>[];
      final seen = <List<String>>[];
      final sub = LabLeaveSweep.watch(source.stream, (id) async => approved.add(id),
              active: true,
              every: const Duration(hours: 1),
              clock: () => now)
          .listen((l) => seen.add(ids(l)));
      source.add([leave('due'), leave('later', autoInMinutes: 30)]);
      await settle();
      expect(seen, [
        ['due', 'later']
      ]);
      expect(approved, ['due']);
      await sub.cancel();
      await source.close();
    });

    test('time passing on an open screen approves it, without a new event',
        () async {
      var clock = now;
      final source = StreamController<List<Map<String, dynamic>>>();
      final approved = <String>[];
      final sub = LabLeaveSweep.watch(source.stream, (id) async => approved.add(id),
              active: true,
              every: const Duration(milliseconds: 10),
              clock: () => clock)
          .listen((_) {});
      source.add([leave('a', autoInMinutes: 5)]);
      await settle();
      expect(approved, isEmpty);
      clock = now.add(const Duration(minutes: 6));
      await settle();
      expect(approved, isNotEmpty);
      expect(approved.toSet(), {'a'});
      await sub.cancel();
      await source.close();
    });

    test('one request is not approved twice at once', () async {
      final source = StreamController<List<Map<String, dynamic>>>();
      final gate = Completer<void>();
      var calls = 0;
      final sub = LabLeaveSweep.watch(source.stream, (id) {
        calls++;
        return gate.future;
      }, active: true, every: const Duration(milliseconds: 5), clock: () => now)
          .listen((_) {});
      source.add([leave('a')]);
      source.add([leave('a')]);
      await settle();
      expect(calls, 1);
      gate.complete();
      await sub.cancel();
      await source.close();
    });

    test('a failed approval does not break the list and is tried again',
        () async {
      final source = StreamController<List<Map<String, dynamic>>>();
      var calls = 0;
      final seen = <int>[];
      final errors = <Object>[];
      final sub = LabLeaveSweep.watch(source.stream, (id) async {
        calls++;
        throw StateError('offline');
      }, active: true, every: const Duration(milliseconds: 10), clock: () => now)
          .listen((l) => seen.add(l.length), onError: errors.add);
      source.add([leave('a')]);
      await settle();
      expect(seen, [1]);
      expect(errors, isEmpty);
      expect(calls, greaterThan(1));
      await sub.cancel();
      await source.close();
    });

    test('nothing runs after the screen closes', () async {
      final source = StreamController<List<Map<String, dynamic>>>();
      var calls = 0;
      var clock = now;
      final sub = LabLeaveSweep.watch(source.stream, (id) async => calls++,
              active: true,
              every: const Duration(milliseconds: 5),
              clock: () => clock)
          .listen((_) {});
      source.add([leave('a', autoInMinutes: 5)]);
      await settle();
      await sub.cancel();
      clock = now.add(const Duration(minutes: 10));
      await settle();
      expect(calls, 0);
      await source.close();
    });

    test('a request without an id is skipped', () async {
      final source = StreamController<List<Map<String, dynamic>>>();
      var calls = 0;
      final sub = LabLeaveSweep.watch(source.stream, (id) async => calls++,
              active: true, every: const Duration(hours: 1), clock: () => now)
          .listen((_) {});
      source.add([leave('a')..remove('id')]);
      await settle();
      expect(calls, 0);
      await sub.cancel();
      await source.close();
    });
  });

  test('the stand-in is off unless the build is the test lab', () {
    // this test file runs both ways in CI; the flag is compile-time only
    const lab = bool.fromEnvironment('MYDOXXX_TEST_LAB');
    final source = Stream.value(<Map<String, dynamic>>[]);
    final watched = LabLeaveSweep.watch(source, (_) async {});
    expect(identical(watched, source), !lab);
  });
}
