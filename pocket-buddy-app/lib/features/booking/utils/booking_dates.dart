import 'dart:math' as math;

import 'package:pocket_buddy/features/sessions/utils/session_formatting.dart';
import 'package:pocket_buddy/shared/utils/jst.dart';

// 予約の日付の計算と表示。日付は JST の暦日を [jstDateOf] の形（UTC フラグ付きの 0:00）で持つ。

/// [date] の月の 1 日
DateTime monthOf(DateTime date) => DateTime.utc(date.year, date.month);

/// [month] から [offset] か月ずらした月の 1 日（年をまたいでよい）
DateTime addMonths(DateTime month, int offset) =>
    DateTime.utc(month.year, month.month + offset);

/// [month] の最後の日
DateTime lastDayOfMonth(DateTime month) =>
    DateTime.utc(month.year, month.month + 1, 0);

/// RPC の p_date に渡す 'YYYY-MM-DD'
String toIsoDate(DateTime date) => date.toIso8601String().substring(0, 10);

/// 予約を受け付ける最後の日（今日 + 週数 × 7。その日を含む）
DateTime bookingLastDate(DateTime today, int windowWeeks) =>
    today.add(Duration(days: windowWeeks * 7));

/// [month] のうち、受付期間（[today]〜[lastDate]）に入る日。無ければ空
List<DateTime> bookableDatesIn(
  DateTime month, {
  required DateTime today,
  required DateTime lastDate,
}) {
  final first = month.isBefore(today) ? today : month;
  final monthEnd = lastDayOfMonth(month);
  final last = monthEnd.isAfter(lastDate) ? lastDate : monthEnd;
  final count = math.max(0, last.difference(first).inDays + 1);
  return [for (var i = 0; i < count; i++) first.add(Duration(days: i))];
}

/// キャンセルできる最後の時刻（開始 − 期限の時間数）。ちょうどはキャンセルできる
DateTime cancelDeadlineOf(DateTime startAt, int deadlineHours) =>
    startAt.subtract(Duration(hours: deadlineHours));

/// 「1月5日（火）10:00」（JST）
String formatJstDateTime(DateTime instant, {required DateTime now}) =>
    formatSessionDateTimeDisplay(toJst(instant), now: toJst(now));

/// 「1月5日（火）」（JST）
String formatJstDate(DateTime instant, {required DateTime now}) =>
    formatSessionDateDisplay(toJst(instant), now: toJst(now));

/// 「1月5日（火）10:00–11:00」（JST）
String formatJstRange(
  DateTime startAt,
  DateTime endAt, {
  required DateTime now,
}) =>
    '${formatJstDateTime(startAt, now: now)}–'
    '${formatSessionTimeDisplay(toJst(endAt))}';

/// 「1月4日（月）10:00までキャンセルできます」
String cancelDeadlineText(DateTime deadline, {required DateTime now}) =>
    '${formatJstDateTime(deadline, now: now)}までキャンセルできます';
