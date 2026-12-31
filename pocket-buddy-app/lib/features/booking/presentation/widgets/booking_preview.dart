import 'package:flutter/material.dart';
import 'package:pocket_buddy/core/theme/app_spacing.dart';
import 'package:pocket_buddy/core/theme/app_theme.dart';
import 'package:pocket_buddy/features/booking/models/booking_slot.dart';

// 予約の部品のプレビュー（@Preview）で使う共通の枠と見本のデータ

/// 見本の「今」（2027-01-04 12:00 JST）
final bookingPreviewNow = DateTime.utc(2027, 1, 4, 3);

/// 見本の日（2027-01-05）の候補
List<BookingSlot> bookingPreviewSlots() {
  BookingSlot slot(int hour, {int maxSlots = 0, BookingSlotReason? reason}) {
    final startAt = DateTime.utc(2027, 1, 5, hour - 9);
    return BookingSlot(
      startAt: startAt,
      endAt: startAt.add(const Duration(hours: 1)),
      maxSlots: maxSlots,
      reason: reason,
    );
  }

  return [
    slot(9, reason: BookingSlotReason.closed),
    slot(10, maxSlots: 2),
    slot(11, maxSlots: 1),
    slot(12, reason: BookingSlotReason.booked),
    slot(13, reason: BookingSlotReason.buffer),
    slot(14, reason: BookingSlotReason.off),
    slot(15, maxSlots: 2),
  ];
}

Widget bookingPreviewApp(
  Widget child, {
  Brightness brightness = Brightness.light,
  double textScale = 1,
  bool fullScreen = false,
}) =>
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode:
          brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
      builder: (context, app) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: app!,
      ),
      home: fullScreen
          ? child
          : Scaffold(
              body: SafeArea(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(AppSpacing.pageHorizontal),
                  child: child,
                ),
              ),
            ),
    );
