-- =============================================================================
-- Migration: client_booking_rpc
-- クライアント予約 Phase B-1（#151）: 空き枠の取得・予約・キャンセルの RPC と、セッションの重なり検証
--
-- 仕様: docs/tasks/2026-12-31-client-booking-rpc-plan.md
-- テスト: supabase/tests/client_booking_rpc_test.sql
--
-- 変更:
--   1. sessions に cancelled_by / cancelled_at / cancel_reason を足す（既存の行は NULL のまま）
--   2. トリガー enforce_session_no_overlap: 同じトレーナーの scheduled / confirmed の重なりを
--      SESSION_OVERLAP で拒否し、キャンセルの記録も埋める。書き込みの全経路に効く
--   3. 内部関数 booking_day_hours: その日の稼働（RPC 2本で共用）
--   4. RPC get_available_slots / create_booking / cancel_booking（EXECUTE は authenticated だけ）
--
-- 影響範囲:
--   - Studio の作成・編集・D&D・繰り返し作成と /api/workout-assignments も、重なると SESSION_OVERLAP になる。
--     既に重なっている行は、日時・長さ・担当を変えない限り今までどおり更新できる
--   - sessions の RLS ポリシーと GRANT は変えない。クライアントは引き続きテーブルを直接読み書きできない
--   - get_my_sessions の戻り列は変えない（新しい3列は返さない）
--
-- エラー: MESSAGE は識別用の固定コード、DETAIL は日本語の説明。
--   SESSION_OVERLAP の DETAIL は開始時刻、BOOKING_CANCEL_DEADLINE_PASSED の DETAIL は期限の時間数だけを入れる
--
-- 冪等性: 再実行しても結果が変わらない（IF NOT EXISTS / CREATE OR REPLACE / 制約は名前で有無を見る）
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. sessions の列
-- -----------------------------------------------------------------------------
ALTER TABLE public.sessions
  ADD COLUMN IF NOT EXISTS cancelled_by text,
  ADD COLUMN IF NOT EXISTS cancelled_at timestamptz,
  ADD COLUMN IF NOT EXISTS cancel_reason text;

DO $$
DECLARE
  r record;
BEGIN
  FOR r IN
    SELECT * FROM (VALUES
      ('sessions_cancelled_by_check', 'CHECK (cancelled_by IN (''client'', ''trainer''))'),
      ('sessions_cancel_reason_check', 'CHECK (char_length(cancel_reason) <= 500)')
    ) AS t(conname, def)
  LOOP
    IF NOT EXISTS (
      SELECT 1 FROM pg_constraint
       WHERE conrelid = 'public.sessions'::regclass
         AND conname = r.conname
    ) THEN
      EXECUTE format('ALTER TABLE public.sessions ADD CONSTRAINT %I %s', r.conname, r.def);
    END IF;
  END LOOP;
END $$;

COMMENT ON COLUMN public.sessions.cancelled_by IS
  'キャンセルした側（client / trainer）。キャンセルでない行、記録を始める前の行、service_role でのキャンセルは NULL';
COMMENT ON COLUMN public.sessions.cancelled_at IS
  'キャンセルした日時。NULL のままキャンセルするとトリガーが now() を入れる';
COMMENT ON COLUMN public.sessions.cancel_reason IS
  'cancel_booking で受け取ったキャンセルの理由（500文字以内）';

-- -----------------------------------------------------------------------------
-- 2. 重なり検証とキャンセルの記録
--
--    SECURITY INVOKER の理由: RLS の WITH CHECK は BEFORE トリガーの後に評価される。DEFINER だと、
--    他人の trainer_id で INSERT したときの SESSION_OVERLAP の有無で空き状況を探れてしまう。
--    INVOKER なら他人のセッションは見えず、RLS の拒否だけが返る。
--    呼び出しロールは内部関数を実行できないので、必要な処理はこの中に直接書く。
--
--    VOLATILE の理由: 文ごとに新しいスナップショットを取るので（READ COMMITTED）、ロックを待つ間に
--    commit された行も、同じ INSERT 文で先に入れた行も見える。
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.enforce_session_no_overlap()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY INVOKER
SET search_path = ''
AS $$
DECLARE
  v_buffer interval;
  v_from   timestamptz;
  v_to     timestamptz;
  v_day    date;
  v_last   date;
BEGIN
  IF TG_OP = 'UPDATE' THEN
    IF NEW.status = 'cancelled' AND OLD.status <> 'cancelled' THEN
      NEW.cancelled_at := coalesce(NEW.cancelled_at, now());
      IF NEW.cancelled_by IS NULL AND auth.uid() = NEW.trainer_id THEN
        NEW.cancelled_by := 'trainer';
      END IF;
    ELSIF OLD.status = 'cancelled' AND NEW.status <> 'cancelled' THEN
      NEW.cancelled_by := NULL;
      NEW.cancelled_at := NULL;
      NEW.cancel_reason := NULL;
    END IF;

    -- 日時・長さ・担当が変わらず、有効な状態に戻るのでもなければ検証しない
    -- （既に重なっている行のメモ編集・完了などを止めないため）
    IF OLD.status IN ('scheduled', 'confirmed')
       AND NEW.session_date IS NOT DISTINCT FROM OLD.session_date
       AND NEW.duration_minutes IS NOT DISTINCT FROM OLD.duration_minutes
       AND NEW.trainer_id IS NOT DISTINCT FROM OLD.trainer_id THEN
      RETURN NEW;
    END IF;
  END IF;

  IF NEW.status NOT IN ('scheduled', 'confirmed') THEN
    RETURN NEW;
  END IF;

  SELECT make_interval(mins => t.booking_buffer_minutes)
    INTO v_buffer
    FROM public.trainers t
   WHERE t.id = NEW.trainer_id;
  v_buffer := coalesce(v_buffer, interval '0');

  v_from := NEW.session_date - v_buffer;
  v_to := NEW.session_date + make_interval(mins => NEW.duration_minutes) + v_buffer;

  -- バッファ込みの範囲が触れる日付（JST）を、デッドロックしないよう昇順にロックする。
  -- 長すぎる duration でロックが増えすぎないよう、先頭3日で打ち切る
  v_day := (v_from AT TIME ZONE 'Asia/Tokyo')::date;
  v_last := (v_to AT TIME ZONE 'Asia/Tokyo')::date;
  FOR i IN 0..2 LOOP
    EXIT WHEN v_day + i > v_last;
    PERFORM pg_advisory_xact_lock(
      hashtextextended('session_overlap:' || NEW.trainer_id::text || ':' || (v_day + i)::text, 0));
  END LOOP;

  -- ロックを取った後の、別の文で調べる（上の VOLATILE の理由）
  IF EXISTS (
    SELECT 1
      FROM public.sessions s
     WHERE s.trainer_id = NEW.trainer_id
       AND s.id IS DISTINCT FROM NEW.id
       AND s.status IN ('scheduled', 'confirmed')
       AND s.session_date < v_to
       AND s.session_date + make_interval(mins => s.duration_minutes) > v_from
  ) THEN
    -- 相手のセッションの情報は出さない
    RAISE EXCEPTION USING
      ERRCODE = 'P0001',
      MESSAGE = 'SESSION_OVERLAP',
      DETAIL = to_char(NEW.session_date AT TIME ZONE 'Asia/Tokyo', 'YYYY-MM-DD HH24:MI');
  END IF;

  RETURN NEW;
END;
$$;

COMMENT ON FUNCTION public.enforce_session_no_overlap() IS
  'sessions のトリガー関数。同じトレーナーの scheduled / confirmed が booking_buffer_minutes 込みで重なる'
  '書き込みを SESSION_OVERLAP（P0001）で拒否し、cancelled_by / cancelled_at を記録する。'
  'RLS で見えない予定の有無を漏らさないよう SECURITY INVOKER にしている';

CREATE OR REPLACE TRIGGER enforce_session_no_overlap
  BEFORE INSERT OR UPDATE OF session_date, duration_minutes, status, trainer_id
  ON public.sessions
  FOR EACH ROW
  EXECUTE FUNCTION public.enforce_session_no_overlap();

-- -----------------------------------------------------------------------------
-- 3. その日の稼働（内部用）
--    範囲は JST 0時からの分 [0, 1440)。30分の外側へ丸める。
--    Studio の rowsToSlots（grid.ts）/ resolveDayEffective（exceptions.ts）と同じ計算
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.booking_day_hours(
  p_trainer_id uuid,
  p_date date,
  OUT listed int4multirange,
  OUT effective int4multirange
)
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = ''
AS $$
DECLARE
  v_base    int4multirange;
  v_off     int4multirange;
  v_custom  int4multirange;
  v_all_off boolean;
BEGIN
  -- time '24:00' の epoch は 86400 秒なので、そのまま 1440 分になる
  SELECT range_agg(int4range(
           (floor(extract(epoch FROM ts.start_time) / 1800) * 30)::integer,
           (ceil(extract(epoch FROM ts.end_time) / 1800) * 30)::integer))
    INTO v_base
    FROM public.trainer_schedules ts
   WHERE ts.trainer_id = p_trainer_id
     AND ts.day_of_week = extract(dow FROM p_date)::integer  -- どちらも 0 = 日曜
     AND ts.is_available;

  SELECT range_agg(x.r) FILTER (WHERE x.kind = 'off'),
         range_agg(x.r) FILTER (WHERE x.kind = 'custom'),
         bool_or(x.kind = 'off' AND x.r IS NULL)
    INTO v_off, v_custom, v_all_off
    FROM (
      SELECT e.kind,
             CASE WHEN e.start_time IS NOT NULL THEN int4range(
               (floor(extract(epoch FROM e.start_time) / 1800) * 30)::integer,
               (ceil(extract(epoch FROM e.end_time) / 1800) * 30)::integer) END AS r
        FROM public.trainer_schedule_exceptions e
       WHERE e.trainer_id = p_trainer_id
         AND e.exception_date = p_date
    ) AS x;

  v_base := coalesce(v_base, '{}');
  v_custom := coalesce(v_custom, '{}');
  listed := v_base + v_custom;
  effective := CASE
    WHEN v_all_off THEN '{}'::int4multirange
    ELSE (v_base - coalesce(v_off, '{}')) + v_custom
  END;
END;
$$;

COMMENT ON FUNCTION public.booking_day_hours(uuid, date) IS
  '内部用。トレーナーのその日の稼働を、JST 0時からの分の範囲で返す。'
  'listed = 基本パターン ∪ custom（空き枠の候補を並べる範囲）、'
  'effective = (基本パターン − off) ∪ custom（予約できる範囲。終日 off なら空）';

-- -----------------------------------------------------------------------------
-- 4. get_available_slots
--    SECURITY DEFINER の理由: クライアントは sessions を直接読めない。
--    担当クライアントかどうかを本文で確かめ、返すのは時刻と可否だけにする
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_available_slots(
  p_trainer_id uuid,
  p_date date
)
RETURNS TABLE (
  start_at timestamptz,
  end_at timestamptz,
  available boolean,
  max_slots integer,
  reason text
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_session   integer;
  v_buffer    integer;
  v_weeks     integer;
  v_listed    int4multirange;
  v_effective int4multirange;
  v_midnight  timestamptz;
  v_in_window boolean;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.clients c
     WHERE c.client_id = auth.uid()
       AND c.trainer_id = p_trainer_id
  ) THEN
    RAISE EXCEPTION USING
      ERRCODE = '42501',
      MESSAGE = 'BOOKING_FORBIDDEN',
      DETAIL = '担当トレーナーの空き枠だけを取得できます';
  END IF;

  IF p_date IS NULL OR NOT isfinite(p_date) THEN
    RETURN;
  END IF;

  SELECT t.booking_session_minutes, t.booking_buffer_minutes, t.booking_window_weeks
    INTO v_session, v_buffer, v_weeks
    FROM public.trainers t
   WHERE t.id = p_trainer_id;

  SELECT h.listed, h.effective
    INTO v_listed, v_effective
    FROM public.booking_day_hours(p_trainer_id, p_date) h;

  v_midnight := p_date::timestamp AT TIME ZONE 'Asia/Tokyo';
  v_in_window := p_date <= (now() AT TIME ZONE 'Asia/Tokyo')::date + v_weeks * 7;

  RETURN QUERY
  WITH busy AS (
    SELECT s.session_date AS s_from,
           s.session_date + make_interval(mins => s.duration_minutes) AS s_to
      FROM public.sessions s
     WHERE s.trainer_id = p_trainer_id
       AND s.status IN ('scheduled', 'confirmed')
  ),
  candidates AS (
    -- 各区間の先頭から30分刻み
    SELECT g.m
      FROM unnest(v_listed) AS r(span)
     CROSS JOIN LATERAL generate_series(lower(r.span), upper(r.span) - v_session, 30) AS g(m)
    UNION
    -- 既存セッションの終了 + バッファ（5分単位に切り上げ）
    SELECT (ceil(extract(epoch FROM b.s_to - v_midnight) / 300) * 5)::integer + v_buffer
      FROM busy b
     WHERE b.s_to >= v_midnight - interval '1 day'
       AND b.s_to < v_midnight + interval '1 day'
  ),
  slots AS (
    SELECT c.m,
           v_midnight + make_interval(mins => c.m) AS s_start,
           v_midnight + make_interval(mins => c.m + v_session) AS s_end
      FROM candidates c
     WHERE v_listed @> int4range(c.m, c.m + v_session)
  ),
  judged AS (
    SELECT sl.m, sl.s_start, sl.s_end,
           CASE
             WHEN NOT v_effective @> int4range(sl.m, sl.m + v_session) THEN 'off'
             WHEN EXISTS (
               SELECT 1 FROM busy b
                WHERE b.s_from < sl.s_end AND b.s_to > sl.s_start
             ) THEN 'booked'
             WHEN EXISTS (
               SELECT 1 FROM busy b
                WHERE b.s_from < sl.s_end + make_interval(mins => v_buffer)
                  AND b.s_to > sl.s_start - make_interval(mins => v_buffer)
             ) THEN 'buffer'
             WHEN NOT v_in_window OR sl.s_start < now() + interval '3 hours' THEN 'closed'
           END AS why
      FROM slots sl
  )
  SELECT j.s_start,
         j.s_end,
         j.why IS NULL,
         CASE
           WHEN j.why IS NOT NULL THEN 0
           WHEN v_effective @> int4range(j.m, j.m + v_session * 2)
                AND NOT EXISTS (
                  SELECT 1 FROM busy b
                   WHERE b.s_from < j.s_end + make_interval(mins => v_session + v_buffer)
                     AND b.s_to > j.s_start - make_interval(mins => v_buffer)
                ) THEN 2
           ELSE 1
         END,
         j.why
    FROM judged j
   ORDER BY j.s_start;
END;
$$;

COMMENT ON FUNCTION public.get_available_slots(uuid, date) IS
  '担当トレーナーの、その日（JST）の予約の候補と可否を返す。担当クライアント以外は BOOKING_FORBIDDEN（42501）。'
  'max_slots はそこから取れるコマ数（0〜2）。reason は off / booked / buffer / closed（予約できるなら NULL）。'
  '仕様: docs/tasks/2026-12-31-client-booking-rpc-plan.md';

-- -----------------------------------------------------------------------------
-- 5. create_booking
--    SECURITY DEFINER の理由: クライアント用の INSERT ポリシーを作らず、検証を通る経路をここだけにする
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.create_booking(
  p_start_at timestamptz,
  p_slot_count integer DEFAULT 1
)
RETURNS TABLE (
  id uuid,
  trainer_id uuid,
  client_id uuid,
  session_date timestamptz,
  duration_minutes integer,
  status text,
  session_type text
)
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
#variable_conflict use_column
DECLARE
  v_client_id  uuid := auth.uid();
  v_trainer_id uuid;
  v_session    integer;
  v_weeks      integer;
  v_local      timestamp;
  v_minute     integer;
  v_duration   integer;
  v_effective  int4multirange;
BEGIN
  SELECT c.trainer_id INTO v_trainer_id
    FROM public.clients c
   WHERE c.client_id = v_client_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION USING
      ERRCODE = '42501',
      MESSAGE = 'BOOKING_FORBIDDEN',
      DETAIL = 'クライアントとしてログインしてください';
  END IF;

  -- clients.trainer_id は今は NOT NULL。NULL を許すようになったときのための検証
  IF v_trainer_id IS NULL THEN
    RAISE EXCEPTION USING
      MESSAGE = 'BOOKING_NO_TRAINER',
      DETAIL = '担当トレーナーがいません';
  END IF;

  IF p_slot_count IS NULL OR p_slot_count NOT BETWEEN 1 AND 2 THEN
    RAISE EXCEPTION USING
      MESSAGE = 'BOOKING_INVALID_SLOT_COUNT',
      DETAIL = '1回に予約できるのは2コマまでです';
  END IF;

  IF p_start_at IS NULL OR NOT isfinite(p_start_at)
     OR extract(epoch FROM p_start_at) % 300 <> 0 THEN
    RAISE EXCEPTION USING
      MESSAGE = 'BOOKING_INVALID_START',
      DETAIL = '開始時刻は5分単位で指定してください';
  END IF;

  IF p_start_at < now() + interval '3 hours' THEN
    RAISE EXCEPTION USING
      MESSAGE = 'BOOKING_TOO_LATE',
      DETAIL = '予約は開始の3時間前までです';
  END IF;

  SELECT t.booking_session_minutes, t.booking_window_weeks
    INTO v_session, v_weeks
    FROM public.trainers t
   WHERE t.id = v_trainer_id;

  v_local := p_start_at AT TIME ZONE 'Asia/Tokyo';
  IF v_local::date > (now() AT TIME ZONE 'Asia/Tokyo')::date + v_weeks * 7 THEN
    RAISE EXCEPTION USING
      MESSAGE = 'BOOKING_OUT_OF_WINDOW',
      DETAIL = '予約の受付期間より先の日付です';
  END IF;

  -- 範囲は 1440 分までなので、日をまたぐ予約もここで落ちる
  v_minute := (extract(epoch FROM v_local - v_local::date::timestamp) / 60)::integer;
  v_duration := v_session * p_slot_count;
  SELECT h.effective INTO v_effective
    FROM public.booking_day_hours(v_trainer_id, v_local::date) h;
  IF NOT v_effective @> int4range(v_minute, v_minute + v_duration) THEN
    RAISE EXCEPTION USING
      MESSAGE = 'BOOKING_OUTSIDE_HOURS',
      DETAIL = 'トレーナーの対応時間外です';
  END IF;

  -- 重なりはここでは調べない。INSERT のトリガー enforce_session_no_overlap が
  -- ロックを取ってから判定し、SESSION_OVERLAP を返す
  RETURN QUERY
  INSERT INTO public.sessions AS s
    (trainer_id, client_id, session_date, duration_minutes, status, session_type)
  VALUES
    (v_trainer_id, v_client_id, p_start_at, v_duration, 'confirmed', 'パーソナルトレーニング')
  RETURNING s.id, s.trainer_id, s.client_id, s.session_date, s.duration_minutes,
            s.status, s.session_type;
END;
$$;

COMMENT ON FUNCTION public.create_booking(timestamptz, integer) IS
  'ログイン中のクライアントが担当トレーナーのセッションを予約する（status = confirmed）。'
  '長さは booking_session_minutes × コマ数（1〜2）。失敗すると BOOKING_* か SESSION_OVERLAP を返す。'
  '仕様: docs/tasks/2026-12-31-client-booking-rpc-plan.md';

-- -----------------------------------------------------------------------------
-- 6. cancel_booking
--    SECURITY DEFINER の理由: クライアントには sessions の UPDATE ポリシーが無い
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.cancel_booking(
  p_session_id uuid,
  p_reason text DEFAULT NULL
)
RETURNS TABLE (
  id uuid,
  status text,
  cancelled_by text,
  cancelled_at timestamptz
)
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
#variable_conflict use_column
DECLARE
  v_uid        uuid := auth.uid();
  v_status     text;
  v_start      timestamptz;
  v_trainer_id uuid;
  v_by         text;
  v_hours      integer;
  v_reason     text;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION USING
      ERRCODE = '42501',
      MESSAGE = 'BOOKING_FORBIDDEN',
      DETAIL = 'ログインしてください';
  END IF;

  SELECT s.status, s.session_date, s.trainer_id,
         CASE WHEN s.trainer_id = v_uid THEN 'trainer' ELSE 'client' END
    INTO v_status, v_start, v_trainer_id, v_by
    FROM public.sessions s
   WHERE s.id = p_session_id
     AND (s.client_id = v_uid OR s.trainer_id = v_uid)
     FOR UPDATE;
  IF NOT FOUND THEN
    -- 存在しないのか、他人のものなのかは区別させない
    RAISE EXCEPTION USING
      MESSAGE = 'BOOKING_NOT_FOUND',
      DETAIL = '予約が見つかりません';
  END IF;

  IF v_status NOT IN ('scheduled', 'confirmed') THEN
    RAISE EXCEPTION USING
      MESSAGE = 'BOOKING_NOT_CANCELLABLE',
      DETAIL = 'この予約はキャンセルできる状態ではありません';
  END IF;

  IF v_by = 'client' THEN
    SELECT t.booking_cancel_deadline_hours INTO v_hours
      FROM public.trainers t
     WHERE t.id = v_trainer_id;
    IF v_start < now() + make_interval(hours => v_hours) THEN
      RAISE EXCEPTION USING
        MESSAGE = 'BOOKING_CANCEL_DEADLINE_PASSED',
        DETAIL = v_hours::text;
    END IF;
  END IF;

  -- 全角の空白（U+3000）と改行も除く
  v_reason := nullif(btrim(p_reason, E' \t\r\n　'), '');
  IF char_length(v_reason) > 500 THEN
    RAISE EXCEPTION USING
      MESSAGE = 'BOOKING_INVALID_REASON',
      DETAIL = 'キャンセルの理由は500文字以内で入力してください';
  END IF;

  -- チケットの残数には触れない（扱いは未決定）
  RETURN QUERY
  UPDATE public.sessions AS s
     SET status = 'cancelled',
         cancelled_by = v_by,
         cancelled_at = now(),
         cancel_reason = v_reason
   WHERE s.id = p_session_id
  RETURNING s.id, s.status, s.cancelled_by, s.cancelled_at;
END;
$$;

COMMENT ON FUNCTION public.cancel_booking(uuid, text) IS
  'クライアント本人か担当トレーナーがセッションをキャンセルする。クライアントは開始の '
  'booking_cancel_deadline_hours 時間前まで、トレーナーに期限は無い。チケットの残数には触れない。'
  '仕様: docs/tasks/2026-12-31-client-booking-rpc-plan.md';

-- -----------------------------------------------------------------------------
-- 7. 権限（既定の権限で PUBLIC / anon / authenticated / service_role に付くので、剥がしてから付ける）
-- -----------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.enforce_session_no_overlap() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.booking_day_hours(uuid, date) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.get_available_slots(uuid, date) FROM PUBLIC, anon, service_role;
REVOKE ALL ON FUNCTION public.create_booking(timestamptz, integer) FROM PUBLIC, anon, service_role;
REVOKE ALL ON FUNCTION public.cancel_booking(uuid, text) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.get_available_slots(uuid, date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_booking(timestamptz, integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.cancel_booking(uuid, text) TO authenticated;

-- -----------------------------------------------------------------------------
-- 8. 確かめる（違えば例外で止め、この migration ごと戻す）
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  v_bad text;
BEGIN
  SELECT string_agg(n, ', ')
    INTO v_bad
    FROM unnest(ARRAY['sessions_cancelled_by_check', 'sessions_cancel_reason_check']) AS n
   WHERE NOT EXISTS (
     SELECT 1 FROM pg_constraint con
      WHERE con.conrelid = 'public.sessions'::regclass
        AND con.conname = n AND con.contype = 'c' AND con.convalidated);
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'sessions の CHECK 制約が無いか未検証: %', v_bad;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_trigger t
     WHERE t.tgrelid = 'public.sessions'::regclass
       AND t.tgname = 'enforce_session_no_overlap'
       AND t.tgfoid = 'public.enforce_session_no_overlap()'::regprocedure
       AND t.tgenabled = 'O'
  ) THEN
    RAISE EXCEPTION 'sessions のトリガー enforce_session_no_overlap が無いか無効';
  END IF;

  -- SECURITY 属性・search_path・EXECUTE（オーナー以外で持つロール）
  SELECT string_agg(f.sig, ', ')
    INTO v_bad
    FROM (VALUES
      ('public.enforce_session_no_overlap()', false, NULL::text),
      ('public.booking_day_hours(uuid, date)', false, NULL),
      ('public.get_available_slots(uuid, date)', true, 'authenticated'),
      ('public.create_booking(timestamptz, integer)', true, 'authenticated'),
      ('public.cancel_booking(uuid, text)', true, 'authenticated')
    ) AS f(sig, secdef, grantees)
    JOIN pg_proc p ON p.oid = f.sig::regprocedure
   WHERE p.prosecdef <> f.secdef
      OR NOT coalesce('search_path=""' = ANY (p.proconfig), false)
      OR (SELECT string_agg(CASE WHEN a.grantee = 0 THEN 'PUBLIC' ELSE a.grantee::regrole::text END, ',')
            FROM aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) AS a
           WHERE a.grantee <> p.proowner) IS DISTINCT FROM f.grantees;
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION '予約の関数の SECURITY 属性・search_path・EXECUTE が想定と違う: %', v_bad;
  END IF;
END $$;
