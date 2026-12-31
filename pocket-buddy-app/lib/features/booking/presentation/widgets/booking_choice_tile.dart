import 'package:flutter/material.dart';
import 'package:flutter/widget_previews.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:pocket_buddy/core/theme/app_colors.dart';
import 'package:pocket_buddy/core/theme/app_spacing.dart';
import 'package:pocket_buddy/core/theme/app_text_styles.dart';
import 'package:pocket_buddy/features/booking/presentation/widgets/booking_preview.dart';
import 'package:pocket_buddy/shared/widgets/fc/fc.dart';

/// 開始時刻・コマ数の選択肢 1 つ。
///
/// - 選べる: 控えめな面。選択中は actionFill の面とチェック
/// - 選べない（[disabledReason] あり）: 面なし・淡色の文字と、理由の文字
/// - 読み込み中（[loading]）: 同じ大きさのまま、文字を隠したスケルトン
class BookingChoiceTile extends StatelessWidget {
  const BookingChoiceTile({
    super.key,
    required this.label,
    this.semanticName,
    this.disabledReason,
    this.selected = false,
    this.loading = false,
    this.onTap,
  });

  final String label;

  /// 読み上げの名前（null なら [label]）
  final String? semanticName;

  /// 選べない理由。null なら選べる
  final String? disabledReason;
  final bool selected;
  final bool loading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final reason = disabledReason;
    final enabled = reason == null && !loading;

    final Color background;
    final Color foreground;
    if (loading) {
      background = colors.skeleton;
      foreground = Colors.transparent;
    } else if (!enabled) {
      background = Colors.transparent;
      foreground = colors.textSecondary;
    } else if (selected) {
      background = colors.actionFill;
      foreground = colors.onAction;
    } else {
      background = colors.surfaceSecondary;
      foreground = colors.textPrimary;
    }

    final face = Container(
      constraints:
          const BoxConstraints(minHeight: AppSizes.primaryButtonHeight),
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xs,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: background,
        borderRadius: AppRadius.inputRadius,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (selected && enabled) ...[
                Icon(LucideIcons.check, size: 14, color: foreground),
                const SizedBox(width: AppSpacing.xs),
              ],
              Flexible(
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: AppTextStyles.actionLabel(context).copyWith(
                    color: foreground,
                    fontFeatures: AppTextStyles.tabularFigures,
                  ),
                ),
              ),
            ],
          ),
          if (reason != null)
            Text(
              reason,
              textAlign: TextAlign.center,
              style: AppTextStyles.caption(context).copyWith(color: foreground),
            ),
        ],
      ),
    );

    // 読み込み中であることは、まわりの部品がまとめて読み上げる
    if (loading) return ExcludeSemantics(child: face);

    final name = semanticName ?? label;
    return FcPressable(
      onTap: onTap,
      enabled: enabled,
      selected: selected,
      semanticLabel: reason == null ? name : '$name、選べません、$reason',
      child: face,
    );
  }
}

// ============================================
// Previews
// ============================================

Widget _previewTiles() => FcCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          BookingChoiceTile(label: '10:00', onTap: () {}),
          const SizedBox(height: AppSpacing.sm),
          BookingChoiceTile(label: '10:30', selected: true, onTap: () {}),
          const SizedBox(height: AppSpacing.sm),
          const BookingChoiceTile(label: '× 11:00', disabledReason: '予約済'),
          const SizedBox(height: AppSpacing.sm),
          const BookingChoiceTile(label: '11:30', loading: true),
        ],
      ),
    );

@Preview(name: 'BookingChoiceTile - 各状態')
Widget previewBookingChoiceTile() => bookingPreviewApp(_previewTiles());

@Preview(name: 'BookingChoiceTile - ダーク')
Widget previewBookingChoiceTileDark() =>
    bookingPreviewApp(_previewTiles(), brightness: Brightness.dark);
