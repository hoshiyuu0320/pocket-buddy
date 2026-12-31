-- =============================================================================
-- Migration: get_my_sessions_cancellation
-- クライアント予約 Phase B-2（#151）: get_my_sessions の戻り列に cancelled_by / cancelled_at を足す
--
-- 仕様: docs/tasks/2026-12-31-client-booking-ui-plan.md §1
-- テスト: supabase/tests/sessions_rls_test.sql
--
-- 目的: アプリで「誰が・いつキャンセルしたか」を出す。引数と絞り込みは変えない。
--   memo と cancel_reason は返さない（理由を顧客に見せるかは未決定）
-- DROP する理由: 戻り列は CREATE OR REPLACE では変えられない。
--   依存するものがあれば気づけるよう、CASCADE は付けない
-- 旧アプリへの影響: なし（増えた列は無視される）
-- 適用順: 20261231000000_client_booking_rpc.sql（sessions の列を足す）の後
-- =============================================================================

DROP FUNCTION public.get_my_sessions(timestamptz, timestamptz, uuid[]);

-- SECURITY DEFINER の理由: 顧客は sessions を直接読めない。行は client_id = auth.uid()、
-- 列は RETURNS TABLE の許可リストで絞る
CREATE FUNCTION public.get_my_sessions(
  p_from timestamptz DEFAULT NULL,
  p_before timestamptz DEFAULT NULL,
  p_ids uuid[] DEFAULT NULL
)
RETURNS TABLE (
  id uuid,
  trainer_id uuid,
  client_id uuid,
  session_date timestamptz,
  duration_minutes integer,
  status text,
  session_type text,
  ticket_id uuid,
  recurrence_group_id uuid,
  created_at timestamptz,
  updated_at timestamptz,
  cancelled_by text,
  cancelled_at timestamptz
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  -- memo と cancel_reason は意図的に選ばない。列を足すときは
  -- 「顧客に見せてよい列か」を判断したうえで RETURNS TABLE と両方に追加する
  SELECT
    s.id,
    s.trainer_id,
    s.client_id,
    s.session_date,
    s.duration_minutes,
    s.status,
    s.session_type,
    s.ticket_id,
    s.recurrence_group_id,
    s.created_at,
    s.updated_at,
    s.cancelled_by,
    s.cancelled_at
  FROM public.sessions s
  WHERE s.client_id = auth.uid()
    AND (p_from IS NULL OR s.session_date >= p_from)
    AND (p_before IS NULL OR s.session_date < p_before)
    AND (p_ids IS NULL OR s.id = ANY (p_ids));
$$;

COMMENT ON FUNCTION public.get_my_sessions(timestamptz, timestamptz, uuid[]) IS
  '呼び出した顧客本人（client_id = auth.uid()）のセッションを、列の許可リストで返す。'
  'memo（トレーナー専用の内輪メモ）と cancel_reason は返さない。顧客は sessions を直接読めず、'
  'この関数経由でのみ読む。'
  'p_from（以上）/ p_before（未満）/ p_ids は本人のセッション内での絞り込み。'
  '並び順・件数は呼び出し側（PostgREST の order / limit）で指定する。'
  '仕様: supabase/migrations/20260913000300_sessions_client_rpc.sql、'
  'docs/tasks/2026-12-31-client-booking-ui-plan.md';

-- DROP で権限も消えるので付け直す。service_role は今まで既定の権限で持っていたので、同じ結果になるよう明示する
REVOKE ALL ON FUNCTION public.get_my_sessions(timestamptz, timestamptz, uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_sessions(timestamptz, timestamptz, uuid[]) TO authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 確かめる（違えば例外で止め、この migration ごと戻す）
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  v_fn       constant regprocedure :=
    'public.get_my_sessions(timestamptz, timestamptz, uuid[])'::regprocedure;
  v_result   text := pg_get_function_result(v_fn);
  v_grantees text;
BEGIN
  IF v_result IS DISTINCT FROM
       'TABLE(id uuid, trainer_id uuid, client_id uuid, '
       'session_date timestamp with time zone, duration_minutes integer, status text, '
       'session_type text, ticket_id uuid, recurrence_group_id uuid, '
       'created_at timestamp with time zone, updated_at timestamp with time zone, '
       'cancelled_by text, cancelled_at timestamp with time zone)' THEN
    RAISE EXCEPTION 'get_my_sessions の戻り列が想定と違う: %', v_result;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_proc p
     WHERE p.oid = v_fn
       AND p.prosecdef
       AND p.provolatile = 's'
       AND p.pronargdefaults = 3
       AND 'search_path=""' = ANY (p.proconfig)
  ) THEN
    RAISE EXCEPTION 'get_my_sessions の SECURITY DEFINER・STABLE・引数の既定値・search_path が想定と違う';
  END IF;

  -- EXECUTE（オーナー以外で持つロール）
  SELECT string_agg(g.name, ',' ORDER BY g.name)
    INTO v_grantees
    FROM (
      SELECT CASE WHEN a.grantee = 0 THEN 'PUBLIC' ELSE a.grantee::regrole::text END AS name
        FROM pg_proc p,
             aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) AS a
       WHERE p.oid = v_fn
         AND a.grantee <> p.proowner
    ) AS g;
  IF v_grantees IS DISTINCT FROM 'authenticated,service_role' THEN
    RAISE EXCEPTION 'get_my_sessions の EXECUTE が想定と違う: %', coalesce(v_grantees, 'なし');
  END IF;
END $$;
