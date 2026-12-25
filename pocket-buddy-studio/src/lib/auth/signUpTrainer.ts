import { supabase } from '@/lib/supabase';
import { saveUserConsents } from '@/lib/supabase/saveUserConsents';
import { SIGNUP_FAILED_MESSAGE, mapSignupError } from '@/lib/auth/signupError';

export const TRAINER_CREATE_FAILED_MESSAGE =
  'トレーナー情報の登録に失敗しました。時間をおいて再度お試しください';

export type SignUpResult =
  | { status: 'confirmation_sent' }
  | { status: 'signed_in' }
  | { status: 'error'; message: string };

type SignUpInput = { fullName: string; email: string; password: string };

async function requestSignUp({ fullName, email, password }: SignUpInput) {
  const { data, error } = await supabase.auth.signUp({
    email,
    password,
    options: {
      emailRedirectTo: `${location.origin}/auth/callback`,
      data: { full_name: fullName },
    },
  });
  if (error) throw error;
  return data;
}

/** トレーナーの新規登録。例外は投げず、失敗時はユーザー向けメッセージを返す。 */
export async function signUpTrainer(input: SignUpInput): Promise<SignUpResult> {
  let data: Awaited<ReturnType<typeof requestSignUp>>;
  try {
    data = await requestSignUp(input);
  } catch (error) {
    console.error('Signup error:', error);
    return { status: 'error', message: mapSignupError(error) };
  }

  const user = data?.user;
  if (!user) {
    console.error('Signup error: user がレスポンスに含まれていません');
    return { status: 'error', message: SIGNUP_FAILED_MESSAGE };
  }

  // 登録済みメールの場合、Supabase は identities が空のダミーユーザーを返す。
  // 登録の有無を明かさないため、通常の登録と同じ結果にする。
  if (user.identities?.length === 0) {
    return { status: 'confirmation_sent' };
  }

  // 規約・ポリシーへの同意を記録（ベストエフォート、失敗してもサインアップは継続）
  try {
    await saveUserConsents({ userId: user.id, userType: 'trainer' });
  } catch (error) {
    console.error('Consent save error:', error);
  }

  try {
    const res = await fetch('/api/trainers/create', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ userId: user.id, name: input.fullName, email: input.email }),
    });
    if (!res.ok) {
      const body = await res.json().catch(() => null);
      console.error('Trainer create error:', res.status, body);
      return { status: 'error', message: TRAINER_CREATE_FAILED_MESSAGE };
    }
  } catch (error) {
    console.error('Trainer create error:', error);
    return { status: 'error', message: TRAINER_CREATE_FAILED_MESSAGE };
  }

  return { status: data.session ? 'signed_in' : 'confirmation_sent' };
}
