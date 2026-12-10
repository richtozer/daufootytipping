import 'package:dart_functions/identity/push_id.dart';
import 'package:test/test.dart';

void main() {
  const int t0 = 1700000000000;

  test('ids made in the same millisecond differ', () {
    final ids = {for (var i = 0; i < 1000; i++) newPushId(t0)};
    expect(ids, hasLength(1000));
  });

  test('an id is 20 push-id characters, its time first', () {
    final id = newPushId(t0);
    expect(id, matches(RegExp(r'^[-0-9A-Z_a-z]{20}$')));
    expect(newPushId(t0).substring(0, 8), id.substring(0, 8));
  });

  test('later ids sort after earlier ones, across a carry too', () {
    for (final (earlier, later) in [(t0, t0 + 1), (t0 + 63, t0 + 64)]) {
      expect(
        newPushId(
          later,
        ).substring(0, 8).compareTo(newPushId(earlier).substring(0, 8)),
        greaterThan(0),
      );
    }
  });
}
