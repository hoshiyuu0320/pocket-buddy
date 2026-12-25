import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'

const mocks = vi.hoisted(() => ({
  signUp: vi.fn(),
  saveUserConsents: vi.fn(),
  fetch: vi.fn(),
}))

vi.mock('@/lib/supabase', () => ({ supabase: { auth: { signUp: mocks.signUp } } }))
vi.mock('@/lib/supabase/saveUserConsents', () => ({ saveUserConsents: mocks.saveUserConsents }))

import { TRAINER_CREATE_FAILED_MESSAGE, signUpTrainer } from '@/lib/auth/signUpTrainer'
import { SIGNUP_FAILED_MESSAGE } from '@/lib/auth/signupError'

const INPUT = { fullName: '山田 太郎', email: 'a@example.com', password: 'password1' }
const USER = { id: 'user-1', identities: [{ id: 'identity-1' }] }

beforeEach(() => {
  vi.resetAllMocks()
  vi.stubGlobal('location', { origin: 'https://studio.test' })
  vi.stubGlobal('fetch', mocks.fetch)
  vi.spyOn(console, 'error').mockImplementation(() => {})
  mocks.signUp.mockResolvedValue({ data: { user: USER, session: null }, error: null })
  mocks.saveUserConsents.mockResolvedValue(undefined)
  mocks.fetch.mockResolvedValue(Response.json({ status: 'ok' }))
})

afterEach(() => {
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

const expectNoFollowUp = () => {
  expect(mocks.saveUserConsents).not.toHaveBeenCalled()
  expect(mocks.fetch).not.toHaveBeenCalled()
}

describe('signUpTrainer', () => {
  it('signUp → 同意の記録 → トレーナー作成の順に呼び、confirmation_sent を返す', async () => {
    expect(await signUpTrainer(INPUT)).toEqual({ status: 'confirmation_sent' })

    expect(mocks.signUp).toHaveBeenCalledWith({
      email: INPUT.email,
      password: INPUT.password,
      options: {
        emailRedirectTo: 'https://studio.test/auth/callback',
        data: { full_name: INPUT.fullName },
      },
    })
    expect(mocks.saveUserConsents).toHaveBeenCalledWith({ userId: 'user-1', userType: 'trainer' })
    const [url, init] = mocks.fetch.mock.calls[0]
    expect(url).toBe('/api/trainers/create')
    expect(init.method).toBe('POST')
    expect(JSON.parse(init.body)).toEqual({
      userId: 'user-1',
      name: INPUT.fullName,
      email: INPUT.email,
    })
    const order = [mocks.signUp, mocks.saveUserConsents, mocks.fetch].map(
      (m) => m.mock.invocationCallOrder[0],
    )
    expect(order).toEqual([...order].sort((a, b) => a - b))
  })

  it('セッションがあれば signed_in', async () => {
    mocks.signUp.mockResolvedValue({
      data: { user: USER, session: { access_token: 'AT' } },
      error: null,
    })
    expect(await signUpTrainer(INPUT)).toEqual({ status: 'signed_in' })
  })

  it('signUp のエラーは日本語に変換し、以降の処理をしない', async () => {
    mocks.signUp.mockResolvedValue({
      data: { user: null, session: null },
      error: {
        status: 429,
        message: 'For security purposes, you can only request this after 51 seconds.',
      },
    })
    expect(await signUpTrainer(INPUT)).toEqual({
      status: 'error',
      message: '続けて送信することはできません。51秒ほど待ってから再度お試しください',
    })
    expect(console.error).toHaveBeenCalled()
    expectNoFollowUp()
  })

  it('signUp が例外を投げても error を返す', async () => {
    mocks.signUp.mockRejectedValue(new TypeError('Failed to fetch'))
    expect(await signUpTrainer(INPUT)).toEqual({ status: 'error', message: SIGNUP_FAILED_MESSAGE })
    expectNoFollowUp()
  })

  it('登録済みメール（identities が空）は confirmation_sent とし、以降の処理をしない', async () => {
    mocks.signUp.mockResolvedValue({
      data: { user: { id: 'dummy', identities: [] }, session: null },
      error: null,
    })
    expect(await signUpTrainer(INPUT)).toEqual({ status: 'confirmation_sent' })
    expectNoFollowUp()
  })

  it('user が無ければ汎用エラー', async () => {
    mocks.signUp.mockResolvedValue({ data: { user: null, session: null }, error: null })
    expect(await signUpTrainer(INPUT)).toEqual({ status: 'error', message: SIGNUP_FAILED_MESSAGE })
    expectNoFollowUp()
  })

  it('同意の記録が例外を投げても登録を続ける', async () => {
    mocks.saveUserConsents.mockRejectedValue(new Error('boom'))
    expect(await signUpTrainer(INPUT)).toEqual({ status: 'confirmation_sent' })
    expect(mocks.fetch).toHaveBeenCalledTimes(1)
  })

  it.each([
    ['JSON のエラー', () => Response.json({ error: 'raw db error' }, { status: 500 })],
    ['JSON でないエラー', () => new Response('<html>', { status: 502 })],
  ])('トレーナー作成の失敗（%s）は生のエラーを出さない', async (_label, response) => {
    mocks.fetch.mockResolvedValue(response())
    expect(await signUpTrainer(INPUT)).toEqual({
      status: 'error',
      message: TRAINER_CREATE_FAILED_MESSAGE,
    })
    expect(console.error).toHaveBeenCalled()
  })

  it('トレーナー作成の fetch が例外を投げても error を返す', async () => {
    mocks.fetch.mockRejectedValue(new TypeError('Failed to fetch'))
    expect(await signUpTrainer(INPUT)).toEqual({
      status: 'error',
      message: TRAINER_CREATE_FAILED_MESSAGE,
    })
  })
})
