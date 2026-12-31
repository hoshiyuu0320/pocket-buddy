import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart' show WidgetRef;
import 'package:pocket_buddy/features/auth/providers/current_user_provider.dart';
import 'package:pocket_buddy/features/booking/data/booking_repository.dart';
import 'package:pocket_buddy/features/booking/models/booking_failure.dart';
import 'package:pocket_buddy/features/booking/models/booking_settings.dart';
import 'package:pocket_buddy/features/booking/models/booking_slot.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'booking_providers.g.dart';

@riverpod
BookingRepository bookingRepository(BookingRepositoryRef ref) =>
    BookingRepository();

/// 担当トレーナーの予約設定。取得できなければ例外（null にしない）
@riverpod
Future<BookingSettings> bookingSettings(BookingSettingsRef ref) async {
  final repository = ref.watch(bookingRepositoryProvider);
  final client = await ref.watch(currentClientProvider.future);
  if (client == null) {
    throw const BookingFailure(BookingFailureKind.unavailable);
  }
  return repository.getSettings(client.trainerId);
}

/// 予約設定を取り直す（エラーの「再試行」）。
/// 担当トレーナーを調べるところで失敗していたら、そこから取り直す
void retryBookingSettings(WidgetRef ref) {
  if (ref.read(currentClientProvider).hasError) {
    ref.invalidate(currentClientProvider);
  }
  ref.invalidate(bookingSettingsProvider);
}

/// [date]（JST の暦日）の開始時刻の候補。日付ごとに別の値なので、
/// 日付を切り替えたあとに届いた前の日の応答が、今の日の表示を上書きすることはない
@riverpod
Future<List<BookingSlot>> bookingDaySlots(
  BookingDaySlotsRef ref, {
  required String trainerId,
  required DateTime date,
}) =>
    ref
        .watch(bookingRepositoryProvider)
        .getAvailableSlots(trainerId: trainerId, date: date);

/// 同時に投げる空き枠の問い合わせの上限
const maxConcurrentSlotRequests = 6;

/// [firstDate]〜[lastDate]（両端を含む JST の暦日。1か月以内）の、日ごとの開始時刻の候補。
///
/// 稼働の計算をアプリに二重に持たないため、日ごとに get_available_slots を呼ぶ。
/// 1日でも失敗したら全体を失敗にし、月を切り替えたら残りは投げない
@riverpod
Future<Map<DateTime, List<BookingSlot>>> bookingMonthSlots(
  BookingMonthSlotsRef ref, {
  required String trainerId,
  required DateTime firstDate,
  required DateTime lastDate,
}) async {
  final repository = ref.watch(bookingRepositoryProvider);
  final dates = [
    for (var date = firstDate;
        !date.isAfter(lastDate);
        date = date.add(const Duration(days: 1)))
      date,
  ];
  final result = <DateTime, List<BookingSlot>>{};
  var next = 0;
  var stopped = false;
  ref.onDispose(() => stopped = true);

  Future<void> worker() async {
    while (!stopped && next < dates.length) {
      final date = dates[next++];
      try {
        result[date] = await repository.getAvailableSlots(
          trainerId: trainerId,
          date: date,
        );
      } catch (_) {
        stopped = true;
        rethrow;
      }
    }
  }

  await Future.wait([
    for (var i = 0; i < math.min(maxConcurrentSlotRequests, dates.length); i++)
      worker(),
  ]);
  return result;
}
