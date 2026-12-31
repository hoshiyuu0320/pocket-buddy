import 'package:flutter/material.dart';
import 'package:flutter/widget_previews.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:pocket_buddy/core/providers/clock_provider.dart';
import 'package:pocket_buddy/core/theme/app_spacing.dart';
import 'package:pocket_buddy/features/booking/data/booking_repository.dart';
import 'package:pocket_buddy/features/booking/models/booking_failure.dart';
import 'package:pocket_buddy/features/booking/models/booking_settings.dart';
import 'package:pocket_buddy/features/booking/models/booking_slot.dart';
import 'package:pocket_buddy/features/booking/presentation/widgets/booking_calendar_card.dart';
import 'package:pocket_buddy/features/booking/presentation/widgets/booking_choice_tile.dart';
import 'package:pocket_buddy/features/booking/presentation/widgets/booking_confirm_bar.dart';
import 'package:pocket_buddy/features/booking/presentation/widgets/booking_preview.dart';
import 'package:pocket_buddy/features/booking/presentation/widgets/booking_time_grid.dart';
import 'package:pocket_buddy/features/booking/providers/booking_providers.dart';
import 'package:pocket_buddy/features/booking/utils/booking_dates.dart';
import 'package:pocket_buddy/features/sessions/providers/sessions_provider.dart';
import 'package:pocket_buddy/features/sessions/utils/session_formatting.dart';
import 'package:pocket_buddy/shared/utils/jst.dart';
import 'package:pocket_buddy/shared/widgets/fc/fc.dart';

/// 予約画面（画面C）。日付 → 開始時刻 → コマ数 の順に選び、下の確認バーで確定する。
/// 予約できたら、同じ画面を完了表示に替える。
///
/// 日付・時刻はすべて JST。仕様は docs/tasks/2026-12-31-client-booking-ui-plan.md §3
class BookingScreen extends ConsumerStatefulWidget {
  const BookingScreen({super.key});

  @override
  ConsumerState<BookingScreen> createState() => _BookingScreenState();
}

class _BookingScreenState extends ConsumerState<BookingScreen> {
  /// 表示中の月。null なら今月
  DateTime? _month;
  DateTime? _date;
  BookingSlot? _slot;
  int _slotCount = 1;
  bool _submitting = false;

  /// 直前の予約が失敗した案内。日付か月を変えるか、もう一度予約するまで残す
  String? _failureMessage;
  CreatedBooking? _created;

  /// 表示中の月のうち、日付を選んで取り直した日の候補。月の一括取得より新しいので優先する
  final _latestSlots = <DateTime, List<BookingSlot>>{};

  final _timeSectionKey = GlobalKey();
  final _countSectionKey = GlobalKey();

  void _showMonth(DateTime month) => setState(() {
        _month = month;
        _latestSlots.clear();
        _date = null;
        _clearSlot();
        _failureMessage = null;
      });

  void _selectDate(DateTime date) {
    if (date == _date) return;
    setState(() {
      _date = date;
      _clearSlot();
      _failureMessage = null;
    });
    _reveal(_timeSectionKey);
  }

  void _selectSlot(BookingSlot slot) {
    setState(() {
      _slot = slot;
      _slotCount = 1;
    });
    _reveal(_countSectionKey);
  }

  void _clearSlot() {
    _slot = null;
    _slotCount = 1;
  }

  /// 選んだことで増えた欄が画面の外なら、見えるところまで送る
  void _reveal(GlobalKey section) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = section.currentContext;
      if (!mounted || target == null) return;
      Scrollable.ensureVisible(
        target,
        duration:
            AppMotion.reduceOf(context) ? Duration.zero : AppMotion.select,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  Future<void> _submit(BookingSettings settings, BookingSlot slot) async {
    if (_submitting) return;
    setState(() {
      _submitting = true;
      _failureMessage = null;
    });

    CreatedBooking? created;
    BookingFailure? failure;
    try {
      created = await ref.read(bookingRepositoryProvider).createBooking(
            startAt: slot.startAt,
            slotCount: _slotCount,
          );
    } on BookingFailure catch (e) {
      failure = e;
    }
    if (!mounted) return;

    if (failure == null ||
        failure.kind == BookingFailureKind.bookingUnconfirmed) {
      ref.invalidate(upcomingSessionsProvider);
      ref.invalidate(pastSessionsProvider);
    }
    if (failure != null) {
      ref.invalidate(bookingDaySlotsProvider(
        trainerId: settings.trainerId,
        date: jstDateOf(slot.startAt),
      ));
    }
    setState(() {
      _submitting = false;
      _created = created;
      _failureMessage = failure?.message;
      _clearSlot();
    });
    if (failure != null) _reveal(_timeSectionKey);
  }

  @override
  Widget build(BuildContext context) {
    final now = ref.watch(clockProvider)();
    final settingsAsync = ref.watch(bookingSettingsProvider);
    final settings = settingsAsync.valueOrNull;

    final created = _created;
    if (created != null && settings != null) {
      return BookingDoneView(
        booking: created,
        cancelDeadlineHours: settings.cancelDeadlineHours,
        now: now,
      );
    }

    final slot = _slot;
    return PopScope(
      canPop: !_submitting,
      child: _BookingScaffold(
        confirmBar: settings == null || slot == null
            ? null
            : BookingConfirmBar(
                summary: BookingSummary(
                  startAt: slot.startAt,
                  endAt: slot.endAtFor(_slotCount),
                  lengthLabel:
                      '$_slotCountコマ・${slot.unit.inMinutes * _slotCount}分',
                  cancelDeadlineHours: settings.cancelDeadlineHours,
                  now: now,
                ),
                submitting: _submitting,
                onSubmit: () => _submit(settings, slot),
              ),
        // 送信中は選び直せない（戻るのも PopScope で止める）
        child: AbsorbPointer(
          absorbing: _submitting,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: settings == null &&
                    settingsAsync.hasError &&
                    !settingsAsync.isLoading
                ? [_buildSettingsError(settingsAsync.error!)]
                : _buildSections(settings, jstDateOf(now), now),
          ),
        ),
      ),
    );
  }

  Widget _buildSettingsError(Object error) => _inPage(
        FcStateMessage.error(
          title: '予約画面を表示できませんでした',
          message: BookingFailure.loadMessageOf(error, '予約の設定'),
          actionLabel: '再試行',
          actionIcon: LucideIcons.refreshCw,
          onAction: () => retryBookingSettings(ref),
        ),
      );

  Widget _inPage(Widget child) => Padding(
        padding: EdgeInsets.symmetric(
          horizontal: AppSpacing.pageHorizontalOf(context),
        ),
        child: child,
      );

  /// 日付・開始時刻・コマ数の欄。[settings] が null の間は、今月のカレンダーのスケルトンだけ
  List<Widget> _buildSections(
    BookingSettings? settings,
    DateTime today,
    DateTime now,
  ) {
    final firstMonth = monthOf(today);
    final chosenMonth = _month;
    final month = chosenMonth == null || chosenMonth.isBefore(firstMonth)
        ? firstMonth
        : chosenMonth;

    if (settings == null) {
      return [
        _inPage(const FcSectionTitle('日付')),
        const SizedBox(height: AppSpacing.md),
        _inCalendarMargin(BookingCalendarCard(month: month, today: today)),
      ];
    }

    final lastDate = bookingLastDate(today, settings.windowWeeks);
    final dates = bookableDatesIn(month, today: today, lastDate: lastDate);
    final monthProvider = bookingMonthSlotsProvider(
      trainerId: settings.trainerId,
      firstDate: dates.first,
      lastDate: dates.last,
    );
    final monthAsync = ref.watch(monthProvider);
    final monthSlots = monthAsync.isLoading ? null : monthAsync.valueOrNull;

    final date = _date;
    final dayProvider = date == null
        ? null
        : bookingDaySlotsProvider(trainerId: settings.trainerId, date: date);
    final dayAsync = dayProvider == null ? null : ref.watch(dayProvider);
    if (date != null && dayAsync != null && !dayAsync.isLoading) {
      final slots = dayAsync.valueOrNull;
      if (slots != null) _latestSlots[date] = slots;
    }

    final statuses = monthSlots == null
        ? null
        : {
            for (final MapEntry(:key, :value)
                in {...monthSlots, ..._latestSlots}.entries)
              key: BookingDayStatus.of(value),
          };
    final hasNextMonth = month.isBefore(monthOf(lastDate));

    Widget? notice;
    if (monthAsync.hasError && !monthAsync.isLoading) {
      notice = FcInlineNotice.error(
        message: BookingFailure.loadMessageOf(monthAsync.error!, '予約できる日'),
        actionLabel: '再試行',
        onAction: () => ref.invalidate(monthProvider),
      );
    } else if (statuses != null &&
        !statuses.containsValue(BookingDayStatus.bookable)) {
      notice = FcInlineNotice.neutral(
        message: '${month.month}月は予約できる日がありません。'
            '${hasNextMonth ? '次の月も確認してください。' : 'トレーナーにチャットで相談してください。'}',
      );
    }

    final slot = _slot;
    return [
      _inPage(const FcSectionTitle('日付')),
      const SizedBox(height: AppSpacing.md),
      _inCalendarMargin(
        BookingCalendarCard(
          month: month,
          today: today,
          lastDate: lastDate,
          statuses: statuses,
          failed: monthAsync.hasError && !monthAsync.isLoading,
          notice: notice,
          selected: date,
          onPreviousMonth: month.isAfter(firstMonth)
              ? () => _showMonth(addMonths(month, -1))
              : null,
          onNextMonth:
              hasNextMonth ? () => _showMonth(addMonths(month, 1)) : null,
          onSelect: _selectDate,
        ),
      ),
      if (date != null && dayAsync != null)
        _inPage(
          Column(
            key: _timeSectionKey,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: AppSpacing.lg),
              FcSectionTitle('開始時刻',
                  note: formatSessionDateDisplay(date, now: toJst(now))),
              const SizedBox(height: AppSpacing.md),
              if (_failureMessage case final message?) ...[
                FcInlineNotice.error(message: message),
                const SizedBox(height: AppSpacing.md),
              ],
              _buildTimes(
                dayAsync,
                known: _latestSlots[date] ?? monthSlots?[date] ?? const [],
                onRetry: () => ref.invalidate(dayProvider!),
              ),
            ],
          ),
        ),
      if (slot != null)
        _inPage(
          Column(
            key: _countSectionKey,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: AppSpacing.lg),
              const FcSectionTitle('コマ数'),
              const SizedBox(height: AppSpacing.md),
              _buildSlotCounts(slot),
            ],
          ),
        ),
    ];
  }

  Widget _inCalendarMargin(Widget child) => Padding(
        padding: EdgeInsets.symmetric(
          horizontal: BookingCalendarCard.marginOf(context),
        ),
        child: child,
      );

  /// [known] は、読み込み中の高さを保つための、前に分かっていた候補
  Widget _buildTimes(
    AsyncValue<List<BookingSlot>> dayAsync, {
    required List<BookingSlot> known,
    required VoidCallback onRetry,
  }) {
    final loading = dayAsync.isLoading;
    if (!loading && dayAsync.hasError) {
      return FcInlineNotice.error(
        message: BookingFailure.loadMessageOf(dayAsync.error!, '開始時刻'),
        actionLabel: '再試行',
        onAction: onRetry,
      );
    }
    final slots = loading ? known : dayAsync.requireValue;
    if (!loading && slots.isEmpty) {
      return const FcInlineNotice.neutral(
        message: 'この日は予約できる時刻がありません。別の日を選んでください。',
      );
    }
    return FcCard(
      child: BookingTimeGrid(
        slots: slots,
        selected: _slot,
        loading: loading,
        onSelect: _selectSlot,
      ),
    );
  }

  Widget _buildSlotCounts(BookingSlot slot) {
    return FcCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final count in const [1, 2]) ...[
            if (count > 1) const SizedBox(height: AppSpacing.sm),
            BookingChoiceTile(
              label: '$countコマ（${slot.unit.inMinutes * count}分）',
              selected: count == _slotCount,
              disabledReason: count > slot.maxSlots
                  ? 'この時刻からは${slot.maxSlots}コマまでです'
                  : null,
              onTap: () => setState(() => _slotCount = count),
            ),
          ],
        ],
      ),
    );
  }
}

/// 画面の枠（戻る・見出し）と、下に固定する確認バー。
/// バーは画面の高さの 6 割までにし、上の内容をいつでもスクロールできるようにする
class _BookingScaffold extends StatelessWidget {
  const _BookingScaffold({required this.child, this.confirmBar});

  final Widget child;
  final Widget? confirmBar;

  static const double _barMaxHeightFactor = 0.6;

  @override
  Widget build(BuildContext context) {
    final page = AppSpacing.pageHorizontalOf(context);
    final bar = confirmBar;
    return Scaffold(
      body: LayoutBuilder(
        builder: (context, constraints) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: SafeArea(
                bottom: bar == null,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(
                    top: AppSpacing.xs,
                    bottom: AppSpacing.xxl,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: page),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            FcButton.back(
                              label: '戻る',
                              onPressed: () => Navigator.of(context).maybePop(),
                            ),
                            const SizedBox(height: AppSpacing.sm),
                            const FcPageHeading(
                              title: '予約する',
                              bottomSpacing: AppSpacing.sm,
                            ),
                          ],
                        ),
                      ),
                      child,
                    ],
                  ),
                ),
              ),
            ),
            if (bar != null)
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: constraints.maxHeight * _barMaxHeightFactor,
                ),
                // カードがバーに重なって見えないよう、間に背景を見せる
                child: Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: bar,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 予約の完了表示
class BookingDoneView extends StatelessWidget {
  const BookingDoneView({
    super.key,
    required this.booking,
    required this.cancelDeadlineHours,
    required this.now,
  });

  final CreatedBooking booking;
  final int cancelDeadlineHours;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final page = AppSpacing.pageHorizontalOf(context);
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            page,
            AppSpacing.huge,
            page,
            AppSpacing.xxl,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                container: true,
                liveRegion: true,
                child: const FcPageHeading(title: '予約しました'),
              ),
              FcCard(
                child: BookingSummary(
                  startAt: booking.startAt,
                  endAt: booking.startAt
                      .add(Duration(minutes: booking.durationMinutes)),
                  lengthLabel: '${booking.durationMinutes}分',
                  cancelDeadlineHours: cancelDeadlineHours,
                  now: now,
                ),
              ),
              const SizedBox(height: AppSpacing.xxl),
              FcButton.block(
                label: '閉じる',
                onPressed: () => Navigator.of(context).maybePop(),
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

class _PreviewBookingRepository implements BookingRepository {
  @override
  Future<List<BookingSlot>> getAvailableSlots({
    required String trainerId,
    required DateTime date,
  }) async =>
      date.weekday == DateTime.sunday
          ? const []
          : [
              for (final slot in bookingPreviewSlots())
                BookingSlot(
                  startAt: slot.startAt.add(
                    date.difference(DateTime.utc(2027, 1, 5)),
                  ),
                  endAt: slot.endAt.add(
                    date.difference(DateTime.utc(2027, 1, 5)),
                  ),
                  maxSlots: slot.maxSlots,
                  reason: slot.reason,
                ),
            ];

  @override
  Future<CreatedBooking> createBooking({
    required DateTime startAt,
    required int slotCount,
  }) async =>
      (startAt: startAt, durationMinutes: 60 * slotCount);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _previewScreen({
  Brightness brightness = Brightness.light,
  double textScale = 1,
}) =>
    ProviderScope(
      overrides: [
        clockProvider.overrideWithValue(() => bookingPreviewNow),
        bookingRepositoryProvider
            .overrideWithValue(_PreviewBookingRepository()),
        bookingSettingsProvider.overrideWith(
          (ref) async => const BookingSettings(
            trainerId: 'trainer-1',
            sessionMinutes: 60,
            bufferMinutes: 0,
            cancelDeadlineHours: 24,
            windowWeeks: 4,
          ),
        ),
        upcomingSessionsProvider.overrideWith((ref) async => const []),
        pastSessionsProvider.overrideWith((ref) async => const []),
      ],
      child: bookingPreviewApp(
        const BookingScreen(),
        brightness: brightness,
        textScale: textScale,
        fullScreen: true,
      ),
    );

@Preview(name: 'BookingScreen - 通常')
Widget previewBookingScreen() => _previewScreen();

@Preview(name: 'BookingScreen - ダーク / 文字 1.35')
Widget previewBookingScreenDarkLarge() =>
    _previewScreen(brightness: Brightness.dark, textScale: 1.35);

@Preview(name: 'BookingDoneView')
Widget previewBookingDoneView() => bookingPreviewApp(
      BookingDoneView(
        booking: (startAt: DateTime.utc(2027, 1, 6, 1), durationMinutes: 60),
        cancelDeadlineHours: 24,
        now: bookingPreviewNow,
      ),
      fullScreen: true,
    );
