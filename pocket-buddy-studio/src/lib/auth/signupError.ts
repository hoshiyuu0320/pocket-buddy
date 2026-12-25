export const SIGNUP_FAILED_MESSAGE = '登録に失敗しました。時間をおいて再度お試しください';

const RATE_LIMIT_MESSAGE =
  '短時間にリクエストが集中しています。しばらく時間をおいてから再度お試しください';

const ALREADY_REGISTERED_MESSAGE =
  'このメールアドレスはすでに登録されている可能性があります。ログインをお試しください';

const WEAK_PASSWORD_MESSAGE =
  'パスワードが簡単すぎます。より長く、推測されにくいパスワードを設定してください';

const INVALID_EMAIL_MESSAGE =
  'このメールアドレスは使用できません。入力内容をご確認ください';

const SIGNUP_DISABLED_MESSAGE = '現在、メールアドレスでの新規登録を受け付けていません';

type ErrorLike = { code?: unknown; status?: unknown; message?: unknown } | null;

/** signUp のエラー（または投げられた例外）をユーザー向けの日本語メッセージに変換する。 */
export function mapSignupError(error: unknown): string {
  const err = (typeof error === 'object' ? error : null) as ErrorLike;
  const code = typeof err?.code === 'string' ? err.code : '';
  const status = typeof err?.status === 'number' ? err.status : undefined;
  const message = typeof err?.message === 'string' ? err.message.toLowerCase() : '';

  // 待ち時間つきのエラーも code / status はレート制限と同じなので、先に判定する
  const waitSeconds = message.match(/you can only request this after (\d+) seconds?/)?.[1];
  if (waitSeconds) {
    return `続けて送信することはできません。${waitSeconds}秒ほど待ってから再度お試しください`;
  }
  if (
    code === 'over_email_send_rate_limit' ||
    code === 'over_request_rate_limit' ||
    status === 429 ||
    message.includes('rate limit')
  ) {
    return RATE_LIMIT_MESSAGE;
  }
  if (
    code === 'user_already_exists' ||
    code === 'email_exists' ||
    message.includes('already registered')
  ) {
    return ALREADY_REGISTERED_MESSAGE;
  }
  if (code === 'weak_password' || message.includes('password should be')) {
    return WEAK_PASSWORD_MESSAGE;
  }
  if (
    code === 'email_address_invalid' ||
    code === 'email_address_not_authorized' ||
    message.includes('unable to validate email address') ||
    /email address .*is invalid/.test(message)
  ) {
    return INVALID_EMAIL_MESSAGE;
  }
  if (code === 'signup_disabled' || code === 'email_provider_disabled') {
    return SIGNUP_DISABLED_MESSAGE;
  }
  return SIGNUP_FAILED_MESSAGE;
}
