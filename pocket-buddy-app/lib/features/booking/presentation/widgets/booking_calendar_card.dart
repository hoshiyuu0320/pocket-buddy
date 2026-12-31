import 'package:flutter/material.dart';
import 'package:flutter/widget_previews.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:pocket_buddy/core/theme/app_colors.dart';
import 'package:pocket_buddy/core/theme/app_spacing.dart';
import 'package:pocket_buddy/core/theme/app_text_styles.dart';
import 'package:pocket_buddy/features/booking/models/booking_slot.dart';
import 'package:pocket_buddy/features/booking/presentation/widgets/booking_preview.dart';
import 'package:pocket_buddy/features/booking/utils/booking_dates.dart';
import 'package:pocket_buddy/features/sessions/utils/session_formatting.dart';
import 'package:pocket_buddy/shared/utils/jst.dart';
import 'package:pocket_buddy/shared/widgets/fc/fc.dart';

/// 予約する日を選ぶ月カレンダー。
///
/// - 予約できる日に ●。休み・受付期間外の日は淡色で選べない（理由は読み上げと凡例で伝える）
/// - [statuses] が null の間は、受付期間の日をスケルトンにする（配置は変わらない）
/// - 日付のマスは幅・高さとも 44 以上（画面の幅が足りないときは、カードの左右の余白を詰める）
class BookingCalendarCard extends StatelessWidget {
  const BookingCalendarCard({
    super.key,
    required this.month,
    required this.today,
    this.lastDate,
    this.statuses,
    this.selected,
    this.notice,
    this.failed = false,
    this.onPreviousMonth,
    this.onNextMonth,
    this.onSelect,
  });

  /// 表示する月の 1 日
  final DateTime month;
  final DateTime today;

  /// 予約を受け付ける最後の日。null は予約設定の読み込み中
  final DateTime? lastDate;

  /// 受付期間の日の状態。null は読み込み中か、[failed]
  final Map<DateTime, BookingDayStatus>? statuses;
  final DateTime? selected;

  /// カレンダーの上に出す案内（取得の失敗・予約できる日が無い）
  final Widget? notice;

  /// [statuses] の取得に失敗した
  final bool failed;

  /// 前の月・次の月。null なら押せない
  final VoidCallback? onPreviousMonth;
  final VoidCallback? onNextMonth;
  final ValueChanged<DateTime>? onSelect;

  /// 7 列を 44 にするのに要る幅
  static const double _gridWidth = AppSizes.minTouch * 7;

  /// カードの外側の左右の余白。ページの余白だと 7 列が 44 に足りない画面では、足りるまで詰める
  static double marginOf(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final page = AppSpacing.pageHorizontalOf(context);
    return width - page * 2 >= _gridWidth
        ? page
        : ((width - _gridWidth) / 2).clamp(0, page);
  }

  @override
  Widget build(BuildContext context) {
    final notice = this.notice;
    return FcCard(
      paddingOverride: const EdgeInsets.symmetric(vertical: AppSpacing.md),
      child: LayoutBuilder(
        builder: (context, constraints) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(context),
            if (notice != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.md,
                  0,
                  AppSpacing.md,
                  AppSpacing.md,
                ),
                child: notice,
              ),
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: ((constraints.maxWidth - _gridWidth) / 2)
                    .clamp(0, AppSpacing.cardPadding),
              ),
              child: _buildGrid(context),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.cardPadding,
                AppSpacing.sm,
                AppSpacing.cardPadding,
                AppSpacing.xs,
              ),
              child: _buildLegend(context),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    final colors = AppColors.of(context);
    final label = month.year == today.year
        ? '${month.month}月'
        : '${month.year}年${month.month}月';
    return Padding(
      padding: const EdgeInsets.only(
        left: AppSpacing.cardPadding,
        right: AppSpacing.sm,
        bottom: AppSpacing.xs,
      ),
      child: Row(
        children: [
          ExcludeSemantics(
            child:
                Icon(LucideIcons.calendarDays, size: 17, color: colors.accent),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Semantics(
              header: true,
              liveRegion: true,
              child: Text(
                label,
                style: AppTextStyles.label(context)
                    .copyWith(color: colors.accent, height: 1.5),
              ),
            ),
          ),
          _MonthButton(
            icon: LucideIcons.chevronLeft,
            label: '前の月',
            onPressed: onPreviousMonth,
          ),
          _MonthButton(
            icon: LucideIcons.chevronRight,
            label: '次の月',
            onPressed: onNextMonth,
          ),
        ],
      ),
    );
  }

  Widget _buildGrid(BuildContext context) {
    final leading = month.weekday - 1;
    final daysInMonth = lastDayOfMonth(month).day;
    final loading = statuses == null && !failed;

    final grid = Column(
      children: [
        ExcludeSemantics(
          child: Row(
            children: [
              for (final weekday in const ['月', '火', '水', '木', '金', '土', '日'])
                Expanded(
                  child: Text(
                    weekday,
                    textAlign: TextAlign.center,
                    style: AppTextStyles.caption(context),
                  ),
                ),
            ],
          ),
        ),
        for (var first = 1 - leading; first <= daysInMonth; first += 7)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var day = first; day < first + 7; day++)
                Expanded(
                  child: day < 1 || day > daysInMonth
                      ? const SizedBox.shrink()
                      : _buildDay(DateTime.utc(month.year, month.month, day)),
                ),
            ],
          ),
      ],
    );
    return loading
        ? Semantics(container: true, label: '予約できる日を読み込み中', child: grid)
        : grid;
  }

  Widget _buildDay(DateTime date) {
    final last = lastDate;
    final status = statuses?[date];

    // 選べない理由（読み上げ用）。null なら選べる
    final String? reason;
    var loading = false;
    if (date.isBefore(today)) {
      reason = '過ぎた日のため選べません';
    } else if (last != null && date.isAfter(last)) {
      reason = '受付期間外のため選べません';
    } else if (status == null) {
      loading = !failed;
      reason = failed ? '読み込めませんでした' : '読み込み中';
    } else {
      reason = status == BookingDayStatus.off ? '休みのため選べません' : null;
    }

    return _DayCell(
      key: ValueKey(date),
      date: date,
      isToday: date == today,
      selected: date == selected,
      bookable: status == BookingDayStatus.bookable,
      disabledReason: reason,
      loading: loading,
      onTap: () => onSelect?.call(date),
    );
  }

  Widget _buildLegend(BuildContext context) {
    final style = AppTextStyles.caption(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MergeSemantics(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: '● ',
                  style: TextStyle(color: AppColors.of(context).accent),
                ),
                const TextSpan(text: '予約できる日'),
              ],
            ),
            style: style,
          ),
        ),
        Text('薄い色の日は、休みか受付期間外のため選べません', style: style),
      ],
    );
  }
}

/// 日付 1 マス（最小 44×44）
class _DayCell extends StatelessWidget {
  const _DayCell({
    super.key,
    required this.date,
    required this.isToday,
    required this.selected,
    required this.bookable,
    required this.disabledReason,
    required this.loading,
    required this.onTap,
  });

  final DateTime date;
  final bool isToday;
  final bool selected;
  final bool bookable;
  final String? disabledReason;
  final bool loading;
  final VoidCallback onTap;

  static const double _circle = 30;
  static const double _dot = 6;

  /// 選べない日の文字の濃さ
  static const double _disabledAlpha = 0.6;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final enabled = disabledReason == null;

    final Color background;
    final Color foreground;
    if (loading) {
      background = colors.skeleton;
      foreground = Colors.transparent;
    } else if (selected) {
      background = colors.actionFill;
      foreground = colors.onAction;
    } else {
      background = isToday ? colors.surfaceSecondary : Colors.transparent;
      foreground = enabled
          ? colors.textPrimary
          : colors.textSecondary.withValues(alpha: _disabledAlpha);
    }

    final state = disabledReason ?? (bookable ? '予約できます' : '空きがありません');
    return FcPressable(
      onTap: onTap,
      enabled: enabled,
      selected: selected,
      minSize: const Size(0, AppSizes.minTouch),
      semanticLabel: '${date.month}月${date.day}日 ${formatWeekdayLong(date)}、'
          '${isToday ? '今日、' : ''}$state',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            constraints:
                const BoxConstraints(minWidth: _circle, minHeight: _circle),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: background,
            ),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Text(
                '${date.day}',
                style: AppTextStyles.label(context).copyWith(
                  color: foreground,
                  fontWeight:
                      selected || isToday ? FontWeight.w500 : FontWeight.w400,
                  fontFeatures: AppTextStyles.tabularFigures,
                ),
              ),
            ),
          ),
          const SizedBox(height: 2),
          if (bookable)
            const FcDot(size: _dot)
          else
            const SizedBox.square(dimension: _dot),
        ],
      ),
    );
  }
}

class _MonthButton extends StatelessWidget {
  const _MonthButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return FcPressable(
      onTap: onPressed,
      enabled: enabled,
      semanticLabel: label,
      minSize: const Size.square(AppSizes.minTouch),
      child: Opacity(
        opacity: enabled ? 1 : 0.4,
        child: Icon(icon, size: 18, color: AppColors.of(context).textSecondary),
      ),
    );
  }
}

// ============================================
// Previews
// ============================================

Widget _previewCalendar({bool loading = false}) {
  final today = jstDateOf(bookingPreviewNow);
  final lastDate = bookingLastDate(today, 3);
  final month = monthOf(today);
  return BookingCalendarCard(
    month: month,
    today: today,
    lastDate: lastDate,
    selected: DateTime.utc(2027, 1, 5),
    statuses: loading
        ? null
        : {
            for (final date
                in bookableDatesIn(month, today: today, lastDate: lastDate))
              date: switch (date.weekday) {
                DateTime.sunday => BookingDayStatus.off,
                DateTime.wednesday => BookingDayStatus.full,
                _ => BookingDayStatus.bookable,
              },
          },
    onNextMonth: () {},
    onSelect: (_) {},
  );
}

@Preview(name: 'BookingCalendarCard - 通常')
Widget previewBookingCalendarCard() => bookingPreviewApp(_previewCalendar());

@Preview(name: 'BookingCalendarCard - ダーク')
Widget previewBookingCalendarCardDark() =>
    bookingPreviewApp(_previewCalendar(), brightness: Brightness.dark);

@Preview(name: 'BookingCalendarCard - 読込中')
Widget previewBookingCalendarCardLoading() =>
    bookingPreviewApp(_previewCalendar(loading: true));

@Preview(name: 'BookingCalendarCard - 文字拡大 2.0')
Widget previewBookingCalendarCardLargeText() =>
    bookingPreviewApp(_previewCalendar(), textScale: 2);
