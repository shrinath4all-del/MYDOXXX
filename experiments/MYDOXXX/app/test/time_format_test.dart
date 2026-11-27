import 'package:flutter_test/flutter_test.dart';
import 'package:mydox/models/care_duty_roster.dart';
import 'package:mydox/screens/agency/control_room_widgets.dart';

void main() {
  test('times are 12-hour in India time', () {
    expect(hhmm(DateTime.utc(2026, 10, 10, 4, 30)), '10:00 AM'); // 10:00 IST
    expect(hhmm(DateTime.utc(2026, 10, 10, 9, 30)), '3:00 PM'); // 15:00 IST
    expect(hhmm(DateTime.utc(2026, 10, 10, 16, 35)), '10:05 PM'); // 22:05 IST
    expect(hhmm(DateTime.utc(2026, 10, 10, 18, 30)), '12:00 AM'); // midnight IST
    expect(hhmm(DateTime.utc(2026, 10, 10, 6, 30)), '12:00 PM'); // noon IST
    expect(hhmm(null), '—');
  });

  test('dates are MM/DD/YYYY', () {
    expect(mdy(DateTime(2026, 11, 5)), '11/05/2026');
    expect(mdy(DateTime(2026, 1, 25)), '01/25/2026');
    expect(longDate(DateTime(2026, 12, 3)), '12/03/2026');
  });

  test('shift times are 12-hour', () {
    expect(DutyShift.morning.timeText, '8:00 AM to 3:00 PM');
    expect(DutyShift.evening.timeText, '3:00 PM to 10:00 PM');
    expect(DutyShift.night.timeText, '10:00 PM to 8:00 AM (next day)');
  });
}
