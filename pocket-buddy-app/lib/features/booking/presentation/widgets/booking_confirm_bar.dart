import 'package:flutter/material.dart';
import 'package:flutter/widget_previews.dart';
import 'package:pocket_buddy/core/theme/app_colors.dart';
import 'package:pocket_buddy/core/theme/app_spacing.dart';
import 'package:pocket_buddy/core/theme/app_text_styles.dart';
import 'package:pocket_buddy/features/booking/presentation/widgets/booking_preview.dart';
import 'package:pocket_buddy/features/booking/utils/booking_dates.dart';
import 'package:pocket_buddy/shared/widgets/fc/fc.dart';

/// 予約の内容（日時・長さ・キャンセルの期限）。確認バーと完了表示で共通
class BookingSummary extends StatelessWidget {
  const BookingSummary({
    super.key,
    required this.startAt,
    required this.endAt,
    required this.lengthLabel,
    required this.cancelDeadlineHours,
    required this.now,
  });

  final DateTime startAt;
  final DateTime endAt;

  /// 「1コマ・60分」
  final String lengthLabel;
  final int cancelDeadlineHours;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final deadline = cancelDeadlineOf(startAt, cancelDeadlineHours);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          formatJstRange(startAt, endAt, now: now),
          style: AppTextStyles.exerciseName(context)
              .copyWith(fontFeatures: AppTextStyles.tabularFigures),
        ),
        Text(lengthLabel, style: AppTextStyles.supplement(context)),
        Text(
          now.isAfter(deadline)
              ? 'この予約はアプリからキャンセルできません'
              : cancelDeadlineText(deadline, now: now),
          style: AppTextStyles.supplement(context),
        ),
      ],
    );
  }
}

/// 画面下に固定する確認バー。文字拡大で高くなったときは、内容だけがバーの中でスクロールし、
/// ボタンは常に見える（高さの上限は呼び出し側が与える）
class BookingConfirmBar extends StatelessWidget {
  const BookingConfirmBar({
    super.key,
    required this.summary,
    required this.submitting,
    required this.onSubmit,
  });

  final Widget summary;
  final bool submitting;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    final page = AppSpacing.pageHorizontalOf(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.of(context).surface,
        borderRadius:
            const BorderRadius.vertical(top: Radius.circular(AppRadius.card)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            page,
            AppSpacing.lg,
            page,
            AppSpacing.md,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: SingleChildScrollView(child: summary)),
              const SizedBox(height: AppSpacing.md),
              FcButton.block(
                label: 'この内容で予約する',
                loading: submitting,
                loadingLabel: '予約しています…',
                onPressed: onSubmit,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================================
// Previews
// ============================================

Widget _previewBar({int cancelDeadlineHours = 12, bool submitting = false}) {
  final slot = bookingPreviewSlots()[1];
  return BookingConfirmBar(
    summary: BookingSummary(
      startAt: slot.startAt,
      endAt: slot.endAt,
      lengthLabel: '1コマ・60分',
      cancelDeadlineHours: cancelDeadlineHours,
      now: bookingPreviewNow,
    ),
    submitting: submitting,
    onSubmit: () {},
  );
}

@Preview(name: 'BookingConfirmBar - 通常')
Widget previewBookingConfirmBar() => bookingPreviewApp(_previewBar());

@Preview(name: 'BookingConfirmBar - 期限を過ぎた枠')
Widget previewBookingConfirmBarPastDeadline() =>
    bookingPreviewApp(_previewBar(cancelDeadlineHours: 24));

@Preview(name: 'BookingConfirmBar - 送信中・ダーク')
Widget previewBookingConfirmBarSubmitting() => bookingPreviewApp(
      _previewBar(submitting: true),
      brightness: Brightness.dark,
    );
