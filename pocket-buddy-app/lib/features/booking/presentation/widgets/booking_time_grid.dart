import 'package:flutter/material.dart';
import 'package:flutter/widget_previews.dart';
import 'package:pocket_buddy/core/theme/app_spacing.dart';
import 'package:pocket_buddy/features/booking/models/booking_slot.dart';
import 'package:pocket_buddy/features/booking/presentation/widgets/booking_choice_tile.dart';
import 'package:pocket_buddy/features/booking/presentation/widgets/booking_preview.dart';
import 'package:pocket_buddy/features/sessions/utils/session_formatting.dart';
import 'package:pocket_buddy/shared/utils/jst.dart';
import 'package:pocket_buddy/shared/widgets/fc/fc.dart';

/// 開始時刻のマス。選べない時刻には × と理由を出す。
///
/// 列数は、幅と文字の大きさから決める（文字拡大では列を減らし、マスの高さは中身に合わせる）。
/// [loading] の間は、[slots]（前に分かっていた候補）と同じ配置のスケルトンにして高さを保つ
class BookingTimeGrid extends StatelessWidget {
  const BookingTimeGrid({
    super.key,
    required this.slots,
    required this.onSelect,
    this.selected,
    this.loading = false,
  });

  final List<BookingSlot> slots;
  final BookingSlot? selected;
  final bool loading;
  final ValueChanged<BookingSlot> onSelect;

  /// 文字の大きさが標準のときの、マスの最小の幅
  static const double _minTileWidth = 72;
  static const int _maxColumns = 4;
  static const double _gap = AppSpacing.sm;

  @override
  Widget build(BuildContext context) {
    final minWidth = MediaQuery.textScalerOf(context).scale(_minTileWidth);

    final grid = LayoutBuilder(
      builder: (context, constraints) {
        final columns = ((constraints.maxWidth + _gap) / (minWidth + _gap))
            .floor()
            .clamp(1, _maxColumns);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < slots.length; i += columns) ...[
              if (i > 0) const SizedBox(height: _gap),
              // 同じ行のマスの高さを、理由のあるマスに揃える
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var j = i; j < i + columns; j++) ...[
                      if (j > i) const SizedBox(width: _gap),
                      Expanded(
                        child: j < slots.length
                            ? _buildTile(slots[j])
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );

    return loading ? Semantics(label: '読み込み中', child: grid) : grid;
  }

  Widget _buildTile(BookingSlot slot) {
    final time = formatSessionTimeDisplay(toJst(slot.startAt));
    return BookingChoiceTile(
      key: ValueKey(slot.startAt),
      label: slot.isAvailable ? time : '× $time',
      semanticName: slot.isAvailable ? '$time、予約できます' : time,
      disabledReason: slot.reason?.label,
      selected: slot.startAt == selected?.startAt,
      loading: loading,
      onTap: () => onSelect(slot),
    );
  }
}

// ============================================
// Previews
// ============================================

Widget _previewGrid({bool loading = false}) {
  final slots = bookingPreviewSlots();
  return FcCard(
    child: BookingTimeGrid(
      slots: slots,
      selected: slots[1],
      loading: loading,
      onSelect: (_) {},
    ),
  );
}

@Preview(name: 'BookingTimeGrid - 通常')
Widget previewBookingTimeGrid() => bookingPreviewApp(_previewGrid());

@Preview(name: 'BookingTimeGrid - ダーク')
Widget previewBookingTimeGridDark() =>
    bookingPreviewApp(_previewGrid(), brightness: Brightness.dark);

@Preview(name: 'BookingTimeGrid - 読込中')
Widget previewBookingTimeGridLoading() =>
    bookingPreviewApp(_previewGrid(loading: true));

@Preview(name: 'BookingTimeGrid - 文字拡大 2.0')
Widget previewBookingTimeGridLargeText() =>
    bookingPreviewApp(_previewGrid(), textScale: 2);
