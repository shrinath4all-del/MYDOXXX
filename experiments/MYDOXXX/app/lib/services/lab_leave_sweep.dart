import 'dart:async';

import '../config/test_lab_config.dart';
import '../models/care_duty_roster.dart';
import '../utils/ist_clock.dart';

/// TEST LAB ONLY: stands in for the server sweep that approves a
/// short-notice leave the agency did not decline in time.
///
/// In the real app a timed server function does this (functions_push:
/// "leave auto-approve"). No server functions run for the test database, so
/// in the test lab a short-notice leave would wait for ever. Here the app
/// does the same step itself: while someone has the leave requests on screen
/// (the agency's console, or the staff member's roster), a request whose time
/// is up is approved, exactly as the server would write it.
///
/// A normal build never does this: [TestLabConfig.enabled] is a compile-time
/// flag, and without it [watch] hands back the stream untouched.
class LabLeaveSweep {
  LabLeaveSweep._();

  /// How often an open screen looks again (the server sweep's job is timed
  /// too; a minute is close enough for a test room).
  static const Duration every = Duration(minutes: 1);

  /// The requests the server sweep would approve at [now].
  static List<Map<String, dynamic>> due(
          Iterable<Map<String, dynamic>> requests, DateTime now) =>
      [
        for (final r in requests)
          if (LeaveNotice.dueForAutoApproval(r, now)) r
      ];

  /// What the server sweep writes on a request it approves: the leave is
  /// granted and the duty is offered to the relief pool.
  static Map<String, dynamic> approval(Map<String, dynamic> r, DateTime now) => {
        'status': 'pending',
        'poolUids': [
          for (final u in (r['pendingPoolUids'] as List? ?? const []))
            u.toString()
        ],
        'approvedAt': now.toIso8601String(),
        'autoApproved': true,
      };

  /// [source] unchanged in a normal build. In the test lab: the same events,
  /// and each request in them whose time is up is handed to [approve] (its
  /// id), now and again every [every] while someone is listening. [approve]
  /// must check the request again itself; a failure is ignored and retried on
  /// the next look.
  static Stream<List<Map<String, dynamic>>> watch(
    Stream<List<Map<String, dynamic>>> source,
    Future<void> Function(String requestId) approve, {
    bool active = TestLabConfig.enabled,
    Duration every = LabLeaveSweep.every,
    DateTime Function() clock = IstClock.now,
  }) {
    if (!active) return source;
    late StreamController<List<Map<String, dynamic>>> out;
    StreamSubscription<List<Map<String, dynamic>>>? sub;
    Timer? timer;
    var latest = const <Map<String, dynamic>>[];
    final busy = <String>{};

    void sweep() {
      for (final r in due(latest, clock())) {
        final id = (r['id'] ?? '').toString();
        if (id.isEmpty || !busy.add(id)) continue;
        approve(id).catchError((_) {}).whenComplete(() => busy.remove(id));
      }
    }

    out = StreamController<List<Map<String, dynamic>>>(
      onListen: () {
        sub = source.listen((list) {
          latest = list;
          out.add(list);
          sweep();
        }, onError: out.addError, onDone: out.close);
        timer = Timer.periodic(every, (_) => sweep());
      },
      onCancel: () async {
        timer?.cancel();
        await sub?.cancel();
      },
    );
    return out.stream;
  }
}
