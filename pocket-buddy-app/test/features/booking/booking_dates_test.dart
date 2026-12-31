import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_buddy/features/booking/models/booking_slot.dart';
import 'package:pocket_buddy/features/booking/utils/booking_dates.dart';
import 'package:pocket_buddy/shared/utils/jst.dart';

import 'booking_test_support.dart';

void main() {
  test('jstDateOf: UTC の 15:00 で JST の日付が変わる', () {
    expect(jstDateOf(DateTime.utc(2026, 12, 31, 14, 59)),
        DateTime.utc(2026, 12, 31));
    expect(jstDateOf(DateTime.utc(2026, 12, 31, 15)), DateTime.utc(2027));
  });

  test('bookableDatesIn: 今日〜受付期間の最終日（両端を含む）を月ごとに切る', () {
    final today = DateTime.utc(2026, 12, 31);
    final lastDate = bookingLastDate(today, 4);
    expect(lastDate, DateTime.utc(2027, 1, 28));

    List<DateTime> datesIn(DateTime month) =>
        bookableDatesIn(month, today: today, lastDate: lastDate);
    expect(datesIn(DateTime.utc(2026, 12)), [today]);
    expect(datesIn(DateTime.utc(2027)).first, DateTime.utc(2027));
    expect(datesIn(DateTime.utc(2027)).last, lastDate);
    expect(datesIn(DateTime.utc(2027, 2)), isEmpty);
  });

  test('addMonths・lastDayOfMonth: 年またぎと 2 月', () {
    expect(addMonths(DateTime.utc(2026, 12), 1), DateTime.utc(2027));
    expect(addMonths(DateTime.utc(2027), -1), DateTime.utc(2026, 12));
    expect(lastDayOfMonth(DateTime.utc(2028, 2)), DateTime.utc(2028, 2, 29));
  });

  test('日時の表示は JST。年が違うときだけ年を付ける', () {
    expect(formatJstRange(jst(1, 5, 10), jst(1, 5, 11), now: testNow),
        '1月5日（火）10:00–11:00');
    expect(
      cancelDeadlineText(cancelDeadlineOf(jst(1, 5, 10), 24), now: testNow),
      '1月4日（月）10:00までキャンセルできます',
    );
    expect(formatJstDate(jst(1, 5, 0), now: DateTime.utc(2026, 12, 31)),
        '2027年1月5日（火）');
  });

  test('BookingDayStatus: 空きがあれば bookable、すべて休みなら off、ほかは full', () {
    final off = closedSlot(jst(1, 5, 9), BookingSlotReason.off);
    final booked = closedSlot(jst(1, 5, 10), BookingSlotReason.booked);
    expect(BookingDayStatus.of([off, booked, openSlot(jst(1, 5, 11))]),
        BookingDayStatus.bookable);
    expect(BookingDayStatus.of([off, booked]), BookingDayStatus.full);
    expect(BookingDayStatus.of([off]), BookingDayStatus.off);
    expect(BookingDayStatus.of(const []), BookingDayStatus.off);
  });
}
