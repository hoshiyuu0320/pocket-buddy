import 'package:flutter/material.dart';
import 'package:flutter/widget_previews.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:pocket_buddy/core/providers/clock_provider.dart';
import 'package:pocket_buddy/core/theme/app_colors.dart';
import 'package:pocket_buddy/core/theme/app_spacing.dart';
import 'package:pocket_buddy/core/theme/app_text_styles.dart';
import 'package:pocket_buddy/features/booking/data/booking_repository.dart';
import 'package:pocket_buddy/features/booking/models/booking_failure.dart';
import 'package:pocket_buddy/features/booking/models/booking_settings.dart';
import 'package:pocket_buddy/features/booking/presentation/widgets/booking_preview.dart';
import 'package:pocket_buddy/features/booking/providers/booking_providers.dart';
import 'package:pocket_buddy/features/booking/utils/booking_dates.dart';
import 'package:pocket_buddy/features/quick_record/presentation/widgets/record_write_feedback.dart'
    show showRecordToast;
import 'package:pocket_buddy/features/sessions/models/session_model.dart';
import 'package:pocket_buddy/features/sessions/providers/sessions_provider.dart';
import 'package:pocket_buddy/features/sessions/utils/session_formatting.dart';
import 'package:pocket_buddy/shared/utils/jst.dart';
import 'package:pocket_buddy/shared/widgets/fc/fc.dart';

/// セッション詳細（今後のセッションの「詳細」から開く）。内容の確認と、予約のキャンセル。
///
/// 期限はサーバーの判定が正。画面を開いたまま期限を過ぎたときは、cancel_booking の拒否を
/// 受けて期限後の表示に替える。日付・時刻は JST
class SessionDetailScreen extends ConsumerStatefulWidget {
  const SessionDetailScreen({
    super.key,
    required this.session,
    this.onConsult,
  });

  /// 開いたときの内容。一覧を取り直したら、新しいほうを表示する
  final SessionModel session;

  /// 「チャットで相談」。draft はメッセージ入力欄に入れる定型文。
  /// この画面を閉じるのも呼び出し側の責務。null なら出さない
  final void Function(String draft)? onConsult;

  @override
  ConsumerState<SessionDetailScreen> createState() =>
      _SessionDetailScreenState();
}

class _SessionDetailScreenState extends ConsumerState<SessionDetailScreen> {
  /// この画面でキャンセルしたあとの内容（一覧の取り直しを待たずに出す）
  SessionModel? _cancelled;

  /// サーバーが期限切れと判定した開始時刻（日時が変われば、判定し直す）
  DateTime? _refusedStart;

  /// 確認ダイアログを開いてからキャンセルが終わるまで。二重に始めない
  bool _busy = false;
  bool _submitting = false;
  String? _failureMessage;

  Future<void> _cancel(SessionModel session, DateTime now) async {
    if (_busy) return;
    _busy = true;
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (_) => _CancelDialog(session: session, now: now),
      );
      if (!mounted || confirmed != true) return;
      setState(() {
        _submitting = true;
        _failureMessage = null;
      });
      await _submit(session);
    } finally {
      _busy = false;
    }
  }

  Future<void> _submit(SessionModel session) async {
    CancelledBooking? result;
    BookingFailure? failure;
    try {
      result =
          await ref.read(bookingRepositoryProvider).cancelBooking(session.id);
    } on BookingFailure catch (e) {
      failure = e;
    }
    if (!mounted) return;

    if (failure == null ||
        failure.kind == BookingFailureKind.cancelUnconfirmed ||
        failure.kind == BookingFailureKind.sessionChanged) {
      ref.invalidate(upcomingSessionsProvider);
      ref.invalidate(pastSessionsProvider);
    }
    setState(() {
      _submitting = false;
      if (result != null) {
        _cancelled = session.asCancelled(
          cancelledBy: result.cancelledBy,
          cancelledAt: result.cancelledAt,
        );
      } else if (failure?.kind == BookingFailureKind.cancelDeadlinePassed) {
        // 案内は期限後の表示が出す
        _refusedStart = session.sessionDate;
      } else {
        _failureMessage = failure?.message;
      }
    });
    if (result != null) {
      showRecordToast(ScaffoldMessenger.of(context), '予約をキャンセルしました');
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = ref.watch(clockProvider)();
    final latest = ref
        .watch(upcomingSessionsProvider)
        .valueOrNull
        ?.where((session) => session.id == widget.session.id)
        .firstOrNull;
    final session = _cancelled ?? latest ?? widget.session;

    final message = _failureMessage;
    final page = AppSpacing.pageHorizontalOf(context);
    return PopScope(
      canPop: !_submitting,
      child: Scaffold(
        body: SafeArea(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              page,
              AppSpacing.xs,
              page,
              AppSpacing.xxl,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: FcButton.back(
                    label: '戻る',
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                const FcPageHeading(title: 'セッションの詳細'),
                _SessionSummaryCard(session: session, now: now),
                if (message != null) ...[
                  const SizedBox(height: AppSpacing.cardGap),
                  FcInlineNotice.error(message: message),
                ],
                if (_isCancellable(session, now)) ...[
                  const SizedBox(height: AppSpacing.cardGap),
                  _buildCancellation(session, now),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 開始前の、予定・確定のセッションか（期限は別に見る）
  static bool _isCancellable(SessionModel session, DateTime now) =>
      now.isBefore(session.sessionDate) &&
      (session.statusType == SessionStatus.scheduled ||
          session.statusType == SessionStatus.confirmed);

  Widget _buildCancellation(SessionModel session, DateTime now) {
    if (_refusedStart == session.sessionDate) {
      return _buildDeadlinePassed(session, now);
    }

    final settingsAsync = ref.watch(bookingSettingsProvider);
    final settings = settingsAsync.valueOrNull;
    if (settings == null) {
      if (settingsAsync.hasError && !settingsAsync.isLoading) {
        return FcInlineNotice.error(
          message: BookingFailure.loadMessageOf(
            settingsAsync.error!,
            'キャンセルの期限',
          ),
          actionLabel: '再試行',
          onAction: () => retryBookingSettings(ref),
        );
      }
      return Semantics(
        label: '読み込み中',
        child: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FcSkeleton.line(width: 220),
            SizedBox(height: AppSpacing.md),
            FcSkeleton(
              height: AppSizes.minTouch,
              radius: AppRadius.button,
            ),
          ],
        ),
      );
    }

    final deadline =
        cancelDeadlineOf(session.sessionDate, settings.cancelDeadlineHours);
    if (now.isAfter(deadline)) return _buildDeadlinePassed(session, now);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          cancelDeadlineText(deadline, now: now),
          style: AppTextStyles.supplement(context),
        ),
        const SizedBox(height: AppSpacing.md),
        FcButton.pill(
          label: '予約をキャンセル',
          icon: LucideIcons.calendarX,
          iconPosition: FcIconPosition.start,
          quiet: true,
          expand: true,
          loading: _submitting,
          loadingLabel: 'キャンセルしています…',
          onPressed: () => _cancel(session, now),
        ),
      ],
    );
  }

  Widget _buildDeadlinePassed(SessionModel session, DateTime now) {
    final consult = widget.onConsult;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FcInlineNotice.neutral(
          message: BookingFailureKind.cancelDeadlinePassed.message,
        ),
        if (consult != null) ...[
          const SizedBox(height: AppSpacing.md),
          FcButton.block(
            label: 'チャットで相談',
            icon: LucideIcons.messageCircle,
            iconPosition: FcIconPosition.start,
            onPressed: () => consult(
              buildSessionConsultDraft(
                formatSessionDateTime(
                  toJst(session.sessionDate),
                  now: toJst(now),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// 日時・長さ・種別・ステータスと、キャンセルの記録
class _SessionSummaryCard extends StatelessWidget {
  const _SessionSummaryCard({required this.session, required this.now});

  final SessionModel session;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final typeLabel = sessionTypeLabel(session.sessionType);
    final cancellation = sessionCancellationLabel(session, now: now);
    return FcCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            formatJstRange(session.sessionDate, session.endTime, now: now),
            style: AppTextStyles.sectionHeading(context)
                .copyWith(fontFeatures: AppTextStyles.tabularFigures),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            [
              '${session.durationMinutes}分',
              if (typeLabel != null) typeLabel,
              session.statusLabel,
            ].join(' · '),
            style: AppTextStyles.supplement(context),
          ),
          if (cancellation != null)
            Text(cancellation, style: AppTextStyles.supplement(context)),
        ],
      ),
    );
  }
}

class _CancelDialog extends StatelessWidget {
  const _CancelDialog({required this.session, required this.now});

  final SessionModel session;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return AlertDialog(
      scrollable: true,
      title: const Text('予約をキャンセルしますか？'),
      content: Text(
        formatJstRange(session.sessionDate, session.endTime, now: now),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(
            '予約を残す',
            style: TextStyle(color: colors.textSecondary),
          ),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text('キャンセルする', style: TextStyle(color: colors.error)),
        ),
      ],
    );
  }
}

// ============================================
// Previews
// ============================================

Widget _previewDetail({
  SessionStatus status = SessionStatus.confirmed,
  int cancelDeadlineHours = 12,
  Brightness brightness = Brightness.light,
}) {
  final now = bookingPreviewNow;
  final cancelled = status == SessionStatus.cancelled;
  return ProviderScope(
    overrides: [
      clockProvider.overrideWithValue(() => now),
      upcomingSessionsProvider.overrideWith((ref) async => const []),
      bookingSettingsProvider.overrideWith(
        (ref) async => BookingSettings(
          trainerId: 'trainer-1',
          sessionMinutes: 60,
          bufferMinutes: 0,
          cancelDeadlineHours: cancelDeadlineHours,
          windowWeeks: 4,
        ),
      ),
    ],
    child: bookingPreviewApp(
      SessionDetailScreen(
        session: SessionModel(
          id: 'preview',
          trainerId: 'trainer-1',
          clientId: 'client-1',
          sessionDate: DateTime.utc(2027, 1, 5, 1),
          durationMinutes: 60,
          status: status.name,
          sessionType: 'パーソナルトレーニング',
          cancelledBy: cancelled ? 'client' : null,
          cancelledAt: cancelled ? now : null,
          createdAt: now,
          updatedAt: now,
        ),
        onConsult: (_) {},
      ),
      brightness: brightness,
      fullScreen: true,
    ),
  );
}

@Preview(name: 'SessionDetailScreen - 期限内')
Widget previewSessionDetailScreen() => _previewDetail();

@Preview(name: 'SessionDetailScreen - 期限後・ダーク')
Widget previewSessionDetailScreenPastDeadline() =>
    _previewDetail(cancelDeadlineHours: 24, brightness: Brightness.dark);

@Preview(name: 'SessionDetailScreen - キャンセル済み')
Widget previewSessionDetailScreenCancelled() =>
    _previewDetail(status: SessionStatus.cancelled);
