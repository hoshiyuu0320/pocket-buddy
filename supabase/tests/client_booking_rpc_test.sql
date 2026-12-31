-- =============================================================================
-- クライアント予約の RPC とセッションの重なり検証 テスト（#151 Phase B-1）
--
-- 対象: supabase/migrations/20261231000000_client_booking_rpc.sql
-- 仕様: docs/tasks/2026-12-31-client-booking-rpc-plan.md
--
-- 実行方法（リポジトリルートから。ローカル Supabase スタック起動中）:
--   bash supabase/tests/run_all.sh supabase/tests/client_booking_rpc_test.sql
--
-- - 全ケース成功時のみ最終行に「ALL CLIENT BOOKING RPC TESTS PASSED」が出力される
-- - 試験データは BEGIN...ROLLBACK 内で作成され、DB には一切残らない
-- - いつ流しても同じ結果になるように:
--     稼働枠は全曜日に同じものを置き、日付は「JST の今日 + 数日」、時刻は JST の固定値を使う。
--     3時間前の締切だけは now() の前後で見るため、24時間稼働のトレーナー T2 を使う
--     （now() はトランザクションの間ずっと同じ値なので、途中で日付が変わっても影響しない）
-- - 同時実行（ロックを待った側が拒否されること）は1つのセッションでは確かめられないため、対象外
--
-- 検証ケース:
--   (a) 関数・列・トリガーの定義と権限    (b) 空き枠の形・コマ数・45分の刻み
--   (c) 二重予約・隣接・2コマ              (d) バッファ
--   (e) 例外（off / custom）・丸め・稼働枠外・日またぎ
--   (f) 3時間前の締切                      (g) 受付期間
--   (h) コマ数・開始時刻の検証             (i) 呼び出し元の検証（トレーナー・担当なし・anon）
--   (j) cancel_booking                     (k) クライアントの直接の書き込み
--   (l) Studio の経路                      (m) 既に重なっている行
--   (n) 復活と、直接の UPDATE でのキャンセルの記録
-- =============================================================================

\set ON_ERROR_STOP on

BEGIN;

-- -----------------------------------------------------------------------------
-- 補助関数
-- -----------------------------------------------------------------------------
-- 試験用の UUID
CREATE FUNCTION pg_temp.bk_id(p_key text) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$
  SELECT ('b0010000-1231-4000-8000-' || CASE p_key
    WHEN 'T'  THEN '000000000001'  -- トレーナー（毎日 9:00-18:00）
    WHEN 'T2' THEN '000000000002'  -- トレーナー（毎日 0:00-24:00）
    WHEN 'C'  THEN '000000000011'  -- T のクライアント
    WHEN 'C2' THEN '000000000012'  -- T のクライアント
    WHEN 'E'  THEN '000000000013'  -- T2 のクライアント
    WHEN 'N'  THEN '000000000014'  -- 担当トレーナーなし
    WHEN 'X'  THEN '0000000000ff'  -- 存在しない
  END)::uuid
$$;

-- JST の今日 + n 日
CREATE FUNCTION pg_temp.bk_day(p_n int) RETURNS date LANGUAGE sql STABLE AS $$
  SELECT (now() AT TIME ZONE 'Asia/Tokyo')::date + p_n
$$;

-- JST の今日 + n 日の指定時刻
CREATE FUNCTION pg_temp.bk_at(p_n int, p_time text) RETURNS timestamptz LANGUAGE sql STABLE AS $$
  SELECT (pg_temp.bk_day(p_n)::timestamp + p_time::interval) AT TIME ZONE 'Asia/Tokyo'
$$;

-- ロールと JWT クレームの切り替え（p_key が NULL ならクレームなし）
CREATE FUNCTION pg_temp.bk_as(p_role text, p_key text DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  PERFORM set_config('request.jwt.claims',
    CASE WHEN p_key IS NULL THEN ''
         ELSE json_build_object('sub', pg_temp.bk_id(p_key), 'role', p_role)::text END, true);
  PERFORM set_config('request.jwt.claim.sub', coalesce(pg_temp.bk_id(p_key)::text, ''), true);
  PERFORM set_config('role', p_role, true);
END $$;

-- 文が指定のエラーになることを確かめる（MESSAGE は LIKE、DETAIL は指定したときだけ完全一致）
CREATE FUNCTION pg_temp.bk_err(p_label text, p_sql text, p_state text, p_msg text, p_detail text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE
  v_state  text;
  v_msg    text;
  v_detail text;
BEGIN
  BEGIN
    EXECUTE p_sql;
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT, v_detail = PG_EXCEPTION_DETAIL;
  END;
  IF v_state IS NULL THEN
    RAISE EXCEPTION 'FAIL: % がエラーにならない（期待 % %）', p_label, p_state, p_msg;
  END IF;
  IF v_state <> p_state OR v_msg NOT LIKE p_msg
     OR (p_detail IS NOT NULL AND v_detail IS DISTINCT FROM p_detail) THEN
    RAISE EXCEPTION 'FAIL: % のエラーが % / % / %（期待 % / % / %）',
      p_label, v_state, v_msg, v_detail, p_state, p_msg, coalesce(p_detail, '（問わない）');
  END IF;
END $$;

CREATE FUNCTION pg_temp.bk_eq(p_label text, p_got text, p_want text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF p_got IS DISTINCT FROM p_want THEN
    RAISE EXCEPTION 'FAIL: % が「%」（期待「%」）', p_label, p_got, p_want;
  END IF;
END $$;

-- 予約して ID を返す（失敗すればそのまま例外）
CREATE FUNCTION pg_temp.bk_book(p_start timestamptz, p_count int DEFAULT 1) RETURNS uuid LANGUAGE sql AS $$
  SELECT b.id FROM public.create_booking(p_start, p_count) b
$$;

-- create_booking のエラーを確かめる
CREATE FUNCTION pg_temp.bk_book_err(p_label text, p_start timestamptz, p_count int, p_msg text)
RETURNS void LANGUAGE sql AS $$
  SELECT pg_temp.bk_err(p_label,
    format('SELECT * FROM public.create_booking(%L::timestamptz, %L::int)', p_start, p_count), 'P0001', p_msg)
$$;

-- 1つの候補を「コマ数/理由」で返す（候補に無ければ NULL）。available との食い違いは 'BAD'
CREATE FUNCTION pg_temp.bk_slot(p_trainer text, p_n int, p_time text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN g.available = (g.max_slots > 0) AND g.available = (g.reason IS NULL)
              THEN g.max_slots || '/' || coalesce(g.reason, 'ok') ELSE 'BAD' END
    FROM public.get_available_slots(pg_temp.bk_id(p_trainer), pg_temp.bk_day(p_n)) g
   WHERE g.start_at = pg_temp.bk_at(p_n, p_time)
$$;

-- セッションを直接入れて ID を返す（呼び出したロールの権限で動く）
CREATE FUNCTION pg_temp.bk_ins(p_trainer text, p_client text, p_start timestamptz, p_min int, p_status text DEFAULT 'scheduled')
RETURNS uuid LANGUAGE sql AS $$
  INSERT INTO public.sessions (trainer_id, client_id, session_date, duration_minutes, status)
  VALUES (pg_temp.bk_id(p_trainer), pg_temp.bk_id(p_client), p_start, p_min, p_status)
  RETURNING id
$$;

-- キャンセルの記録を1行の文字列で返す
CREATE FUNCTION pg_temp.bk_cancel_info(p_id uuid) RETURNS text LANGUAGE sql AS $$
  SELECT concat_ws('/', s.status, coalesce(s.cancelled_by, '-'),
                   CASE WHEN s.cancelled_at IS NULL THEN '-' WHEN s.cancelled_at = now() THEN 'now' ELSE 'other' END,
                   coalesce(s.cancel_reason, '-'))
    FROM public.sessions s WHERE s.id = p_id
$$;

-- -----------------------------------------------------------------------------
-- 試験データ
-- -----------------------------------------------------------------------------
\echo '--- setup'

INSERT INTO auth.users (
  id, instance_id, aud, role, email, encrypted_password,
  email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data,
  confirmation_token, email_change, email_change_token_new, recovery_token
)
SELECT pg_temp.bk_id(k), '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
       'booking-test-' || lower(k) || '@example.com', 'x', now(), now(), now(),
       '{"provider":"email","providers":["email"]}', '{}', '', '', '', ''
  FROM unnest(ARRAY['T', 'T2', 'C', 'C2', 'E', 'N']) k;

INSERT INTO public.trainers (id, name, email) VALUES
  (pg_temp.bk_id('T'),  '予約テスト トレーナーT',  'booking-test-t@example.com'),
  (pg_temp.bk_id('T2'), '予約テスト トレーナーT2', 'booking-test-t2@example.com');

-- 担当なしの顧客を作るため、このトランザクションの中だけ NOT NULL を外す
ALTER TABLE public.clients ALTER COLUMN trainer_id DROP NOT NULL;
INSERT INTO public.clients (client_id, name, trainer_id) VALUES
  (pg_temp.bk_id('C'),  '予約テスト C',  pg_temp.bk_id('T')),
  (pg_temp.bk_id('C2'), '予約テスト C2', pg_temp.bk_id('T')),
  (pg_temp.bk_id('E'),  '予約テスト E',  pg_temp.bk_id('T2')),
  (pg_temp.bk_id('N'),  '予約テスト N',  NULL);

-- T の 21:00-22:00 は is_available = false なので、使われないはず
INSERT INTO public.trainer_schedules (trainer_id, day_of_week, start_time, end_time, is_available)
SELECT pg_temp.bk_id(v.t), d, v.s, v.e, v.a
  FROM generate_series(0, 6) d
 CROSS JOIN (VALUES ('T', time '09:00', time '18:00', true),
                    ('T', time '21:00', time '22:00', false),
                    ('T2', time '00:00', time '24:00', true)) AS v(t, s, e, a);

-- -----------------------------------------------------------------------------
\echo '--- case a: 関数・列・トリガーの定義と権限'
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  r record;
BEGIN
  FOR r IN
    SELECT * FROM (VALUES
      ('public.get_available_slots(uuid, date)', true, 's', true,
       'TABLE(start_at timestamp with time zone, end_at timestamp with time zone, available boolean, max_slots integer, reason text)'),
      ('public.create_booking(timestamptz, integer)', true, 'v', true,
       'TABLE(id uuid, trainer_id uuid, client_id uuid, session_date timestamp with time zone, duration_minutes integer, status text, session_type text)'),
      ('public.cancel_booking(uuid, text)', true, 'v', true,
       'TABLE(id uuid, status text, cancelled_by text, cancelled_at timestamp with time zone)'),
      ('public.booking_day_hours(uuid, date)', false, 's', false, 'record'),
      ('public.enforce_session_no_overlap()', false, 'v', false, 'trigger')
    ) AS f(sig, secdef, vol, authed, result)
    JOIN pg_proc p ON p.oid = f.sig::regprocedure
  LOOP
    -- 戻り列は完全一致（memo などが増えれば落ちる）
    PERFORM pg_temp.bk_eq(r.sig || ' の戻り値', pg_get_function_result(r.oid), r.result);
    PERFORM pg_temp.bk_eq(r.sig || ' の SECURITY DEFINER', r.prosecdef::text, r.secdef::text);
    PERFORM pg_temp.bk_eq(r.sig || ' の volatility', r.provolatile::text, r.vol);
    PERFORM pg_temp.bk_eq(r.sig || ' の proconfig', r.proconfig::text, ARRAY['search_path=""']::text);
    PERFORM pg_temp.bk_eq(r.sig || ' の anon の EXECUTE', has_function_privilege('anon', r.oid, 'EXECUTE')::text, 'false');
    PERFORM pg_temp.bk_eq(r.sig || ' の service_role の EXECUTE', has_function_privilege('service_role', r.oid, 'EXECUTE')::text, 'false');
    PERFORM pg_temp.bk_eq(r.sig || ' の authenticated の EXECUTE', has_function_privilege('authenticated', r.oid, 'EXECUTE')::text, r.authed::text);
  END LOOP;

  PERFORM pg_temp.bk_eq('トリガーの定義',
    (SELECT pg_get_triggerdef(t.oid) FROM pg_trigger t
      WHERE t.tgrelid = 'public.sessions'::regclass AND t.tgname = 'enforce_session_no_overlap'),
    'CREATE TRIGGER enforce_session_no_overlap BEFORE INSERT OR UPDATE OF session_date, duration_minutes, status, trainer_id '
    'ON public.sessions FOR EACH ROW EXECUTE FUNCTION enforce_session_no_overlap()');
END $$;

-- 列の CHECK（トリガーに書き換えられない INSERT で見る）
SELECT pg_temp.bk_err('cancelled_by の CHECK', format(
  'INSERT INTO public.sessions (trainer_id, client_id, session_date, status, cancelled_by) VALUES (%L, %L, now(), ''cancelled'', ''admin'')',
  pg_temp.bk_id('T'), pg_temp.bk_id('C')), '23514', '%sessions_cancelled_by_check%');
SELECT pg_temp.bk_err('cancel_reason の CHECK', format(
  'INSERT INTO public.sessions (trainer_id, client_id, session_date, status, cancel_reason) VALUES (%L, %L, now(), ''cancelled'', repeat(''あ'', 501))',
  pg_temp.bk_id('T'), pg_temp.bk_id('C')), '23514', '%sessions_cancel_reason_check%');

-- -----------------------------------------------------------------------------
\echo '--- case b: 空き枠の形・コマ数・45分の刻み'
-- -----------------------------------------------------------------------------
SELECT pg_temp.bk_as('authenticated', 'C');
DO $$
DECLARE
  v_times text;
BEGIN
  SELECT string_agg(to_char(g.start_at AT TIME ZONE 'Asia/Tokyo', 'HH24:MI'), ' ')
    INTO v_times FROM public.get_available_slots(pg_temp.bk_id('T'), pg_temp.bk_day(3)) g;
  PERFORM pg_temp.bk_eq('60分の候補（返る順のまま）', v_times,
    '09:00 09:30 10:00 10:30 11:00 11:30 12:00 12:30 13:00 13:30 14:00 14:30 15:00 15:30 16:00 16:30 17:00');
  IF EXISTS (SELECT 1 FROM public.get_available_slots(pg_temp.bk_id('T'), pg_temp.bk_day(3)) g
              WHERE g.end_at <> g.start_at + interval '60 minutes') THEN
    RAISE EXCEPTION 'FAIL: end_at が1コマ後ではない';
  END IF;
  PERFORM pg_temp.bk_eq('16:00', pg_temp.bk_slot('T', 3, '16:00'), '2/ok');
  PERFORM pg_temp.bk_eq('16:30（2コマは 18:00 を超える）', pg_temp.bk_slot('T', 3, '16:30'), '1/ok');
  PERFORM pg_temp.bk_eq('17:00', pg_temp.bk_slot('T', 3, '17:00'), '1/ok');
  PERFORM pg_temp.bk_eq('p_date が NULL',
    (SELECT count(*)::text FROM public.get_available_slots(pg_temp.bk_id('T'), NULL)), '0');
END $$;

SELECT pg_temp.bk_as('postgres');
UPDATE public.trainers SET booking_session_minutes = 45 WHERE id = pg_temp.bk_id('T');
SELECT pg_temp.bk_as('authenticated', 'C');
DO $$
BEGIN
  PERFORM pg_temp.bk_eq('45分の候補の数と最後',
    (SELECT count(*) || ' ' || to_char(max(g.start_at) AT TIME ZONE 'Asia/Tokyo', 'HH24:MI')
       FROM public.get_available_slots(pg_temp.bk_id('T'), pg_temp.bk_day(3)) g), '17 17:00');
  PERFORM pg_temp.bk_eq('45分の2コマの長さ',
    (SELECT b.duration_minutes::text FROM public.create_booking(pg_temp.bk_at(19, '09:00'), 2) b), '90');
END $$;
SELECT pg_temp.bk_as('postgres');
UPDATE public.trainers SET booking_session_minutes = 60 WHERE id = pg_temp.bk_id('T');

-- -----------------------------------------------------------------------------
\echo '--- case c: 二重予約・隣接・2コマ'
-- -----------------------------------------------------------------------------
SELECT pg_temp.bk_as('authenticated', 'C');
DO $$
DECLARE
  r record;
BEGIN
  SELECT * INTO r FROM public.create_booking(pg_temp.bk_at(3, '10:00'));  -- コマ数は省略 = 1
  PERFORM pg_temp.bk_eq('予約の戻り値',
    concat_ws('/', r.trainer_id, r.client_id, r.duration_minutes, r.status, r.session_type),
    concat_ws('/', pg_temp.bk_id('T'), pg_temp.bk_id('C'), 60, 'confirmed', 'パーソナルトレーニング'));
  PERFORM pg_temp.bk_eq('予約の開始', r.session_date::text, pg_temp.bk_at(3, '10:00')::text);
END $$;

SELECT pg_temp.bk_as('authenticated', 'C2');
DO $$
BEGIN
  PERFORM pg_temp.bk_eq('予約済みの枠', pg_temp.bk_slot('T', 3, '10:00'), '0/booked');
  PERFORM pg_temp.bk_eq('部分的に重なる枠', pg_temp.bk_slot('T', 3, '10:30'), '0/booked');
  PERFORM pg_temp.bk_eq('直前の枠（2コマは取れない）', pg_temp.bk_slot('T', 3, '09:00'), '1/ok');
  PERFORM pg_temp.bk_eq('直後の枠', pg_temp.bk_slot('T', 3, '11:00'), '2/ok');

  PERFORM pg_temp.bk_err('同時刻の予約',
    format('SELECT * FROM public.create_booking(%L)', pg_temp.bk_at(3, '10:00')),
    'P0001', 'SESSION_OVERLAP', to_char(pg_temp.bk_day(3), 'YYYY-MM-DD') || ' 10:00');
  PERFORM pg_temp.bk_book_err('後ろが重なる', pg_temp.bk_at(3, '09:30'), 1, 'SESSION_OVERLAP');
  PERFORM pg_temp.bk_book_err('前が重なる', pg_temp.bk_at(3, '10:55'), 1, 'SESSION_OVERLAP');
  PERFORM pg_temp.bk_book_err('2コマ目が重なる', pg_temp.bk_at(3, '09:00'), 2, 'SESSION_OVERLAP');

  PERFORM pg_temp.bk_book(pg_temp.bk_at(3, '09:00'));
  PERFORM pg_temp.bk_eq('2コマの長さ',
    (SELECT b.duration_minutes::text FROM public.create_booking(pg_temp.bk_at(3, '11:00'), 2) b), '120');
  PERFORM pg_temp.bk_eq('2コマの予約の後半', pg_temp.bk_slot('T', 3, '12:30'), '0/booked');
END $$;

-- -----------------------------------------------------------------------------
\echo '--- case d: バッファ'
-- -----------------------------------------------------------------------------
SELECT pg_temp.bk_as('postgres');
UPDATE public.trainers SET booking_buffer_minutes = 15 WHERE id = pg_temp.bk_id('T');
SELECT pg_temp.bk_ins('T', 'C', pg_temp.bk_at(4, '09:00'), 60), pg_temp.bk_ins('T', 'C', pg_temp.bk_at(4, '14:00'), 60);
-- 終了が5分単位でない: 17:52 + 15分は 18:10 に切り上げ
SELECT pg_temp.bk_ins('T2', 'E', pg_temp.bk_at(4, '17:00'), 52);
UPDATE public.trainers SET booking_buffer_minutes = 15 WHERE id = pg_temp.bk_id('T2');

SELECT pg_temp.bk_as('authenticated', 'C2');
DO $$
BEGIN
  PERFORM pg_temp.bk_eq('終了直後の 10:00', pg_temp.bk_slot('T', 4, '10:00'), '0/buffer');
  PERFORM pg_temp.bk_eq('終了 + 15分の 10:15', pg_temp.bk_slot('T', 4, '10:15'), '2/ok');
  PERFORM pg_temp.bk_eq('次の開始に近い 13:00', pg_temp.bk_slot('T', 4, '13:00'), '0/buffer');
  PERFORM pg_temp.bk_eq('booked は buffer より優先', pg_temp.bk_slot('T', 4, '13:30'), '0/booked');
  PERFORM pg_temp.bk_eq('12:00 の2コマはバッファに当たる', pg_temp.bk_slot('T', 4, '12:00'), '1/ok');

  PERFORM pg_temp.bk_book_err('後のバッファ', pg_temp.bk_at(4, '10:10'), 1, 'SESSION_OVERLAP');
  PERFORM pg_temp.bk_book_err('前のバッファ', pg_temp.bk_at(4, '12:50'), 1, 'SESSION_OVERLAP');
  PERFORM pg_temp.bk_book(pg_temp.bk_at(4, '10:15'));
  PERFORM pg_temp.bk_book(pg_temp.bk_at(4, '12:45'));
END $$;
SELECT pg_temp.bk_as('authenticated', 'E');
SELECT pg_temp.bk_eq('17:52 終了 + 15分は 18:10', pg_temp.bk_slot('T2', 4, '18:10'), '2/ok');

SELECT pg_temp.bk_as('postgres');
UPDATE public.trainers SET booking_buffer_minutes = 0 WHERE id IN (pg_temp.bk_id('T'), pg_temp.bk_id('T2'));

-- -----------------------------------------------------------------------------
\echo '--- case e: 例外（off / custom）・丸め・稼働枠外・日またぎ'
-- -----------------------------------------------------------------------------
INSERT INTO public.trainer_schedule_exceptions (trainer_id, exception_date, start_time, end_time, kind) VALUES
  -- 5日後: 終日 off（custom も消える）
  (pg_temp.bk_id('T'), pg_temp.bk_day(5), NULL, NULL, 'off'),
  (pg_temp.bk_id('T'), pg_temp.bk_day(5), '20:00', '21:00', 'custom'),
  -- 6日後: 12:10-12:50 の off は 12:00-13:00 に丸める
  (pg_temp.bk_id('T'), pg_temp.bk_day(6), '12:10', '12:50', 'off'),
  -- 7日後: 20:10-20:50 の custom は 20:00-21:00 に丸める。off と重なる custom は稼働が勝つ
  (pg_temp.bk_id('T'), pg_temp.bk_day(7), '20:10', '20:50', 'custom'),
  (pg_temp.bk_id('T'), pg_temp.bk_day(7), '10:00', '12:00', 'off'),
  (pg_temp.bk_id('T'), pg_temp.bk_day(7), '11:00', '12:00', 'custom');

SELECT pg_temp.bk_as('authenticated', 'C');
DO $$
BEGIN
  -- 終日 off
  PERFORM pg_temp.bk_eq('終日 off の候補（基本 17 + custom 1）',
    (SELECT count(*) || '/' || string_agg(DISTINCT g.reason, ',')
       FROM public.get_available_slots(pg_temp.bk_id('T'), pg_temp.bk_day(5)) g), '18/off');
  PERFORM pg_temp.bk_book_err('終日 off の基本の枠', pg_temp.bk_at(5, '10:00'), 1, 'BOOKING_OUTSIDE_HOURS');
  PERFORM pg_temp.bk_book_err('終日 off の custom の枠', pg_temp.bk_at(5, '20:00'), 1, 'BOOKING_OUTSIDE_HOURS');

  -- 時間帯の off
  PERFORM pg_temp.bk_eq('off の直前（2コマは取れない）', pg_temp.bk_slot('T', 6, '11:00'), '1/ok');
  PERFORM pg_temp.bk_eq('off に半分かかる', pg_temp.bk_slot('T', 6, '11:30'), '0/off');
  PERFORM pg_temp.bk_eq('off の中', pg_temp.bk_slot('T', 6, '12:00'), '0/off');
  PERFORM pg_temp.bk_eq('off の直後', pg_temp.bk_slot('T', 6, '13:00'), '2/ok');
  PERFORM pg_temp.bk_book_err('off の中の予約', pg_temp.bk_at(6, '12:00'), 1, 'BOOKING_OUTSIDE_HOURS');
  PERFORM pg_temp.bk_book_err('off をまたぐ2コマ', pg_temp.bk_at(6, '11:00'), 2, 'BOOKING_OUTSIDE_HOURS');
  PERFORM pg_temp.bk_book(pg_temp.bk_at(6, '11:00'));

  -- custom
  PERFORM pg_temp.bk_eq('custom の枠', pg_temp.bk_slot('T', 7, '20:00'), '1/ok');
  PERFORM pg_temp.bk_eq('off と custom の重なりは稼働', pg_temp.bk_slot('T', 7, '11:00'), '2/ok');
  PERFORM pg_temp.bk_eq('custom で消えない off', pg_temp.bk_slot('T', 7, '10:00'), '0/off');
  PERFORM pg_temp.bk_book(pg_temp.bk_at(7, '20:00'));
  PERFORM pg_temp.bk_book(pg_temp.bk_at(7, '11:00'));

  -- 稼働枠外・is_available = false
  PERFORM pg_temp.bk_book_err('開始前にはみ出す', pg_temp.bk_at(8, '08:30'), 1, 'BOOKING_OUTSIDE_HOURS');
  PERFORM pg_temp.bk_book_err('終了後にはみ出す', pg_temp.bk_at(8, '17:30'), 1, 'BOOKING_OUTSIDE_HOURS');
  PERFORM pg_temp.bk_book_err('is_available = false の枠', pg_temp.bk_at(8, '21:00'), 1, 'BOOKING_OUTSIDE_HOURS');
  PERFORM pg_temp.bk_eq('is_available = false の候補', pg_temp.bk_slot('T', 8, '21:00'), NULL);
END $$;

-- 日またぎ（T2 は前後の日とも 24 時間稼働だが、1つの暦日に収まらなければ不可）
SELECT pg_temp.bk_as('authenticated', 'E');
DO $$
BEGIN
  PERFORM pg_temp.bk_eq('23:00 は1コマだけ', pg_temp.bk_slot('T2', 8, '23:00'), '1/ok');
  PERFORM pg_temp.bk_eq('23:30 は候補に無い', pg_temp.bk_slot('T2', 8, '23:30'), NULL);
  PERFORM pg_temp.bk_book_err('日またぎ（1コマ）', pg_temp.bk_at(8, '23:30'), 1, 'BOOKING_OUTSIDE_HOURS');
  PERFORM pg_temp.bk_book_err('日またぎ（2コマ）', pg_temp.bk_at(8, '23:00'), 2, 'BOOKING_OUTSIDE_HOURS');
  PERFORM pg_temp.bk_book(pg_temp.bk_at(8, '23:00'));
  PERFORM pg_temp.bk_book(pg_temp.bk_at(9, '00:00'));
END $$;

-- -----------------------------------------------------------------------------
\echo '--- case f: 3時間前の締切'
--   v_ok = now() + 3時間を5分単位に切り上げた時刻（締切に間に合う最初の開始）
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  v_ok  timestamptz := to_timestamp(ceil(extract(epoch FROM now() + interval '3 hours') / 300) * 300);
  v_bad text;
  v_n   int;
BEGIN
  PERFORM pg_temp.bk_book_err('締切後', v_ok - interval '5 minutes', 1, 'BOOKING_TOO_LATE');
  PERFORM pg_temp.bk_book_err('過去', v_ok - interval '1 day', 1, 'BOOKING_TOO_LATE');

  -- 今日と明日の候補（T2 は直近の予約なし）が、締切の前後できれいに分かれる
  SELECT count(*), string_agg(g.start_at::text, ',') FILTER (
           WHERE g.reason IS DISTINCT FROM CASE WHEN g.start_at < now() + interval '3 hours' THEN 'closed' END)
    INTO v_n, v_bad
    FROM generate_series(0, 1) d
   CROSS JOIN LATERAL public.get_available_slots(pg_temp.bk_id('T2'), pg_temp.bk_day(d)) g;
  PERFORM pg_temp.bk_eq('今日と明日の候補の数', v_n::text, '94');
  PERFORM pg_temp.bk_eq('締切の判定が違う候補', v_bad, NULL);

  -- 23時台に当たると日またぎになるので、そのときは稼働枠の判定まで進むこと（締切では落ちない）を見る
  IF (v_ok AT TIME ZONE 'Asia/Tokyo')::time > time '23:00' THEN
    PERFORM pg_temp.bk_book_err('締切ちょうど以降（日またぎ）', v_ok, 1, 'BOOKING_OUTSIDE_HOURS');
  ELSE
    PERFORM pg_temp.bk_book(v_ok);
  END IF;
END $$;

-- -----------------------------------------------------------------------------
\echo '--- case g: 受付期間（1週間 = 今日 + 7日まで）'
-- -----------------------------------------------------------------------------
SELECT pg_temp.bk_as('postgres');
UPDATE public.trainers SET booking_window_weeks = 1 WHERE id = pg_temp.bk_id('T2');
SELECT pg_temp.bk_as('authenticated', 'E');
DO $$
BEGIN
  PERFORM pg_temp.bk_eq('最終日の枠', pg_temp.bk_slot('T2', 7, '12:00'), '2/ok');
  PERFORM pg_temp.bk_eq('最終日の翌日の枠', pg_temp.bk_slot('T2', 8, '12:00'), '0/closed');
  PERFORM pg_temp.bk_book(pg_temp.bk_at(7, '23:00'));
  PERFORM pg_temp.bk_book_err('最終日の翌日', pg_temp.bk_at(8, '00:00'), 1, 'BOOKING_OUT_OF_WINDOW');
END $$;
SELECT pg_temp.bk_as('postgres');
UPDATE public.trainers SET booking_window_weeks = 4 WHERE id = pg_temp.bk_id('T2');

-- -----------------------------------------------------------------------------
\echo '--- case h: コマ数・開始時刻の検証'
-- -----------------------------------------------------------------------------
SELECT pg_temp.bk_as('authenticated', 'C');
DO $$
DECLARE
  v_at timestamptz := pg_temp.bk_at(8, '10:00');
BEGIN
  PERFORM pg_temp.bk_book_err('0コマ', v_at, 0, 'BOOKING_INVALID_SLOT_COUNT');
  PERFORM pg_temp.bk_book_err('3コマ', v_at, 3, 'BOOKING_INVALID_SLOT_COUNT');
  PERFORM pg_temp.bk_book_err('コマ数 NULL', v_at, NULL, 'BOOKING_INVALID_SLOT_COUNT');
  PERFORM pg_temp.bk_book_err('開始 NULL', NULL, 1, 'BOOKING_INVALID_START');
  PERFORM pg_temp.bk_book_err('開始 infinity', 'infinity', 1, 'BOOKING_INVALID_START');
  PERFORM pg_temp.bk_book_err('5分単位でない', v_at + interval '3 minutes', 1, 'BOOKING_INVALID_START');
  PERFORM pg_temp.bk_book_err('秒の端数', v_at + interval '1 second', 1, 'BOOKING_INVALID_START');
  PERFORM pg_temp.bk_book(v_at + interval '5 minutes');
END $$;

-- -----------------------------------------------------------------------------
\echo '--- case i: 呼び出し元の検証'
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  v_slots text := format('SELECT * FROM public.get_available_slots(%L, %L)', pg_temp.bk_id('T'), pg_temp.bk_day(9));
  v_book  text := format('SELECT * FROM public.create_booking(%L)', pg_temp.bk_at(9, '10:00'));
  v_day   text := format('SELECT * FROM public.booking_day_hours(%L, %L)', pg_temp.bk_id('T'), pg_temp.bk_day(9));
  v_who   text;
BEGIN
  -- 担当でないトレーナーの空き枠（E は T2 の担当、T は本人、N は担当なし、クレームなし）
  FOREACH v_who IN ARRAY ARRAY['E', 'T', 'N', NULL] LOOP
    PERFORM pg_temp.bk_as('authenticated', v_who);
    PERFORM pg_temp.bk_err('空き枠 ' || coalesce(v_who, 'クレームなし'), v_slots, '42501', 'BOOKING_FORBIDDEN');
  END LOOP;
  PERFORM pg_temp.bk_as('authenticated', 'N');
  PERFORM pg_temp.bk_err('空き枠 N（トレーナー NULL）',
    format('SELECT * FROM public.get_available_slots(NULL, %L)', pg_temp.bk_day(9)), '42501', 'BOOKING_FORBIDDEN');

  PERFORM pg_temp.bk_err('担当なしの予約', v_book, 'P0001', 'BOOKING_NO_TRAINER');
  PERFORM pg_temp.bk_as('authenticated', 'T');
  PERFORM pg_temp.bk_err('トレーナー本人の予約', v_book, '42501', 'BOOKING_FORBIDDEN');
  PERFORM pg_temp.bk_as('authenticated');
  PERFORM pg_temp.bk_err('クレームなしの予約', v_book, '42501', 'BOOKING_FORBIDDEN');
  PERFORM pg_temp.bk_err('クレームなしのキャンセル',
    format('SELECT * FROM public.cancel_booking(%L)', pg_temp.bk_id('X')), '42501', 'BOOKING_FORBIDDEN');

  -- anon はクレームがあっても EXECUTE で落ちる。内部関数は authenticated も実行できない
  FOREACH v_who IN ARRAY ARRAY['C', NULL] LOOP
    PERFORM pg_temp.bk_as('anon', v_who);
    PERFORM pg_temp.bk_err('anon の空き枠', v_slots, '42501', 'permission denied for function get_available_slots');
    PERFORM pg_temp.bk_err('anon の予約', v_book, '42501', 'permission denied for function create_booking');
    PERFORM pg_temp.bk_err('anon のキャンセル',
      format('SELECT * FROM public.cancel_booking(%L)', pg_temp.bk_id('X')),
      '42501', 'permission denied for function cancel_booking');
  END LOOP;
  PERFORM pg_temp.bk_as('authenticated', 'C');
  PERFORM pg_temp.bk_err('内部関数の実行', v_day, '42501', 'permission denied for function booking_day_hours');
END $$;

-- -----------------------------------------------------------------------------
\echo '--- case j: cancel_booking'
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  v_id   uuid;
  v_who  text;
  r      record;
  v_call text := 'SELECT * FROM public.cancel_booking(%L, %L)';
BEGIN
  PERFORM pg_temp.bk_as('authenticated', 'C');
  v_id := pg_temp.bk_book(pg_temp.bk_at(10, '10:00'));

  -- 他のクライアント・別のトレーナーと、存在しない ID は同じエラー（DETAIL も同じ）
  FOREACH v_who IN ARRAY ARRAY['C2', 'E', 'T2'] LOOP
    PERFORM pg_temp.bk_as('authenticated', v_who);
    PERFORM pg_temp.bk_err(v_who || ' による他人の予約のキャンセル', format(v_call, v_id, NULL),
      'P0001', 'BOOKING_NOT_FOUND', '予約が見つかりません');
    PERFORM pg_temp.bk_err(v_who || ' による存在しない ID のキャンセル', format(v_call, pg_temp.bk_id('X'), NULL),
      'P0001', 'BOOKING_NOT_FOUND', '予約が見つかりません');
  END LOOP;

  -- 理由の長さ・空白の除去・記録
  PERFORM pg_temp.bk_as('authenticated', 'C');
  PERFORM pg_temp.bk_err('501文字の理由', format(v_call, v_id, repeat('あ', 501)), 'P0001', 'BOOKING_INVALID_REASON');
  SELECT * INTO r FROM public.cancel_booking(v_id, E' 　体調不良のため\n ');
  PERFORM pg_temp.bk_eq('キャンセルの戻り値',
    concat_ws('/', r.id, r.status, r.cancelled_by, r.cancelled_at = now()), v_id || '/cancelled/client/t');
  PERFORM pg_temp.bk_as('postgres');
  PERFORM pg_temp.bk_eq('クライアントのキャンセルの記録', pg_temp.bk_cancel_info(v_id), 'cancelled/client/now/体調不良のため');

  -- 再キャンセルは不可。同じ枠はまた予約できる
  PERFORM pg_temp.bk_as('authenticated', 'C');
  PERFORM pg_temp.bk_err('cancelled の再キャンセル', format(v_call, v_id, NULL), 'P0001', 'BOOKING_NOT_CANCELLABLE');
  PERFORM pg_temp.bk_eq('キャンセル後の枠', pg_temp.bk_slot('T', 10, '10:00'), '2/ok');
  v_id := pg_temp.bk_book(pg_temp.bk_at(10, '10:00'));

  -- 500文字ちょうどは可。空白だけの理由は NULL
  PERFORM public.cancel_booking(v_id, repeat('あ', 500));
  v_id := pg_temp.bk_book(pg_temp.bk_at(10, '10:00'));
  PERFORM public.cancel_booking(v_id, E' 　 ');
  PERFORM pg_temp.bk_as('postgres');
  PERFORM pg_temp.bk_eq('空白だけの理由', pg_temp.bk_cancel_info(v_id), 'cancelled/client/now/-');

  -- completed は不可
  v_id := pg_temp.bk_ins('T', 'C', pg_temp.bk_at(10, '15:00'), 60, 'completed');
  PERFORM pg_temp.bk_as('authenticated', 'C');
  PERFORM pg_temp.bk_err('completed のキャンセル', format(v_call, v_id, NULL), 'P0001', 'BOOKING_NOT_CANCELLABLE');

  -- 期限（既定 24 時間）。ちょうどは可、1秒でも過ぎたら不可。
  -- 開始が now() 基準なので、固定時刻の予約と当たらない担当（T2 と C2）の組で作る
  PERFORM pg_temp.bk_as('postgres');
  v_id := pg_temp.bk_ins('T2', 'C2', now() + interval '24 hours', 60);
  PERFORM pg_temp.bk_as('authenticated', 'C2');
  PERFORM public.cancel_booking(v_id);
  PERFORM pg_temp.bk_as('postgres');
  v_id := pg_temp.bk_ins('T2', 'C2', now() + interval '24 hours' - interval '1 second', 60);
  PERFORM pg_temp.bk_as('authenticated', 'C2');
  PERFORM pg_temp.bk_err('期限後のキャンセル', format(v_call, v_id, NULL),
    'P0001', 'BOOKING_CANCEL_DEADLINE_PASSED', '24');

  -- トレーナーは期限後も可
  PERFORM pg_temp.bk_as('authenticated', 'T2');
  PERFORM public.cancel_booking(v_id, '講習のため');
  PERFORM pg_temp.bk_eq('トレーナーのキャンセルの記録', pg_temp.bk_cancel_info(v_id), 'cancelled/trainer/now/講習のため');
END $$;

-- -----------------------------------------------------------------------------
\echo '--- case k: クライアントは sessions を直接書けない'
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  v_n   int;
  v_who text;
BEGIN
  -- C は担当クライアント、E は無関係。3日後の 10:00 は予約済み、15:00 は空き。
  -- どちらでも同じ RLS の拒否になる（SESSION_OVERLAP が出れば予定の有無が漏れる）
  FOREACH v_who IN ARRAY ARRAY['C', 'E'] LOOP
    PERFORM pg_temp.bk_as('authenticated', v_who);
    PERFORM pg_temp.bk_err(v_who || ' の INSERT（重なる時刻）',
      format('SELECT pg_temp.bk_ins(''T'', %L, %L, 60)', v_who, pg_temp.bk_at(3, '10:00')),
      '42501', 'new row violates row-level security policy%');
    PERFORM pg_temp.bk_err(v_who || ' の INSERT（空きの時刻）',
      format('SELECT pg_temp.bk_ins(''T'', %L, %L, 60)', v_who, pg_temp.bk_at(3, '15:00')),
      '42501', 'new row violates row-level security policy%');
  END LOOP;

  PERFORM pg_temp.bk_as('authenticated', 'C');
  UPDATE public.sessions SET status = 'cancelled' WHERE client_id = pg_temp.bk_id('C');
  GET DIAGNOSTICS v_n = ROW_COUNT;
  PERFORM pg_temp.bk_eq('クライアントの UPDATE の行数', v_n::text, '0');

  -- 別のトレーナーが T の予定に重ねても同じ
  PERFORM pg_temp.bk_as('authenticated', 'T2');
  PERFORM pg_temp.bk_err('別のトレーナーの INSERT（重なる時刻）',
    format('SELECT pg_temp.bk_ins(''T'', ''C'', %L, 60)', pg_temp.bk_at(3, '10:00')),
    '42501', 'new row violates row-level security policy%');
END $$;

-- -----------------------------------------------------------------------------
\echo '--- case l: Studio の経路でも重なりを拒否する'
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  v_a uuid;
  v_b uuid;
  v_multi text := $q$
    INSERT INTO public.sessions (trainer_id, client_id, session_date, duration_minutes, status)
    SELECT pg_temp.bk_id('T'), pg_temp.bk_id('C'), t, 60, 'scheduled' FROM unnest(%L::timestamptz[]) t$q$;
BEGIN
  PERFORM pg_temp.bk_as('authenticated', 'T');
  v_a := pg_temp.bk_ins('T', 'C', pg_temp.bk_at(11, '10:00'), 60);
  v_b := pg_temp.bk_ins('T', 'C2', pg_temp.bk_at(11, '11:00'), 60);
  -- 稼働枠外・受付期間外・過去は、手動作成では止めない
  PERFORM pg_temp.bk_ins('T', 'C', pg_temp.bk_at(11, '06:00'), 60);
  PERFORM pg_temp.bk_ins('T', 'C', pg_temp.bk_at(120, '10:00'), 60);
  PERFORM pg_temp.bk_ins('T', 'C', pg_temp.bk_at(-30, '10:00'), 60);

  PERFORM pg_temp.bk_err('INSERT', format('SELECT pg_temp.bk_ins(''T'', ''C'', %L, 60)', pg_temp.bk_at(11, '10:30')),
    'P0001', 'SESSION_OVERLAP', to_char(pg_temp.bk_day(11), 'YYYY-MM-DD') || ' 10:30');
  -- cancelled / completed は、重なる相手にも検証の対象にもならない
  PERFORM pg_temp.bk_ins('T', 'C', pg_temp.bk_at(11, '10:00'), 60, 'completed');
  PERFORM pg_temp.bk_ins('T', 'C', pg_temp.bk_at(11, '15:00'), 60, 'cancelled');
  PERFORM pg_temp.bk_ins('T', 'C', pg_temp.bk_at(11, '15:00'), 60);

  -- 複数行: 既存と重なる・同じ文の中で重なる・重ならない
  PERFORM pg_temp.bk_err('複数行の INSERT（既存と重なる）',
    format(v_multi, ARRAY[pg_temp.bk_at(12, '10:00'), pg_temp.bk_at(11, '10:00')]), 'P0001', 'SESSION_OVERLAP');
  PERFORM pg_temp.bk_err('複数行の INSERT（文の中で重なる）',
    format(v_multi, ARRAY[pg_temp.bk_at(12, '10:00'), pg_temp.bk_at(12, '10:30')]), 'P0001', 'SESSION_OVERLAP');
  EXECUTE format(v_multi, ARRAY[pg_temp.bk_at(12, '10:00'), pg_temp.bk_at(12, '11:00')]);

  -- UPDATE: 移動・延長は拒否。自分自身とは重ならない。空いた時刻への移動は可
  PERFORM pg_temp.bk_err('移動', format('UPDATE public.sessions SET session_date = %L WHERE id = %L',
    pg_temp.bk_at(11, '10:30'), v_b), 'P0001', 'SESSION_OVERLAP');
  PERFORM pg_temp.bk_err('延長', format('UPDATE public.sessions SET duration_minutes = 90 WHERE id = %L', v_a),
    'P0001', 'SESSION_OVERLAP');
  UPDATE public.sessions SET duration_minutes = 45, status = 'confirmed' WHERE id = v_a;
  UPDATE public.sessions SET session_date = pg_temp.bk_at(11, '10:45') WHERE id = v_b;

  -- 日付をまたぐセッション（前の日に始まったものと重なる）
  PERFORM pg_temp.bk_ins('T', 'C', pg_temp.bk_at(13, '23:30'), 60);
  PERFORM pg_temp.bk_err('前の日から続くセッションと重なる',
    format('SELECT pg_temp.bk_ins(''T'', ''C'', %L, 60)', pg_temp.bk_at(14, '00:00')), 'P0001', 'SESSION_OVERLAP');

  -- service_role（/api/workout-assignments）
  PERFORM pg_temp.bk_as('service_role');
  PERFORM pg_temp.bk_err('service_role の INSERT',
    format('SELECT pg_temp.bk_ins(''T'', ''C'', %L, 60)', pg_temp.bk_at(11, '10:00')), 'P0001', 'SESSION_OVERLAP');
  PERFORM pg_temp.bk_ins('T', 'C', pg_temp.bk_at(11, '16:00'), 60);
  -- 別のトレーナーの同時刻は重ならない
  PERFORM pg_temp.bk_ins('T2', 'E', pg_temp.bk_at(11, '16:00'), 60);
END $$;

-- -----------------------------------------------------------------------------
\echo '--- case m: 既に重なっている行の更新は止めない'
-- -----------------------------------------------------------------------------
SELECT pg_temp.bk_as('postgres');
ALTER TABLE public.sessions DISABLE TRIGGER enforce_session_no_overlap;
SELECT pg_temp.bk_ins('T', 'C', pg_temp.bk_at(15, '10:00'), 60, 'confirmed') AS m1,
       pg_temp.bk_ins('T', 'C2', pg_temp.bk_at(15, '10:00'), 60) AS m2,
       pg_temp.bk_ins('T', 'C', pg_temp.bk_at(15, '10:30'), 60) AS m3 \gset
ALTER TABLE public.sessions ENABLE TRIGGER enforce_session_no_overlap;
SELECT set_config('bk.m1', :'m1', true), set_config('bk.m2', :'m2', true), set_config('bk.m3', :'m3', true);

SELECT pg_temp.bk_as('authenticated', 'T');
DO $$
DECLARE
  v_1 uuid := current_setting('bk.m1');
  v_2 uuid := current_setting('bk.m2');
  v_3 uuid := current_setting('bk.m3');
BEGIN
  UPDATE public.sessions SET memo = 'メモだけ' WHERE id = v_1;
  -- 編集画面は変えていない日時・長さも一緒に送る
  UPDATE public.sessions
     SET session_date = session_date, duration_minutes = 60, status = 'scheduled', memo = 'まとめて'
   WHERE id = v_1;
  PERFORM pg_temp.bk_err('重なったままの移動',
    format('UPDATE public.sessions SET session_date = %L WHERE id = %L', pg_temp.bk_at(15, '10:15'), v_1),
    'P0001', 'SESSION_OVERLAP');
  UPDATE public.sessions SET status = 'completed' WHERE id = v_1;
  UPDATE public.sessions SET status = 'cancelled' WHERE id = v_2;
  PERFORM public.cancel_booking(v_3);
  PERFORM pg_temp.bk_eq('更新後の状態',
    (SELECT string_agg(s.status, ',' ORDER BY s.status) FROM public.sessions s WHERE s.id IN (v_1, v_2, v_3)),
    'cancelled,cancelled,completed');
END $$;

-- -----------------------------------------------------------------------------
\echo '--- case n: 復活と、直接の UPDATE でのキャンセルの記録'
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  v_id    uuid;
  v_other uuid;
BEGIN
  v_id := pg_temp.bk_ins('T', 'C', pg_temp.bk_at(16, '10:00'), 60);
  UPDATE public.sessions SET status = 'cancelled', cancel_reason = '都合' WHERE id = v_id;
  PERFORM pg_temp.bk_eq('トレーナーの直接のキャンセル', pg_temp.bk_cancel_info(v_id), 'cancelled/trainer/now/都合');

  -- 空いた枠に別の予約が入ると、元に戻せない。相手が無くなれば戻せて、記録は消える
  v_other := pg_temp.bk_ins('T', 'C2', pg_temp.bk_at(16, '10:30'), 60);
  PERFORM pg_temp.bk_err('重なる復活',
    format('UPDATE public.sessions SET status = ''scheduled'' WHERE id = %L', v_id), 'P0001', 'SESSION_OVERLAP');
  PERFORM pg_temp.bk_eq('拒否された後の記録', pg_temp.bk_cancel_info(v_id), 'cancelled/trainer/now/都合');
  UPDATE public.sessions SET status = 'completed' WHERE id = v_other;
  UPDATE public.sessions SET status = 'scheduled' WHERE id = v_id;
  PERFORM pg_temp.bk_eq('復活後の記録', pg_temp.bk_cancel_info(v_id), 'scheduled/-/-/-');
  -- completed からの復活も検証する
  PERFORM pg_temp.bk_err('completed からの重なる復活',
    format('UPDATE public.sessions SET status = ''confirmed'' WHERE id = %L', v_other), 'P0001', 'SESSION_OVERLAP');

  -- service_role は誰の操作か分からないので、日時だけ入る
  PERFORM pg_temp.bk_as('service_role');
  UPDATE public.sessions SET status = 'cancelled' WHERE id = v_id;
  PERFORM pg_temp.bk_eq('service_role のキャンセル', pg_temp.bk_cancel_info(v_id), 'cancelled/-/now/-');
END $$;

RESET ROLE;

ROLLBACK;

\echo ''
\echo 'ALL CLIENT BOOKING RPC TESTS PASSED'
