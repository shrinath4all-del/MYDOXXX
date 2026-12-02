import 'dart:async';
import '../../../utils/safe_cast.dart';

import 'package:flutter/material.dart';

import '../../../services/nurse_agency_attendance.dart';
import '../../../services/auth_service.dart';
import '../../../services/care_agency_service.dart';
import '../../../services/agency_join_service.dart';
import '../../../services/nurse_duty_service.dart';
import '../../../theme/app_theme.dart';
import '../../../utils/error_messages.dart';
import '../../../utils/stream_cache.dart';
import '../../auth/login_screen.dart';
import 'nurse_bookings_calendar_screen.dart';
import 'nurse_agency_duties_screen.dart';
import '../care/earnings_screen.dart';
import 'nurse_hospital_requests_screen.dart';
import '../control_room_widgets.dart';
import 'nurse_forms.dart';
import 'nurse_doctors_on_leave_screen.dart';
import 'nurse_leave_requests_screen.dart';
import '../../../constants/app_colors.dart';
import '../../../widgets/notification_bell.dart';
import '../agency_join_requests_screen.dart';

export '../control_room_widgets.dart' show formatInr;
import '../../../utils/ist_clock.dart';
import '../agency_staff_invite_screen.dart';
import '../../../services/agency_invite_service.dart';

/// Nurse Console (agency): doctor pool, today's attendance,
/// money and the duty list (handover v1, section 3).
class NurseAgencyControlRoomScreen extends StatefulWidget {
  final String agencyId;
  const NurseAgencyControlRoomScreen({super.key, required this.agencyId});

  @override
  State<NurseAgencyControlRoomScreen> createState() =>
      _AgencyControlRoomScreenState();
}

class _AgencyControlRoomScreenState extends State<NurseAgencyControlRoomScreen> {
  final StreamCache _streams = StreamCache();
  Timer? _tick;
  String _period = 'today';
  String _filter = 'all';
  // waiting for the agency: leave requests and join requests
  int _pendingLeave = 0;
  int _pendingJoins = 0;
  List<Map<String, dynamic>> _leaveRequests = const [];
  List<Map<String, dynamic>> _teams = const [];
  StreamSubscription<List<Map<String, dynamic>>>? _leaveSub, _joinSub, _teamSub;

  @override
  void initState() {
    super.initState();
    _leaveSub = NurseDutyService.leaveRequestsOfAgency(widget.agencyId).listen((l) {
      if (mounted) {
        setState(() {
          _leaveRequests = l;
          _pendingLeave =
              l.where((r) => r['status'] == 'awaiting_agency').length;
        });
      }
    }, onError: (_) {});
    _teamSub = NurseDutyService.teamsOfAgency(widget.agencyId).listen((l) {
      if (mounted) setState(() => _teams = l);
    }, onError: (_) {});
    _joinSub = AgencyJoinService.pendingStream(widget.agencyId).listen((l) {
      if (mounted) setState(() => _pendingJoins = l.length);
    }, onError: (_) {});
    // Late / absent depend on the clock: refresh every minute
    _tick = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _leaveSub?.cancel();
    _joinSub?.cancel();
    _teamSub?.cancel();
    super.dispose();
  }

  Future<void> _logout() async {
    await AuthService().signOut();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (route) => false,
    );
  }

  void _open(Widget screen) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));

  void _snack(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: error ? AppColors.danger : ControlRoomColors.green,
    ));
  }


  Future<void> _dutyActions(
      Map<String, dynamic> agency, Map<String, dynamic> d, String state) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text((d['doctorName'] ?? '').toString(),
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text((d['hospitalName'] ?? '').toString()),
            ),
            if (state == 'scheduled' || state == 'late')
              ListTile(
                leading: const Icon(Icons.person_off_outlined,
                    color: ControlRoomColors.red),
                title: const Text('Mark absent'),
                onTap: () => Navigator.pop(ctx, 'absent'),
              ),
            if (state == 'absent' || state == 'late')
              ListTile(
                leading: const Icon(Icons.swap_horiz_rounded),
                title: const Text('Reassign to a "No job" nurse'),
                onTap: () => Navigator.pop(ctx, 'reassign'),
              ),
            if (state == 'scheduled' || state == 'late')
              ListTile(
                leading: const Icon(Icons.cancel_outlined),
                title: const Text('Cancel duty'),
                onTap: () => Navigator.pop(ctx, 'cancelled'),
              ),
            if (state == 'on_duty' || state == 'completed')
              const ListTile(
                leading: Icon(Icons.info_outline),
                title:
                    Text('The nurse checks in and out from the nurse app.'),
              ),
          ],
        ),
      ),
    );
    if (action == null) return;
    try {
      if (action == 'reassign') {
        if (state == 'late') {
          await CareAgencyService.setDutyStatus(d['id'], 'absent');
        }
        _open(NurseDutyFormScreen(agency: agency, copyFrom: d));
        return;
      }
      await CareAgencyService.setDutyStatus(d['id'], action);
      _snack(action == 'absent' ? 'Marked absent.' : 'Duty cancelled.');
    } catch (e) {
      _snack(ErrorMessages.of(e, action: 'update the duty'), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = IstClock.now();
    final range = CareAgencyService.periodRange(_period, now);

    return StreamBuilder<Map<String, dynamic>>(
      stream: _streams.get(
          'agency', () => CareAgencyService.agencyStream(widget.agencyId)),
      builder: (context, agencySnap) {
        final agency = agencySnap.data ?? {'id': widget.agencyId};
        return Scaffold(
          backgroundColor: ControlRoomColors.page,
          appBar: AppBar(
            title: const Text('Nurse Console'),
            actions: [
              NotificationBell(
                uid: widget.agencyId,
                collection: 'agencies',
                forPatient: false,
                iconColor: AppColors.ink,
                onOpenItem: () {},
              ),
              IconButton(
                tooltip: 'Settings',
                icon: const Icon(Icons.settings_outlined),
                onPressed: () => showNurseAgencySettingsDialog(context, agency),
              ),
              IconButton(
                tooltip: 'Log out',
                icon: const Icon(Icons.logout_rounded),
                onPressed: _logout,
              ),
            ],
          ),
          body: StreamBuilder<List<Map<String, dynamic>>>(
            stream: _streams.get('nurses',
                () => CareAgencyService.doctorsStream(widget.agencyId)),
            builder: (context, docSnap) =>
                StreamBuilder<List<Map<String, dynamic>>>(
              // the period always includes today, so attendance comes from
              // the same list
              stream: _streams.get(
                  'duties:${range.from}:${range.to}',
                  () => CareAgencyService.dutiesStream(
                      widget.agencyId, range.from, range.to)
                      // cancelled duties are not shown
                      .map((l) => [
                        for (final d in l)
                          if (d['status'] != 'cancelled') d
                      ])),
              builder: (context, dutySnap) {
                final error = docSnap.error ?? dutySnap.error;
                if (error != null) {
                  return LoadErrorView(error: error, what: 'the control room');
                }
                if (!docSnap.hasData || !dutySnap.hasData) {
                  return const Center(
                      child: CircularProgressIndicator(
                          color: AppTheme.primaryTeal));
                }
                final todayKey = CareAgencyService.dateKey(now);
                // 4 h without check-in: absent
                CareAgencyService.autoMarkAbsent(
                    dutySnap.data!.where((d) => d['date'] == todayKey).toList(),
                    now);
                return NurseControlRoomView(
                  agency: agency,
                  doctors: docSnap.data!,
                  duties: dutySnap.data!,
                  now: now,
                  period: _period,
                  filter: _filter,
                  onPeriod: (p) => setState(() => _period = p),
                  onFilter: (f) => setState(() => _filter = f),
                  onDoctors: () => _open(NurseAgencyDoctorsScreen(agency: agency)),
                  onInvite: () => _open(AgencyStaffInviteScreen(
                      agencyId: widget.agencyId, role: InviteRole.nurse)),
                  onHospitals: () =>
                      _open(NurseAgencyHospitalsScreen(agency: agency)),
                  onPayouts: () => _open(NurseAgencyPayoutsScreen(agency: agency)),
                  teams: _teams,
                  leaveRequests: _leaveRequests,
                  pendingLeave: _pendingLeave,
                  pendingJoins: _pendingJoins,
                  onJoinRequests: () => _open(
                      AgencyJoinRequestsScreen(agencyId: widget.agencyId)),
                  onBookings: () => _open(
                      NurseAgencyBookingsScreen(agencyId: widget.agencyId)),
                  onDuties: () => _open(
                      NurseAgencyDutiesScreen(agencyId: widget.agencyId)),
                  onLeave: () => _open(
                      NurseDoctorsOnLeaveScreen(agencyId: widget.agencyId)),
                  onLeaveRequests: () => _open(
                      NurseLeaveRequestsScreen(approverId: widget.agencyId)),
                  onEarnings: () => _open(
                      AgencyEarningsScreen(agencyId: widget.agencyId)),
                  onRequests: () => _open(NurseHospitalRequestsScreen(
                      agency: {...agency, 'id': widget.agencyId})),
                  onDuty: (d, state) => _dutyActions(agency, d, state),
                );
              },
            ),
          ),
        );
      },
    );
  }
}

/// The Control Room contents for given data (no Firestore; used by the
/// screen and by layout tests).
class NurseControlRoomView extends StatelessWidget {
  final Map<String, dynamic> agency;
  final List<Map<String, dynamic>> doctors;
  final List<Map<String, dynamic>> duties; // duties of the period
  final DateTime now;
  final String period;
  final String filter;
  final ValueChanged<String> onPeriod;
  final ValueChanged<String> onFilter;
  final VoidCallback onDoctors;
  final VoidCallback? onInvite;
  final VoidCallback onHospitals;
  final VoidCallback onPayouts;
  final VoidCallback? onShiftBoard;

  /// The agency's active full-time teams and the leave requests that went to
  /// it: who is placed and who is on leave today.
  final List<Map<String, dynamic>> teams;
  final List<Map<String, dynamic>> leaveRequests;
  final VoidCallback? onRequests;
  final VoidCallback? onDuties;
  final VoidCallback? onLeave;
  final VoidCallback? onLeaveRequests;
  final VoidCallback? onEarnings;

  /// Bookings & Calendar: every duty by month.
  final VoidCallback? onBookings;

  /// Freelancers asking to join the agency (approve / reject).
  final VoidCallback? onJoinRequests;

  /// How many leave / join requests wait for the agency (shown on the links).
  final int pendingLeave;
  final int pendingJoins;

  final void Function(Map<String, dynamic> duty, String state) onDuty;

  const NurseControlRoomView({
    super.key,
    required this.agency,
    required this.doctors,
    required this.duties,
    required this.now,
    required this.period,
    required this.filter,
    required this.onPeriod,
    required this.onFilter,
    required this.onDoctors,
    this.onInvite,
    required this.onHospitals,
    required this.onPayouts,
    this.onShiftBoard,
    this.teams = const [],
    this.leaveRequests = const [],
    this.onRequests,
    this.onDuties,
    this.onLeave,
    this.onLeaveRequests,
    this.onEarnings,
    this.onBookings,
    this.onJoinRequests,
    this.pendingLeave = 0,
    this.pendingJoins = 0,
    required this.onDuty,
  });

  @override
  Widget build(BuildContext context) {
    final s = CareAgencyService.summarize(
        doctors: doctors, periodDuties: duties, now: now);
    final todayKey = CareAgencyService.dateKey(now);
    final todayDuties = duties.where((d) => d['date'] == todayKey).toList();
    final att = NurseAgencyAttendance.build(
        doctors: doctors,
        todayDuties: todayDuties,
        teams: teams,
        leaveRequests: leaveRequests,
        now: now);
    final p = periodLabels[period]!.toUpperCase();
    final doctorPct = toNum(agency['splitDoctorPct']) ?? 80;
    final agencyPct = toNum(agency['splitAgencyPct']) ?? 15;
    final appPct = toNum(agency['splitAppPct']) ?? 5;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
      children: [
        MaxWidth(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ControlRoomHeader(
                title: 'Nurse Console',
                brand: 'MyDox × Partner',
                subtitle: 'Partner: ${agency['name'] ?? '—'} · '
                    '${s.totalDoctors} nurses · '
                    'Today, ${longDate(now)}',
                period: period,
                onPeriod: onPeriod,
              ),
              const SizedBox(height: 10),
              QuickLinks(links: [
                if (onJoinRequests != null)
                  (Icons.person_add_alt_1_rounded,
                      pendingJoins > 0 ? 'Join requests ($pendingJoins)' : 'Join requests',
                      onJoinRequests!),
                (Icons.groups_rounded, 'Nurses', onDoctors),
                if (onInvite != null)
                  (Icons.person_add_alt_1_rounded, 'Invite staff', onInvite!),
                if (onBookings != null)
                  (Icons.calendar_month_rounded, 'Bookings & Calendar', onBookings!),
                (Icons.payments_outlined, 'Payouts', onPayouts),
                if (onEarnings != null)
                  (Icons.currency_rupee_rounded, 'Earnings', onEarnings!),
                if (onDuties != null)
                  (
                    Icons.assignment_ind_outlined,
                    'Nurses duties',
                    onDuties!
                  ),
                if (onLeaveRequests != null)
                  (Icons.pending_actions_rounded,
                      pendingLeave > 0 ? 'Leave requests ($pendingLeave)' : 'Leave requests',
                      onLeaveRequests!),
                if (onLeave != null)
                  (Icons.event_busy_rounded,
                      att.onLeave > 0
                          ? 'Nurses on leave (${att.onLeave} today)'
                          : 'Nurses on leave',
                      onLeave!),
                if (onRequests != null)
                  (
                    Icons.local_hospital_rounded,
                    'Hospital requests',
                    onRequests!
                  ),
              ]),
              const SectionTitle('1 · NURSE POOL'),
              StatGrid(cards: [
                StatCard(
                    label: 'TOTAL NURSES',
                    value: '${s.totalDoctors}',
                    color: ControlRoomColors.ink),
                StatCard(
                    label: 'PERMANENT / FULL-TIME PLACED',
                    value: '${att.fullTimePlaced + s.permanentPlaced}',
                    color: ControlRoomColors.indigo,
                    hint: 'Working at hospitals via partner'),
                StatCard(
                    label: 'LOCUM SENT $p',
                    value: '${s.locumSent + s.emergencyLocum}',
                    color: ControlRoomColors.blue,
                    hint: 'Ward / ICU / casualty cover'),
              ]),
              const SectionTitle("2 · TODAY'S ATTENDANCE"),
              StatGrid(minCardWidth: 150, cards: [
                StatCard(
                    label: 'ON DUTY NOW',
                    value: '${att.onDuty}',
                    color: ControlRoomColors.green,
                    hint: 'At their hospital now'),
                StatCard(
                    label: 'LATE',
                    value: '${att.late}',
                    color: ControlRoomColors.orange,
                    hint: 'No check-in 45 min after start'),
                StatCard(
                    label: 'ABSENT (ON LEAVE)',
                    value: '${att.absent}',
                    color: ControlRoomColors.red,
                    hint: 'On approved leave today'),
                StatCard(
                    label: 'COMPLETED',
                    value: '${att.completed}',
                    color: ControlRoomColors.green,
                    hint: 'Finished their duty today'),
                StatCard(
                    label: 'NO JOB TODAY',
                    value: '${att.noJob}',
                    color: ControlRoomColors.muted,
                    hint: 'Available, not placed'),
              ]),
              SectionTitle('3 · REVENUE ($p)'),
              StatGrid(cards: [
                StatCard(
                    label: 'BILLED TO HOSPITALS',
                    value: formatInr(s.billed),
                    color: ControlRoomColors.ink,
                    hint: '100%'),
                StatCard(
                    label: 'NURSE PAYOUTS',
                    value: formatInr(s.doctorPayouts),
                    color: ControlRoomColors.green,
                    hint:
                        '$doctorPct% · ${formatInr(s.doctorPaid)} paid · ${formatInr(s.doctorDue)} due'),
                StatCard(
                    label: 'PROFIT',
                    value: formatInr(s.agencyShare),
                    color: ControlRoomColors.indigo,
                    hint: '$agencyPct%'),
                StatCard(
                    label: 'APP SHARE (MYDOX)',
                    value: formatInr(s.appShare),
                    color: ControlRoomColors.teal,
                    hint: '$appPct%'),
              ]),
              const SectionTitle('4 · DUTY LIST (TODAY)'),
              FilterBar(
                filters: const {
                  'all': 'All',
                  'on_duty': 'On duty',
                  'scheduled': 'Scheduled',
                  'completed': 'Completed',
                  'late': 'Late',
                  'absent': 'Absent',
                  'no_job': 'No job',
                },
                selected: filter,
                onSelected: onFilter,
              ),
              const SizedBox(height: 8),
              _dutyList(att),
            ],
          ),
        ),
      ],
    );
  }

  Widget _dutyList(NurseAgencyAttendance att) {
    final rows = <Widget>[];
    for (final r in att.rows) {
      final match = switch (filter) {
        'on_duty' => r.state == 'on_duty',
        'scheduled' => r.state == 'scheduled',
        'completed' => r.state == 'completed',
        'late' => r.state == 'late' || (r.state == 'on_duty' && r.lateBy > 0),
        'absent' => r.state == 'absent',
        'no_job' => r.state == 'no_job',
        _ => true,
      };
      if (match) rows.add(_row(r));
    }
    return ListPanel(
      rows: rows,
      columns: const [
        ('NURSE', 3),
        ('HOSPITAL', 3),
        ('JOB TYPE', 2),
        ('SHIFT', 2),
        ('CHECK-IN', 1),
      ],
      trailingHeading: 'DAY PAY',
      initialRows: 10, // first 10, then "View all"
      emptyText: att.rows.isEmpty
          ? 'No nurses yet. Add nurses, or approve join requests.'
          : 'Nobody for this filter today.',
    );
  }

  Widget _row(NurseAttendanceRow r) {
    final badge = switch (r.state) {
      'absent' => const StatusBadge('Absent · on leave', ControlRoomColors.red),
      'completed' => const StatusBadge('Completed', ControlRoomColors.green),
      'late' => StatusBadge('Late ${r.lateBy}m', ControlRoomColors.orange),
      'on_duty' => StatusBadge(
          r.lateBy > 0 ? 'On duty · late ${r.lateBy}m' : 'On duty',
          r.lateBy > 0 ? ControlRoomColors.orange : ControlRoomColors.green),
      'no_job' => const StatusBadge('No job', ControlRoomColors.muted),
      _ => const StatusBadge('Scheduled', ControlRoomColors.muted),
    };
    final shift = r.start == null
        ? '—'
        : '${hhmm(r.start)}–${hhmm(r.end)}';
    final hospital = r.hospital.isEmpty ? '—' : r.hospital;
    final lines = switch (r.state) {
      'no_job' => ['${r.jobType} · not placed today'],
      'absent' => [
          r.hospital.isEmpty ? 'On leave today' : 'On leave · $hospital'
        ],
      _ => [
          '$hospital · ${r.jobType}',
          'Shift $shift · Check-in ${r.checkIn == null ? '—' : hhmm(r.checkIn)}',
        ],
    };
    final duty = r.duty;
    return ListRow(
      badge: badge,
      title: r.name,
      lines: lines,
      cells: [
        r.name,
        hospital,
        r.jobType,
        shift,
        r.checkIn == null ? '—' : hhmm(r.checkIn),
      ],
      trailing: r.pay > 0
          ? Text(formatInr(r.pay),
              style: const TextStyle(
                  fontWeight: FontWeight.bold, color: ControlRoomColors.ink))
          : null,
      onTap: duty == null ? null : () => onDuty(duty, r.state),
    );
  }
}

