import 'dart:async';
import '../../../utils/ist_clock.dart';
import '../../../utils/safe_cast.dart';
import 'package:flutter/material.dart';

import '../../../models/care_duty_roster.dart';
import '../../../services/nurse_duty_service.dart';
import '../../../services/nurse_staffing_service.dart';
import '../../../services/care_agency_service.dart';
import '../../../theme/app_theme.dart';
import '../../../utils/error_messages.dart';
import '../../../utils/responsive.dart';
import '../../../utils/stream_cache.dart';
import '../../../constants/app_colors.dart';

typedef _Cp = NurseStaffingService;

/// Nurse requests that hospitals posted. This is the only kind of
/// request a partner agency sees: a patient's home-care booking never shows
/// here. The agency assigns one of its own nurses to a request.
class NurseHospitalRequestsScreen extends StatefulWidget {
  final Map<String, dynamic> agency;
  const NurseHospitalRequestsScreen({super.key, required this.agency});

  @override
  State<NurseHospitalRequestsScreen> createState() => _HospitalRequestsScreenState();
}

class _HospitalRequestsScreenState extends State<NurseHospitalRequestsScreen> {
  final StreamCache _streams = StreamCache();
  String _filter = 'team'; // team | open | mine

  // our members (uids) and the full-time teams they were placed in
  Set<String> _members = {};
  List<Map<String, dynamic>> _placedTeams = [];
  StreamSubscription<List<Map<String, dynamic>>>? _memberSub, _teamSub;

  @override
  void initState() {
    super.initState();
    _memberSub = CareAgencyService.doctorsStream(_agencyId).listen((list) {
      if (!mounted) return;
      setState(() => _members = {
            for (final d in list)
              if (d['active'] != false &&
                  (d['userUid'] ?? '').toString().isNotEmpty)
                d['userUid'].toString()
          });
    }, onError: (_) {});
    _teamSub = _Cp.hospitalTeamRequestsStream().listen((list) {
      if (!mounted) return;
      setState(() => _placedTeams = list);
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _memberSub?.cancel();
    _teamSub?.cancel();
    super.dispose();
  }

  /// A request one of ours took (tagged with us, or claimed by a member).
  bool _isOurs(Map<String, dynamic> r) =>
      (r['claimedAgencyId'] ?? '').toString() == _agencyId ||
      (_members.contains((r['claimedBy'] ?? '').toString()) &&
          const {'claimed', 'pending_agency', 'on_duty', 'completed', 'absent'}
              .contains(r['status']));

  /// Full-time teams our members were placed in.
  List<Map<String, dynamic>> get _ourTeams => [
        for (final t in _placedTeams)
          if (_Cp.listOf(t['allocatedUids']).any(_members.contains)) t
      ];

  Widget _ourTeamCard(Map<String, dynamic> t) {
    final ours = [
      for (var i = 0; i < _Cp.listOf(t['allocatedUids']).length; i++)
        if (_members.contains(_Cp.listOf(t['allocatedUids'])[i]) &&
            i < _Cp.listOf(t['allocatedNames']).length)
          _Cp.listOf(t['allocatedNames'])[i]
    ];
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text((t['hospitalName'] ?? 'Hospital').toString(),
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: AppColors.successDark.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Text('PLACED',
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: AppColors.successDark)),
          ),
        ]),
        const SizedBox(height: 4),
        Text(
            [
              t['rotation'] == true
                  ? ((t['fixedShift'] ?? '').toString().isEmpty
                      ? 'Full-time team · weekly rotation'
                      : 'Full-time · ${t['fixedShift']} shift')
                  : 'Team shift',
              if ((t['anchor'] ?? t['date'] ?? '').toString().isNotEmpty)
                'from ${t['anchor'] ?? t['date']}',
              if ((t['area'] ?? '').toString().isNotEmpty) t['area'].toString(),
            ].join(' · '),
            style: const TextStyle(fontSize: 12.5, color: AppColors.muted)),
        if (ours.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text('Ours: ${ours.join(', ')}',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        ],
      ]),
    );
  }

  String get _agencyId => (widget.agency['id'] ?? widget.agency['uid'] ?? '').toString();

  /// Open requests in the agency's areas (no areas = any) and the requests
  /// this agency already took.
  List<Map<String, dynamic>> _visible(List<Map<String, dynamic>> all) {
    final now = IstClock.now();
    return [
      for (final r in all)
        if (r['postedBy'] == 'hospital' &&
            (_filter == 'approval'
                ? (r['status'] == 'pending_agency' &&
                    (r['pendingAgencyId'] ?? '').toString() == _agencyId)
                : _filter == 'open'
                ? (r['status'] == 'open' &&
                    (_Cp.shiftStart(r)?.isAfter(now) ?? false))
                : _isOurs(r)))
          r
    ];
  }

  void _snack(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: error ? AppColors.danger : AppColors.successDark,
    ));
  }

  Future<void> _decide(Map<String, dynamic> request,
      {required bool approve}) async {
    try {
      if (approve) {
        await _Cp.approveRequest(request, _agencyId);
        _snack('Approved. ${request['claimedByName']} is allocated to the hospital.');
      } else {
        await _Cp.declineRequest(request, _agencyId);
        _snack('Declined. The request is open for other nurses again.');
      }
    } catch (e) {
      _snack(ErrorMessages.of(e, action: approve ? 'approve the request' : 'decline the request'),
          error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ResponsiveCenter(
      child: Scaffold(
        backgroundColor: AppTheme.bgLight,
        appBar: AppBar(title: const Text('Hospital requests')),
        body: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Wrap(spacing: 8, children: [
              ChoiceChip(
                label: const Text('Team requests'),
                selected: _filter == 'team',
                onSelected: (_) => setState(() => _filter = 'team'),
              ),
              ChoiceChip(
                label: const Text('Open requests'),
                selected: _filter == 'open',
                onSelected: (_) => setState(() => _filter = 'open'),
              ),
              ChoiceChip(
                label: const Text('Taken by us'),
                selected: _filter == 'mine',
                onSelected: (_) => setState(() => _filter = 'mine'),
              ),
            ]),
          ),
          Expanded(
            child: _filter == 'team'
                ? _teamList()
                : StreamBuilder<List<Map<String, dynamic>>>(
              stream: _streams.get('requests', _Cp.hospitalRequestsStream),
              builder: (context, snap) {
                if (snap.hasError) {
                  return LoadErrorView(error: snap.error, what: 'hospital requests');
                }
                if (!snap.hasData) {
                  return const Center(
                      child: CircularProgressIndicator(color: AppTheme.primaryTeal));
                }
                final list = _visible(snap.data!);
                final teams =
                    _filter == 'mine' ? _ourTeams : const <Map<String, dynamic>>[];
                if (list.isEmpty && teams.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        _filter == 'approval'
                            ? 'No requests are waiting for your approval.'
                            : _filter == 'open'
                                ? 'No open nurse requests from hospitals right now.'
                                : 'You have not taken any hospital request yet.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: AppTheme.textMuted),
                      ),
                    ),
                  );
                }
                return ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    for (final t in teams) ...[
                      _ourTeamCard(t),
                      const SizedBox(height: 10),
                    ],
                    for (final r in list) ...[
                      _card(r),
                      const SizedBox(height: 10),
                    ],
                  ],
                );
              },
            ),
          ),
        ]),
      ),
    );
  }

  /// Hospitals' team requests: the agency's own doctors who accepted are
  /// shown here and the agency picks who goes.
  Widget _teamList() => StreamBuilder<List<Map<String, dynamic>>>(
        stream: _streams.get('teams', _Cp.hospitalTeamRequestsStream),
        builder: (context, snap) {
          if (snap.hasError) {
            return LoadErrorView(error: snap.error, what: 'team requests');
          }
          if (!snap.hasData) {
            return const Center(
                child: CircularProgressIndicator(color: AppTheme.primaryTeal));
          }
                final now = IstClock.now();
          final list = [
            for (final r in snap.data!)
              if (r['status'] == 'open' &&
                  (_Cp.shiftStart(r)?.isAfter(now) ?? false))
                r
          ];
          if (list.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('No team requests from hospitals right now.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppTheme.textMuted)),
              ),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: list.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (_, i) => _TeamCard(
              key: ValueKey(list[i]['id']),
              request: list[i],
              agencyId: _agencyId,
              agencyName: (widget.agency['name'] ?? '').toString(),
              onDone: _snack,
            ),
          );
        },
      );

  Widget _card(Map<String, dynamic> r) {
    final taken = r['status'] == 'claimed' || r['status'] == 'on_duty';
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
            color: r['urgent'] == true ? AppColors.danger : AppColors.line),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text((r['hospitalName'] ?? 'Hospital').toString(),
                style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                    color: AppTheme.darkNavy)),
          ),
          if (r['urgent'] == true)
            const Text('URGENT',
                style: TextStyle(
                    color: AppColors.danger,
                    fontWeight: FontWeight.bold,
                    fontSize: 12)),
        ]),
        const SizedBox(height: 4),
        Text(
          '${_Cp.dayLabel(r, IstClock.now())} · ${_Cp.timeRange(r)}'
          '${(r['area'] ?? '').toString().isEmpty ? '' : ' · ${r['area']}'}',
          style: const TextStyle(fontSize: 12.5, color: AppTheme.textMuted),
        ),
        const SizedBox(height: 4),
        Text('Pay ₹${toNum(r['pay'])?.round() ?? 0}',
            style: const TextStyle(fontWeight: FontWeight.w600)),
        if (taken && (r['claimedByName'] ?? '').toString().isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('Assigned to ${r['claimedByName']}',
                style: TextStyle(color: AppColors.successDark, fontSize: 12.5)),
          ),
        if (r['status'] == 'pending_agency') ...[
          const SizedBox(height: 6),
          Text(
              '${r['claimedByName'] ?? 'Your nurse'} accepted this request. '
              'Approve to allocate the nurse to the hospital.',
              style: TextStyle(color: AppColors.orange, fontSize: 12.5)),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => _decide(r, approve: false),
                child: const Text('Decline'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: ElevatedButton(
                onPressed: () => _decide(r, approve: true),
                child: const Text('Approve'),
              ),
            ),
          ]),
        ],
      ]),
    );
  }
}

/// One team request: the agency's doctors who accepted, tick the ones to send.
class _TeamCard extends StatefulWidget {
  final Map<String, dynamic> request;
  final String agencyId;
  final String agencyName;
  final void Function(String msg, {bool error}) onDone;
  const _TeamCard(
      {super.key,
      required this.request,
      required this.agencyId,
      required this.agencyName,
      required this.onDone});

  @override
  State<_TeamCard> createState() => _TeamCardState();
}

class _TeamCardState extends State<_TeamCard> {
  /// A full-time team: the best 10 applicants (any nurse), and the
  /// agency picks who works the Morning, Evening and Night shift.
  Widget _rotationCard() {
    final r = widget.request;
    final top = _Cp.shortlist(r);
    final applied = _Cp.listOf(r['applicantUids']).length;
    final fixed = NurseDutyService.fixedShiftOf(r);
    final need = fixed == null ? 3 : 1;
    final shifts = fixed == null ? NurseDutyService.teamShifts : [fixed];
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text((r['hospitalName'] ?? 'Hospital').toString(),
            style: const TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 15,
                color: AppTheme.darkNavy)),
        const SizedBox(height: 4),
        Text(
          '${_Cp.teamKindLabel(r)} from ${r['anchor']}'
          '${(r['area'] ?? '').toString().isEmpty ? '' : ' · ${r['area']}'}',
          style: const TextStyle(fontSize: 12.5, color: AppTheme.textMuted),
        ),
        Text('₹${toNum(r['pay'])?.round() ?? 0} per month for each nurse',
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5)),
        const SizedBox(height: 10),
        if (top.length < need)
          Text(
              applied == 0
                  ? 'No nurse has applied yet.'
                  : 'Only $applied applied so far. You need at least $need to place the ${fixed == null ? 'team' : 'nurse'}.',
              style: const TextStyle(color: AppTheme.textMuted, fontSize: 12.5))
        else ...[
          Text(
              '$applied applied. Choose $need of the best ${top.length} (most experience first). The 3 you pick are told they are selected; the others see "Not selected" in their Applied tab:',
              style: const TextStyle(fontSize: 12.5)),
          const SizedBox(height: 6),
          for (final a in top)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                  '• ${a.data['name'] ?? ''}'
                  ' · ${a.data['experienceYears'] ?? 0} yrs'
                  '${(a.data['agencyName'] ?? '').toString().isEmpty ? ' · freelancer' : ''}'
                  '${(a.data['currentHospital'] ?? '').toString().isEmpty ? '' : ' · moving from ${a.data['currentHospital']}'}',
                  style: const TextStyle(fontSize: 12.5)),
            ),
          const SizedBox(height: 10),
          Text(fixed == null ? 'Who works which shift?' : 'Who takes the ${fixed.label} shift?',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
          Text(
              fixed == null
                  ? 'The rotation then moves each of them to the next shift every week.'
                  : 'They work the ${fixed.label} shift every day.',
              style: TextStyle(fontSize: 11.5, color: AppTheme.textMuted)),
          const SizedBox(height: 6),
          for (final shift in shifts)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: DropdownButtonFormField<String>(
                value: top.any((a) => a.uid == _byShift[shift]) ? _byShift[shift] : null,
                isExpanded: true,
                decoration: InputDecoration(
                    labelText: '${shift.label} (${_shiftHours(shift)})'),
                items: [
                  for (final a in top)
                    DropdownMenuItem(
                      value: a.uid,
                      // a physician can only take one shift
                      enabled: _byShift[shift] == a.uid ||
                          !_byShift.values.contains(a.uid),
                      child: Text((a.data['name'] ?? '').toString(),
                          overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: _busy
                    ? null
                    : (v) => setState(() {
                          if (v == null) {
                            _byShift.remove(shift);
                          } else {
                            _byShift[shift] = v;
                          }
                        }),
              ),
            ),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _busy || _byShift.length != need ? null : _assign,
              icon: const Icon(Icons.groups_rounded, size: 18),
              label: Text(_busy
                  ? 'Placing…'
                  : fixed == null
                            ? 'Place the full-time team (${_byShift.length} of 3)'
                            : 'Place the nurse (${_byShift.length} of 1)'),
            ),
          ),
        ],
      ]),
    );
  }

  static String _shiftHours(DutyShift s) => switch (s) {
        DutyShift.morning => '8 am – 3 pm',
        DutyShift.evening => '3 pm – 10 pm',
        DutyShift.night => '10 pm – 8 am',
      };

  final List<String> _picked = []; // an old team of N: who goes
  // a full-time team: who works the Morning, Evening and Night shift first
  final Map<DutyShift, String> _byShift = {};
  bool _busy = false;

  bool get _rotation => widget.request['rotation'] == true;

  Future<void> _assign() async {
    setState(() => _busy = true);
    try {
      if (_rotation) {
        await NurseDutyService.createTeam(
          request: widget.request,
          agencyId: widget.agencyId,
          agencyName: widget.agencyName,
          byShift: Map.of(_byShift),
        );
        _byShift.clear();
        widget.onDone(
            'Full-time team placed. They see the duty roster now, and the hospital is told.');
        return;
      }
      final failed = await _Cp.allocateTeam(
          widget.request, widget.agencyId, _picked.toList());
      _picked.clear();
      widget.onDone(
          failed.isEmpty
              ? 'Sent to the hospital. They are now duties in your Control Room.'
              : 'Some could not be allocated: ${failed.join('; ')}',
          error: failed.isNotEmpty);
    } catch (e) {
      widget.onDone(ErrorMessages.of(e, action: 'assign the team'), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_rotation) return _rotationCard();
    final r = widget.request;
    final size = _Cp.teamSizeOf(r);
    final allocated = _Cp.listOf(r['allocatedUids']);
    final remaining = size - allocated.length;
    final applicants = (r['applicants'] as Map?) ?? const {};
    final mine = [
      for (final e in applicants.entries)
        if (e.value is Map &&
            e.value['agencyId'] == widget.agencyId &&
            !allocated.contains(e.key))
          (uid: e.key.toString(), data: Map<String, dynamic>.from(e.value as Map))
    ];
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text((r['hospitalName'] ?? 'Hospital').toString(),
            style: const TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 15,
                color: AppTheme.darkNavy)),
        const SizedBox(height: 4),
        Text(
          _rotation
              ? '${_Cp.teamKindLabel(r)} from ${r['anchor']}'
                  '${(r['area'] ?? '').toString().isEmpty ? '' : ' · ${r['area']}'}'
              : 'Team of $size · ${_Cp.dayLabel(r, IstClock.now())} · ${_Cp.timeRange(r)}'
                  '${(r['area'] ?? '').toString().isEmpty ? '' : ' · ${r['area']}'}',
          style: const TextStyle(fontSize: 12.5, color: AppTheme.textMuted),
        ),
        Text('₹${toNum(r['pay'])?.round() ?? 0} per ${_rotation ? 'duty' : 'nurse'} · $remaining still needed',
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5)),
        const SizedBox(height: 8),
        if (mine.isEmpty)
          const Text('None of your nurses has accepted yet.',
              style: TextStyle(color: AppTheme.textMuted, fontSize: 12.5))
        else ...[
          Text(
              _rotation
                  ? '${mine.length} of your nurses accepted. Tick exactly 3 for the full-time team, in the order A, B, C:'
                  : '${mine.length} of your nurses accepted. Pick up to $remaining:',
              style: const TextStyle(fontSize: 12.5)),
          for (final m in mine)
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: _picked.contains(m.uid),
              secondary: _picked.contains(m.uid) && _rotation
                  ? CircleAvatar(
                      radius: 13,
                      child: Text(CareDutyRoster.letters[_picked.indexOf(m.uid)]))
                  : null,
              title: Text((m.data['name'] ?? '').toString()),
              subtitle: Text([
                (m.data['qualification'] ?? '').toString(),
                if ((m.data['currentHospital'] ?? '').toString().isNotEmpty)
                  'moving from ${m.data['currentHospital']}',
              ].where((x) => x.isNotEmpty).join(' · ')),
              onChanged: _busy
                  ? null
                  : (v) => setState(() {
                        if (v == true) {
                          if (_picked.length < remaining && !_picked.contains(m.uid)) {
                            _picked.add(m.uid);
                          }
                        } else {
                          _picked.remove(m.uid);
                        }
                      }),
            ),
          const SizedBox(height: 6),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _busy ||
                      _picked.isEmpty ||
                      (_rotation && _picked.length != 3)
                  ? null
                  : _assign,
              icon: const Icon(Icons.groups_rounded, size: 18),
              label: Text(_busy
                  ? 'Assigning…'
                  : _rotation
                      ? 'Place the full-time team (${_picked.length} of 3)'
                      : 'Assign ${_picked.length} to the hospital'),
            ),
          ),
        ],
      ]),
    );
  }
}
