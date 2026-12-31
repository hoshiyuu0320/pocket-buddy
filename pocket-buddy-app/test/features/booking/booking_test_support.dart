import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_buddy/core/providers/clock_provider.dart';
import 'package:pocket_buddy/core/theme/app_theme.dart';
import 'package:pocket_buddy/features/booking/data/booking_repository.dart';
import 'package:pocket_buddy/features/booking/models/booking_failure.dart';
import 'package:pocket_buddy/features/booking/models/booking_settings.dart';
import 'package:pocket_buddy/features/booking/models/booking_slot.dart';
import 'package:pocket_buddy/features/booking/providers/booking_providers.dart';

/// 予約のテストの「今」（2027-01-04（月）12:00 JST）
final testNow = DateTime.utc(2027, 1, 4, 3);

/// JST の日時（サーバーに送る UTC の時刻）
DateTime jst(int month, int day, int hour, [int minute = 0]) =>
    DateTime.utc(2027, month, day, hour - 9, minute);

BookingSlot openSlot(DateTime startAt, {int maxSlots = 2}) => BookingSlot(
      startAt: startAt,
      endAt: startAt.add(const Duration(hours: 1)),
      maxSlots: maxSlots,
    );

BookingSlot closedSlot(DateTime startAt, BookingSlotReason reason) =>
    BookingSlot(
      startAt: startAt,
      endAt: startAt.add(const Duration(hours: 1)),
      reason: reason,
    );

/// 通信しない BookingRepository。呼ばれた内容を記録し、失敗を差し込める
class FakeBookingRepository implements BookingRepository {
  /// 日付（JST の暦日）ごとの候補。無い日は休み（空）
  final slots = <DateTime, List<BookingSlot>>{};

  final slotRequests = <DateTime>[];
  final created = <({DateTime startAt, int slotCount})>[];
  final cancelled = <String>[];

  BookingFailure? slotsFailure;
  BookingFailure? createFailure;
  BookingFailure? cancelFailure;

  /// 予約の応答を待たせる（送信中の表示の確認用）
  Completer<void>? createGate;

  @override
  Future<List<BookingSlot>> getAvailableSlots({
    required String trainerId,
    required DateTime date,
  }) async {
    slotRequests.add(date);
    if (slotsFailure case final failure?) throw failure;
    return slots[date] ?? const [];
  }

  @override
  Future<CreatedBooking> createBooking({
    required DateTime startAt,
    required int slotCount,
  }) async {
    created.add((startAt: startAt, slotCount: slotCount));
    await createGate?.future;
    if (createFailure case final failure?) throw failure;
    return (startAt: startAt, durationMinutes: 60 * slotCount);
  }

  @override
  Future<CancelledBooking> cancelBooking(String sessionId) async {
    cancelled.add(sessionId);
    if (cancelFailure case final failure?) throw failure;
    return (cancelledBy: 'client', cancelledAt: testNow);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

BookingSettings testSettings({int cancelDeadlineHours = 24, int weeks = 2}) =>
    BookingSettings(
      trainerId: 'trainer-1',
      sessionMinutes: 60,
      bufferMinutes: 0,
      cancelDeadlineHours: cancelDeadlineHours,
      windowWeeks: weeks,
    );

/// [home] を、時計・予約設定・Repository を差し替えて表示する
Future<void> pumpBookingApp(
  WidgetTester tester,
  Widget home, {
  required FakeBookingRepository repository,
  BookingSettings? settings,
  DateTime Function()? clock,
  List<Override> overrides = const [],
  double textScale = 1,
  Size size = const Size(390, 1600),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        clockProvider.overrideWithValue(clock ?? () => testNow),
        bookingRepositoryProvider.overrideWithValue(repository),
        bookingSettingsProvider
            .overrideWith((ref) async => settings ?? testSettings()),
        ...overrides,
      ],
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: home,
      ),
    ),
  );
  await tester.pumpAndSettle();
}
