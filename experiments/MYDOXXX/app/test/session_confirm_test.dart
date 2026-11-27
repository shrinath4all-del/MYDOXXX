import 'package:flutter_test/flutter_test.dart';
import 'package:mydox/services/session_service.dart';

void main() {
  final now = DateTime(2026, 11, 26, 12);
  ({String id, String device, DateTime? at, DateTime? seenAt, String fingerprint})
      remote({String id = 'other', DateTime? seen, String fp = 'some-other-device'}) =>
          (id: id, device: 'web', at: seen, seenAt: seen, fingerprint: fp);

  test('another device in use now: ask before signing it out', () {
    expect(SessionService.needsConfirm(
        remote(seen: now.subtract(const Duration(minutes: 5))), 'mine', now), isTrue);
  });

  test('nobody signed in, or this device itself: no question', () {
    expect(SessionService.needsConfirm(remote(id: ''), 'mine', now), isFalse);
    expect(SessionService.needsConfirm(remote(id: 'mine', seen: now), 'mine', now), isFalse);
  });

  test('the same device / browser (saved id lost): no question', () {
    expect(
        SessionService.needsConfirm(
            remote(seen: now, fp: SessionService.fingerprint), null, now),
        isFalse);
  });

  test('a session idle for over an hour has expired: no question', () {
    expect(SessionService.needsConfirm(
        remote(seen: now.subtract(const Duration(hours: 2))), 'mine', now), isFalse);
    expect(SessionService.needsConfirm(remote(seen: null), 'mine', now), isFalse);
  });
}
