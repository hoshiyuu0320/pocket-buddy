import { describe, it, expect } from 'vitest'
import { SIGNUP_FAILED_MESSAGE, mapSignupError } from '@/lib/auth/signupError'

describe('mapSignupError', () => {
  it('再送信の待ち時間は秒数入りで案内する（429 / レート制限コードより優先）', () => {
    expect(
      mapSignupError({
        status: 429,
        code: 'over_email_send_rate_limit',
        message: 'For security purposes, you can only request this after 51 seconds.',
      }),
    ).toBe('続けて送信することはできません。51秒ほど待ってから再度お試しください')
  })

  it.each([
    [{ code: 'over_email_send_rate_limit' }],
    [{ code: 'over_request_rate_limit' }],
    [{ message: 'Email rate limit exceeded' }],
    [{ status: 429 }],
  ])('レート制限 %o → 時間をおく案内', (error) => {
    expect(mapSignupError(error)).toBe(
      '短時間にリクエストが集中しています。しばらく時間をおいてから再度お試しください',
    )
  })

  it.each([
    [{ code: 'user_already_exists', status: 422 }],
    [{ code: 'email_exists', status: 422 }],
    [{ message: 'User already registered' }],
  ])('登録済み %o → ログインの案内', (error) => {
    expect(mapSignupError(error)).toBe(
      'このメールアドレスはすでに登録されている可能性があります。ログインをお試しください',
    )
  })

  it.each([
    [{ code: 'weak_password', status: 422 }],
    [{ message: 'Password should be at least 6 characters.' }],
  ])('弱いパスワード %o', (error) => {
    expect(mapSignupError(error)).toContain('パスワードが簡単すぎます')
  })

  it.each([
    [{ code: 'email_address_invalid', status: 400 }],
    [{ code: 'email_address_not_authorized', status: 400 }],
    [{ message: 'Unable to validate email address: invalid format' }],
    [{ message: 'Email address "a@example.com" is invalid' }],
  ])('使用できないメールアドレス %o', (error) => {
    expect(mapSignupError(error)).toContain('このメールアドレスは使用できません')
  })

  it.each([[{ code: 'signup_disabled' }], [{ code: 'email_provider_disabled' }]])(
    '登録停止中 %o',
    (error) => {
      expect(mapSignupError(error)).toContain('新規登録を受け付けていません')
    },
  )

  it.each([
    [new TypeError('Failed to fetch')],
    [{ status: 500, code: 'unexpected_failure', message: 'boom' }],
    ['some string'],
    [null],
    [undefined],
  ])('その他 %o → 汎用文', (error) => {
    expect(mapSignupError(error)).toBe(SIGNUP_FAILED_MESSAGE)
  })
})
