import 'package:flutter_test/flutter_test.dart';
import 'package:mydox/models/care_duty_roster.dart';

void main() {
  final now = DateTime.utc(2026, 11, 27, 6);

  test('48 hours or more ahead needs the agency; less is short notice', () {
    expect(LeaveNotice.isShortNotice(now.add(const Duration(hours: 48)), now),
        isFalse);
    expect(LeaveNotice.isShortNotice(now.add(const Duration(hours: 72)), now),
        isFalse);
    expect(
        LeaveNotice.isShortNotice(
            now.add(const Duration(hours: 47, minutes: 59)), now),
        isTrue);
  });

  test('short notice is approved an hour after asking, or 2 h before duty',
      () {
    expect(LeaveNotice.autoApproveAt(now.add(const Duration(hours: 20)), now),
        now.add(const Duration(hours: 1)));
    expect(
        LeaveNotice.autoApproveAt(
            now.add(const Duration(hours: 2, minutes: 30)), now),
        now.add(const Duration(minutes: 30)));
    // the duty is close: approved straight away
    expect(LeaveNotice.autoApproveAt(now.add(const Duration(hours: 1)), now),
        now);
  });

  test('the decline window closes at the auto-approval time', () {
    final r = {
      'leaveMode': LeaveNotice.declineOnlyMode,
      'autoApproveAt': now.add(const Duration(hours: 1)).toIso8601String(),
    };
    expect(LeaveNotice.declineOnly(r), isTrue);
    expect(LeaveNotice.windowClosed(r, now), isFalse);
    expect(LeaveNotice.windowClosed(r, now.add(const Duration(hours: 1))),
        isTrue);
    expect(LeaveNotice.declineOnly({'leaveMode': 'approve'}), isFalse);
    expect(LeaveNotice.windowClosed({'leaveMode': 'approve'}, now), isFalse);
  });
}
