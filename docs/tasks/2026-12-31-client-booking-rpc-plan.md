# クライアント予約 Phase B-1（#151）— RPC の仕様

対象: migration・RPC・SQL テスト・Web（Studio）の重なり検証。
対象外: モバイルの画面C（B-2）、通知（C）、承認フロー（#153）、予約変更（#152）。

## 決定事項（2026-12-31 オーナー確定）

1. 受付締切は開始の3時間前まで（固定）
2. 1回の予約は2コマまで
3. キャンセル期限を過ぎたら、クライアントはアプリからキャンセルできない（RPC が理由付きで拒否）。チケットの扱いは後で決める
4. トレーナーへの通知は Web Push とチャットの自動メッセージを併用（Phase C）
5. セッション種別は選ばせず `パーソナルトレーニング` に固定

## 共通の決まり

- 日付・時刻は JST（`Asia/Tokyo`）の暦で判定する
- その日の稼働 = (基本パターン − off) ∪ custom。終日 off は custom も消す。`is_available = false` の行は使わない。
  時刻は Studio の表示（`rowsToSlots` / `resolveDayEffective`）と同じく、30分の外側へ丸める
- 予約は1つの連続した稼働区間・1つの暦日に収まること（日をまたがない）
- 重なりの相手は、同じトレーナーの `scheduled` / `confirmed` のセッション。前後に `booking_buffer_minutes` を空ける。
  条件は「相手の開始 < 自分の終了 + バッファ かつ 相手の終了 > 自分の開始 − バッファ」
- 受付期間は、今日（JST）から `booking_window_weeks * 7` 日後まで（その日を含む。設定画面の説明文と同じ）

## 1. sessions の列

| 列 | 型 | 内容 |
|---|---|---|
| `cancelled_by` | text NULL、CHECK IN ('client','trainer') | キャンセルした側 |
| `cancelled_at` | timestamptz NULL | キャンセルした日時 |
| `cancel_reason` | text NULL、CHECK 500文字以内 | `cancel_booking` の理由（受け取った理由を捨てないために追加） |

既存の行は NULL のまま。

## 2. 重なり検証はトリガー1か所に置く

`sessions` の BEFORE INSERT OR UPDATE OF session_date, duration_minutes, status, trainer_id の行トリガー `enforce_session_no_overlap()`。
`create_booking`、Studio の手動作成・繰り返し作成・編集・D&D、`/api/workout-assignments` の全経路が同じ検証を通る。

- 検証するのは、書き込み後が scheduled / confirmed で、次のどれかに当たるとき
  - INSERT
  - session_date / duration_minutes / trainer_id が実際に変わった
  - scheduled / confirmed 以外から戻った
- それ以外（既存の重なった行のメモ編集・完了・キャンセルなど）は止めない
- `pg_advisory_xact_lock` を「トレーナー + JST の日付」で取ってから調べる。バッファを含めた範囲が日をまたぐときは、触れる日付を昇順に全部取る（異常に長い duration でロックが増えすぎないよう、先頭3日で打ち切る）
- SECURITY INVOKER にする。RLS の WITH CHECK は BEFORE トリガーの後に評価されるので、DEFINER だと、他人の trainer_id で INSERT して空き状況を探れてしまう
- 重なれば `SESSION_OVERLAP`（P0001）。DETAIL は書き込もうとした開始時刻（JST、`YYYY-MM-DD HH24:MI`）だけ。相手の情報は出さない
- cancelled に変わったら、NULL の `cancelled_at` に now() を、NULL の `cancelled_by` に、呼び出し元が担当トレーナーなら 'trainer' を入れる（Studio からのキャンセルも記録するため）。cancelled から戻ったら3列を NULL に戻す
  （最初から cancelled で INSERT した行には入れない。service_role のキャンセルは `cancelled_by` が NULL のまま）

稼働枠・受付期間・締切は、手動作成には適用しない（トレーナーの裁量）。

## 3. get_available_slots(p_trainer_id uuid, p_date date)

SECURITY DEFINER / STABLE。呼び出し元が `p_trainer_id` の担当クライアントでなければ `BOOKING_FORBIDDEN`（42501）。

返す列（start_at 順）:

| 列 | 内容 |
|---|---|
| `start_at` timestamptz | 開始時刻 |
| `end_at` timestamptz | 1コマ予約した場合の終了 |
| `available` boolean | 1コマ以上予約できるか |
| `max_slots` integer | ここから取れるコマ数（0〜2） |
| `reason` text | 不可の理由。予約できるなら NULL |

`reason`: `off`（休み） > `booked`（予約済） > `buffer`（準備） > `closed`（受付締切後・受付期間外・過去）の順で最初に当たるもの。

候補の開始時刻:

- 基本パターン ∪ custom の各区間の先頭から30分刻み
- 加えて、既存セッションの終了 + バッファ（5分単位に切り上げ）。設定画面の「9:00–10:00 の次は 10:15 開始」に合わせる
- 1コマが基本パターン ∪ custom に収まらない候補は返さない。収まるが off に当たるものは `off` で返す

## 4. create_booking(p_start_at timestamptz, p_slot_count integer DEFAULT 1)

SECURITY DEFINER。クライアントは `auth.uid()`、トレーナーは `clients.trainer_id` から決める。次の順で検証する。

| エラー | 条件 |
|---|---|
| `BOOKING_FORBIDDEN`（42501） | 未ログイン・クライアントではない |
| `BOOKING_NO_TRAINER` | 担当トレーナーがいない |
| `BOOKING_INVALID_SLOT_COUNT` | 1〜2 以外・NULL |
| `BOOKING_INVALID_START` | NULL・無限大・5分単位でない |
| `BOOKING_TOO_LATE` | 開始まで3時間未満（過去を含む。ちょうど3時間は可） |
| `BOOKING_OUT_OF_WINDOW` | 受付期間より先 |
| `BOOKING_OUTSIDE_HOURS` | 稼働枠に収まらない |
| `SESSION_OVERLAP` | 既存セッション（バッファ込み）と重なる。INSERT のトリガーがロックを取ってから判定 |

成功すると `status = 'confirmed'`、`duration_minutes = booking_session_minutes × コマ数` で INSERT し、
`id, trainer_id, client_id, session_date, duration_minutes, status, session_type` を1行返す。
クライアント用の INSERT ポリシーは作らない。

## 5. cancel_booking(p_session_id uuid, p_reason text DEFAULT NULL)

SECURITY DEFINER。行を FOR UPDATE で取ってから検証する。

| エラー | 条件 |
|---|---|
| `BOOKING_FORBIDDEN`（42501） | 未ログイン |
| `BOOKING_NOT_FOUND` | 存在しない、または本人でも担当トレーナーでもない（どちらかは区別させない） |
| `BOOKING_NOT_CANCELLABLE` | scheduled / confirmed ではない |
| `BOOKING_CANCEL_DEADLINE_PASSED` | クライアントで、開始まで `booking_cancel_deadline_hours` 時間未満（ちょうどは可）。DETAIL に期限の時間数 |
| `BOOKING_INVALID_REASON` | 理由が500文字を超える |

理由は前後の空白を除き、空なら NULL。`id, status, cancelled_by, cancelled_at` を1行返す。トレーナーに期限は無い。
チケットの残数には触れない。

## 権限

RPC 3本は `search_path = ''`、EXECUTE は authenticated だけ（PUBLIC / anon / service_role から剥がす）。
内部の補助関数とトリガー関数は、どのロールにも EXECUTE を付けない。
エラーは MESSAGE をコード（識別用に固定）、DETAIL を日本語の説明にする（期限・重なりは上記のとおり）。
