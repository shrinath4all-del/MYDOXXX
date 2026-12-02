import 'package:flutter_test/flutter_test.dart';
import 'package:mydox/models/care_duty_roster.dart';
import 'package:mydox/services/nurse_agency_attendance.dart';

void main() {
  // 10 Oct 2026, 10:00 India time (04:30 UTC)
  final now = DateTime.utc(2026, 10, 10, 4, 30);
  const today = '2026-10-10';

  Map<String, dynamic> doctor(String id, String name,
          {String uid = '', String placement = 'pool', bool active = true}) =>
      {
        'id': id,
        'name': name,
        'userUid': uid,
        'placementType': placement,
        'active': active,
      };

  /// A duty that started [startMinsAgo] minutes before [now].
  Map<String, dynamic> duty(String id, String doctorId, String name,
      {required int startMinsAgo,
      String uid = '',
      DateTime? checkIn,
      String status = 'scheduled',
      String hospital = 'City Hospital'}) {
    final start = now.subtract(Duration(minutes: startMinsAgo));
    return {
      'id': id,
      'doctorId': doctorId,
      'doctorUserUid': uid,
      'doctorName': name,
      'hospitalName': hospital,
      'type': 'locum',
      'dutyType': 'icu',
      'date': today,
      'shiftStart': start,
      'shiftEnd': start.add(const Duration(hours: 7)),
      'checkInAt': checkIn,
      'status': status,
      'hospitalRate': 2000,
    };
  }

  Map<String, dynamic> leave(String uid, String name,
          {String status = 'accepted'}) =>
      {
        'type': 'leave',
        'status': status,
        'requesterUid': uid,
        'requesterName': name,
        'hospitalName': 'Leave Hospital',
        'sourceKey': '$today|morning',
      };

  NurseAgencyAttendance build({
    List<Map<String, dynamic>> doctors = const [],
    List<Map<String, dynamic>> duties = const [],
    List<Map<String, dynamic>> teams = const [],
    List<Map<String, dynamic>> leaves = const [],
  }) =>
      NurseAgencyAttendance.build(
          doctors: doctors,
          todayDuties: duties,
          teams: teams,
          leaveRequests: leaves,
          now: now);

  test('late only after 45 minutes without a check-in', () {
    final a = build(doctors: [
      doctor('d1', 'Asha'),
      doctor('d2', 'Bala'),
    ], duties: [
      duty('x1', 'd1', 'Asha', startMinsAgo: 30), // 30 min: still on time
      duty('x2', 'd2', 'Bala', startMinsAgo: 60), // 60 min: late
    ]);
    expect(a.late, 1);
    expect(a.rows.firstWhere((r) => r.name == 'Bala').state, 'late');
    expect(a.rows.firstWhere((r) => r.name == 'Asha').state, 'scheduled');
  });

  test('on duty and completed come from the check-in and check-out', () {
    final a = build(doctors: [
      doctor('d1', 'Asha'),
      doctor('d2', 'Bala'),
    ], duties: [
      duty('x1', 'd1', 'Asha',
          startMinsAgo: 120,
          checkIn: now.subtract(const Duration(minutes: 110)),
          status: 'on_duty'),
      duty('x2', 'd2', 'Bala', startMinsAgo: 600, status: 'completed'),
    ]);
    expect(a.onDuty, 1);
    expect(a.completed, 1);
    expect(a.noJob, 0);
  });

  test('on leave means absent, and a leave duty is not listed as late', () {
    final a = build(doctors: [
      doctor('d1', 'Asha', uid: 'u1'),
    ], duties: [
      duty('x1', 'd1', 'Asha', startMinsAgo: 90, uid: 'u1'),
    ], leaves: [
      leave('u1', 'Asha'),
    ]);
    expect(a.absent, 1);
    expect(a.onLeave, 1);
    expect(a.late, 0);
    expect(a.rows.single.state, 'absent');
    expect(a.rows.single.jobType, 'On leave');
  });

  test('leave that is not approved yet or was declined is not absence', () {
    final a = build(doctors: [
      doctor('d1', 'Asha', uid: 'u1'),
    ], leaves: [
      leave('u1', 'Asha', status: 'declined'),
      leave('u1', 'Asha', status: 'awaiting_agency'),
    ]);
    expect(a.absent, 0);
    expect(a.noJob, 1);
  });

  test('leave dates saved on the record also count', () {
    final d = doctor('d1', 'Asha');
    d['leaveFrom'] = '2026-10-09';
    d['leaveTo'] = '2026-10-11';
    final a = build(doctors: [d]);
    expect(a.absent, 1);
    expect(a.noJob, 0);
  });

  test('physicians with no duty today and not on leave have no job', () {
    final a = build(doctors: [
      doctor('d1', 'Asha'),
      doctor('d2', 'Bala', placement: 'permanent'), // placed elsewhere
      doctor('d3', 'Chitra', active: false),
      doctor('d4', 'Dev'),
    ], duties: [
      duty('x1', 'd4', 'Dev', startMinsAgo: 10),
    ]);
    expect(a.noJob, 1);
    expect(a.rows.where((r) => r.state == 'no_job').single.name, 'Asha');
  });

  test('a full-time team member on the morning shift is on duty now', () {
    final team = {
      'status': 'active',
      'hospitalName': 'Team Hospital',
      'dutyType': 'ward',
      'anchor': '2026-10-05',
      'members': ['u1', 'u2', 'u3'],
      'memberNames': {'u1': 'Asha', 'u2': 'Bala', 'u3': 'Chitra'},
    };
    final a = build(doctors: [
      doctor('d1', 'Asha', uid: 'u1'),
      doctor('d2', 'Bala', uid: 'u2'),
      doctor('d3', 'Chitra', uid: 'u3'),
    ], teams: [
      team
    ]);
    // 10:00 India time is inside the morning shift (08:00 to 15:00)
    expect(a.onDuty, 1);
    expect(a.fullTimePlaced, 3);
    expect(a.rows.where((r) => r.state == 'on_duty').single.jobType,
        'Full-time · Ward');
    expect(CareDutyClock.today(now).day, 10);
  });

  test('cancelled duties are ignored and nothing double counts', () {
    final a = build(doctors: [
      doctor('d1', 'Asha'),
    ], duties: [
      duty('x1', 'd1', 'Asha', startMinsAgo: 90, status: 'cancelled'),
    ]);
    expect(a.rows.length, 1);
    expect(a.noJob, 1);
  });
}
