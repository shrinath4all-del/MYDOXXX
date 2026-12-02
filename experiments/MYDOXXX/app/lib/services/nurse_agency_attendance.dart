import '../models/care_duty_roster.dart';
import 'nurse_agency_day_duties.dart';
import 'care_agency_service.dart';
import 'nurse_duty_service.dart';
import '../utils/safe_cast.dart';
import '../utils/ist_clock.dart';

/// One line of the agency console's duty list: a nurse and what they
/// are doing today.
class NurseAttendanceRow {
  /// on_duty, late, scheduled, completed, absent (on leave) or no_job.
  final String state;
  final String name;

  /// The agency's own record id for the nurse ('' when not on its roster).
  final String doctorId;
  final String uid;
  final String hospital;

  /// "Locum · ICU", "Full-time · Ward", "On leave", "Available".
  final String jobType;
  final DateTime? start;
  final DateTime? end;
  final DateTime? checkIn;

  /// Minutes late (0 when on time).
  final int lateBy;

  /// What the hospital pays for the day (0 when not known).
  final int pay;

  /// The agency's duty record, when the row comes from one (to act on it).
  final Map<String, dynamic>? duty;
  const NurseAttendanceRow({
    required this.state,
    required this.name,
    this.doctorId = '',
    this.uid = '',
    this.hospital = '',
    this.jobType = '',
    this.start,
    this.end,
    this.checkIn,
    this.lateBy = 0,
    this.pay = 0,
    this.duty,
  });
}

/// Who is on duty, late, absent (on leave) or without a job today, worked out
/// for the agency's console from its nurses, their locum duties, its
/// full-time teams and the leave it approved.
///
/// Late: a duty that began more than [CareAgencyService.lateAfterMinutes]
/// (45) minutes ago with no check-in, or a check-in made that late.
/// Absent: the nurse is on leave today (approved leave, or the leave dates
/// saved on their record) or the duty was marked absent.
class NurseAgencyAttendance {
  final List<NurseAttendanceRow> rows;
  final int onDuty;
  final int late;
  final int absent;
  final int completed;
  final int noJob;

  /// Different nurses on leave today.
  final int onLeave;

  /// Different nurses in the agency's active full-time teams.
  final int fullTimePlaced;
  const NurseAgencyAttendance({
    required this.rows,
    required this.onDuty,
    required this.late,
    required this.absent,
    required this.completed,
    required this.noJob,
    required this.onLeave,
    required this.fullTimePlaced,
  });

  static DateTime _at(DateTime day, int hour) =>
      CareDutyClock.istToUtc(day.year, day.month, day.day, hour);

  static ({DateTime start, DateTime end}) _window(DateTime day, String part) {
    switch (part) {
      case 'morning':
        return (start: _at(day, 8), end: _at(day, 15));
      case 'afternoon':
        return (start: _at(day, 15), end: _at(day, 22));
      default:
        return (
          start: _at(day, 22),
          end: _at(day.add(const Duration(days: 1)), 8)
        );
    }
  }

  static String _dutyName(String type) => switch (type) {
        'icu' => 'ICU',
        'ward' => 'Ward',
        'casualty' => 'Casualty',
        'specialty' => 'Speciality',
        'night' => 'Night',
        _ => '',
      };

  static String _job(String kind, String dutyType) {
    final d = _dutyName(dutyType);
    return d.isEmpty ? kind : '$kind · $d';
  }

  static NurseAgencyAttendance build({
    required List<Map<String, dynamic>> doctors,
    required List<Map<String, dynamic>> todayDuties,
    required List<Map<String, dynamic>> teams,
    required List<Map<String, dynamic>> leaveRequests,
    required DateTime now,
  }) {
    // [now] is an India wall-clock time (as everywhere in the app) or a real
    // instant. Duty times are India wall-clock times; roster windows are real
    // instants: compare each with its own kind, whatever zone the device is in.
    final at = IstClock.toInstant(now);
    now = IstClock.wall(now);
    final today = CareDutyClock.today(now);
    final todayKey = CareAgencyService.dateKey(now);
    final active = doctors.where((d) => d['active'] != false).toList();

    // ---- who is on leave today
    final leaveByUid = <String, NurseAgencyLeave>{};
    for (final l in NurseAgencyDayDuties.leaves(leaveRequests, today)) {
      if (l.uid.isNotEmpty) leaveByUid[l.uid] = l;
    }
    final leaveDoctorIds = <String>{
      for (final d in active)
        if (CareAgencyService.isOnLeave(d, todayKey) ||
            leaveByUid.containsKey((d['userUid'] ?? '').toString()))
          d['id'].toString()
    };
    bool onLeaveUid(String uid) => uid.isNotEmpty && leaveByUid.containsKey(uid);

    final rows = <NurseAttendanceRow>[];
    final busyIds = <String>{};
    final busyUids = <String>{};

    // ---- locum and manual duties of today (the agency's duty records)
    for (final d in todayDuties) {
      if (d['status'] == 'cancelled') continue;
      final doctorId = (d['doctorId'] ?? '').toString();
      final uid = (d['doctorUserUid'] ?? '').toString();
      var state = CareAgencyService.dutyState(d, now);
      final away = leaveDoctorIds.contains(doctorId) || onLeaveUid(uid);
      // on leave: the duty is covered by someone else
      if (away && (state == 'scheduled' || state == 'late')) continue;
      final lateBy = CareAgencyService.lateMinutes(d, now);
      final type = (d['type'] ?? '').toString();
      final kind = type == 'permanent' ? 'Permanent' : 'Locum';
      busyIds.add(doctorId);
      if (uid.isNotEmpty) busyUids.add(uid);
      rows.add(NurseAttendanceRow(
        state: state,
        name: (d['doctorName'] ?? 'Doctor').toString(),
        doctorId: doctorId,
        uid: uid,
        hospital: (d['hospitalName'] ?? '').toString(),
        jobType: _job(kind, (d['dutyType'] ?? d['unit'] ?? '').toString()),
        start: CareAgencyService.asTime(d['shiftStart']),
        end: CareAgencyService.asTime(d['shiftEnd']),
        checkIn: CareAgencyService.asTime(d['checkInAt']),
        lateBy: lateBy,
        pay: toNum(d['hospitalRate'])?.round() ?? 0,
        duty: d,
      ));
    }

    // ---- full-time teams: today's slots, and last night's if it is still on
    final fullTimeUids = <String>{};
    for (final t in teams) {
      if (t['status'] != 'active') continue;
      for (final m in NurseDutyService.rosterOf(t).members) {
        if (m.isNotEmpty) fullTimeUids.add(m);
      }
    }
    void addTeam(Iterable<NurseAgencyDuty> duties, DateTime day, {bool onlyNight = false}) {
      for (final f in duties) {
        if (onlyNight && f.part != 'night') continue;
        if (onLeaveUid(f.uid)) continue;
        final w = _window(day, f.part);
        if (onlyNight && !at.isBefore(w.end)) continue; // night is over
        final state = at.isBefore(w.start)
            ? 'scheduled'
            : (at.isBefore(w.end) ? 'on_duty' : 'completed');
        busyUids.add(f.uid);
        rows.add(NurseAttendanceRow(
          state: state,
          name: f.name,
          uid: f.uid,
          hospital: f.hospital,
          jobType: _job('Full-time', f.dutyType),
          start: w.start,
          end: w.end,
        ));
      }
    }

    addTeam(NurseAgencyDayDuties.fullTime(teams, today), today);
    final yesterday = today.subtract(const Duration(days: 1));
    addTeam(NurseAgencyDayDuties.fullTime(teams, yesterday), yesterday,
        onlyNight: true);

    // ---- on leave = absent
    final absentUids = <String>{};
    for (final d in active) {
      final id = d['id'].toString();
      if (!leaveDoctorIds.contains(id)) continue;
      final uid = (d['userUid'] ?? '').toString();
      final l = leaveByUid[uid];
      if (uid.isNotEmpty) absentUids.add(uid);
      rows.add(NurseAttendanceRow(
        state: 'absent',
        name: (d['name'] ?? 'Doctor').toString(),
        doctorId: id,
        uid: uid,
        hospital: l?.hospital ?? '',
        jobType: 'On leave',
        start: l?.start,
        end: l?.end,
      ));
    }
    // leave of a nurse who is not on the agency's roster list
    for (final e in leaveByUid.entries) {
      if (absentUids.contains(e.key)) continue;
      rows.add(NurseAttendanceRow(
        state: 'absent',
        name: e.value.name,
        uid: e.key,
        hospital: e.value.hospital,
        jobType: 'On leave',
        start: e.value.start,
        end: e.value.end,
      ));
    }
    final onLeaveCount = rows.where((r) => r.jobType == 'On leave').length;

    // ---- no job today
    for (final d in active) {
      final id = d['id'].toString();
      final uid = (d['userUid'] ?? '').toString();
      if (leaveDoctorIds.contains(id)) continue;
      if (busyIds.contains(id) || (uid.isNotEmpty && busyUids.contains(uid))) {
        continue;
      }
      if (d['placementType'] == 'permanent') continue;
      rows.add(NurseAttendanceRow(
        state: 'no_job',
        name: (d['name'] ?? 'Doctor').toString(),
        doctorId: id,
        uid: uid,
        jobType: 'Available',
      ));
    }

    // problems first, then on duty, scheduled, completed, no job
    int rank(NurseAttendanceRow r) => switch (r.state) {
          'absent' => 0,
          'late' => 1,
          'on_duty' => r.lateBy > 0 ? 1 : 2,
          'scheduled' => 3,
          'completed' => 4,
          _ => 5,
        };
    rows.sort((a, b) {
      final c = rank(a).compareTo(rank(b));
      if (c != 0) return c;
      final sa = a.start, sb = b.start;
      if (sa != null && sb != null) {
        return IstClock.toInstant(sa).compareTo(IstClock.toInstant(sb));
      }
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });

    return NurseAgencyAttendance(
      rows: rows,
      onDuty: rows.where((r) => r.state == 'on_duty').length,
      late: rows.where((r) => r.state == 'late' || (r.state == 'on_duty' && r.lateBy > 0)).length,
      absent: rows.where((r) => r.state == 'absent').length,
      completed: rows.where((r) => r.state == 'completed').length,
      noJob: rows.where((r) => r.state == 'no_job').length,
      onLeave: onLeaveCount,
      fullTimePlaced: fullTimeUids.length,
    );
  }
}
