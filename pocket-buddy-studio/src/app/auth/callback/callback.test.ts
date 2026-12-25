import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'

const mocks = vi.hoisted(() => ({
  exchange: vi.fn(),
  upsert: vi.fn(),
  maybeSingle: vi.fn(),
}))

vi.mock('next/headers', () => ({ cookies: async () => ({ getAll: () => [], set: vi.fn() }) }))
vi.mock('@supabase/ssr', () => ({
  createServerClient: () => ({ auth: { exchangeCodeForSession: mocks.exchange } }),
}))
vi.mock('@/lib/supabaseAdmin', () => ({
  supabaseAdmin: { from: () => ({ upsert: mocks.upsert }) },
}))

import { GET } from '@/app/auth/callback/route'

const ORIGIN = 'http://internal:3000'
const USER = { id: 'user-1', email: 'a@example.com', user_metadata: { full_name: '山田 太郎' } }

const locationOf = async (query: string, headers: Record<string, string> = {}) => {
  const res = await GET(new Request(`${ORIGIN}/auth/callback${query}`, { headers }))
  expect(res.status).toBe(307)
  return res.headers.get('location')
}

const failExchange = (error: unknown) =>
  mocks.exchange.mockResolvedValue({ data: { user: null, session: null }, error })

beforeEach(() => {
  vi.resetAllMocks()
  vi.spyOn(console, 'error').mockImplementation(() => {})
  mocks.exchange.mockResolvedValue({ data: { user: USER, session: {} }, error: null })
  mocks.upsert.mockReturnValue({ select: () => ({ maybeSingle: mocks.maybeSingle }) })
  mocks.maybeSingle.mockResolvedValue({ data: null, error: null })
})

afterEach(() => {
  vi.unstubAllEnvs()
  vi.restoreAllMocks()
})

describe('交換成功（同一ブラウザ）', () => {
  it('新規トレーナーは行を作成して /dashboard?welcome=true へ', async () => {
    mocks.maybeSingle.mockResolvedValue({ data: { created_at: '2026-01-01' }, error: null })
    expect(await locationOf('?code=abc')).toBe(`${ORIGIN}/dashboard?welcome=true`)
    expect(mocks.exchange).toHaveBeenCalledWith('abc')
    expect(mocks.upsert).toHaveBeenCalledWith(
      { id: 'user-1', name: '山田 太郎', email: 'a@example.com', profile_image_url: null },
      { onConflict: 'id', ignoreDuplicates: true },
    )
  })

  it('既存トレーナーは /dashboard へ', async () => {
    expect(await locationOf('?code=abc')).toBe(`${ORIGIN}/dashboard`)
  })

  it('next を引き継ぎ、既存クエリには & で welcome を足す', async () => {
    mocks.maybeSingle.mockResolvedValue({ data: { created_at: '2026-01-01' }, error: null })
    expect(await locationOf('?code=abc&next=%2Fclients%3Ftab%3Da')).toBe(
      `${ORIGIN}/clients?tab=a&welcome=true`,
    )
  })

  it('upsert が例外を投げてもリダイレクトは続ける', async () => {
    mocks.maybeSingle.mockRejectedValue(new Error('boom'))
    expect(await locationOf('?code=abc')).toBe(`${ORIGIN}/dashboard`)
  })
})

describe('交換失敗', () => {
  it.each([
    [400, 'validation_failed'],
    [400, 'bad_code_verifier'],
    [404, 'flow_state_not_found'],
    [403, 'flow_state_expired'],
  ])('別端末など（%i %s）は確認済みとしてログインへ', async (status, code) => {
    failExchange({ status, code })
    expect(await locationOf('?code=abc')).toBe(`${ORIGIN}/login?notice=email-confirmed`)
    expect(mocks.upsert).not.toHaveBeenCalled()
  })

  it.each([
    ['5xx', { status: 500 }],
    ['429', { status: 429, code: 'over_request_rate_limit' }],
    ['ネットワーク', { name: 'AuthRetryableFetchError', status: 0 }],
    ['status なし', { name: 'AuthUnknownError' }],
  ])('%s はエラーページへ', async (_label, error) => {
    failExchange(error)
    expect(await locationOf('?code=abc')).toBe(`${ORIGIN}/auth/auth-code-error`)
  })

  it('例外が投げられてもエラーページへ', async () => {
    mocks.exchange.mockRejectedValue(new Error('boom'))
    expect(await locationOf('?code=abc')).toBe(`${ORIGIN}/auth/auth-code-error`)
  })

  it('code / status だけを記録し、認証コードは残さない', async () => {
    failExchange({ status: 400, code: 'bad_code_verifier', message: 'secret-code' })
    await locationOf('?code=secret-code')
    const logged = JSON.stringify(vi.mocked(console.error).mock.calls)
    expect(logged).toContain('bad_code_verifier')
    expect(logged).toContain('400')
    expect(logged).not.toContain('secret-code')
  })
})

describe('code なし', () => {
  it('otp_expired は期限切れとしてエラーページへ', async () => {
    expect(
      await locationOf('?error=access_denied&error_code=otp_expired&error_description=expired'),
    ).toBe(`${ORIGIN}/auth/auth-code-error?reason=link-expired`)
    expect(mocks.exchange).not.toHaveBeenCalled()
  })

  it.each(['', '?error=access_denied&error_code=evil&error_description=evil'])(
    'その他（%s）は外部の文字列を載せずエラーページへ',
    async (query) => {
      expect(await locationOf(query)).toBe(`${ORIGIN}/auth/auth-code-error`)
    },
  )
})

describe('リダイレクトの base URL', () => {
  const headers = { 'x-forwarded-host': 'studio.test' }

  it('x-forwarded-host を全経路で使う', async () => {
    expect(await locationOf('?code=abc', headers)).toBe('https://studio.test/dashboard')
    failExchange({ status: 400 })
    expect(await locationOf('?code=abc', headers)).toBe(
      'https://studio.test/login?notice=email-confirmed',
    )
    failExchange({ status: 500 })
    expect(await locationOf('?code=abc', headers)).toBe('https://studio.test/auth/auth-code-error')
    expect(await locationOf('?error_code=otp_expired', headers)).toBe(
      'https://studio.test/auth/auth-code-error?reason=link-expired',
    )
    expect(await locationOf('', headers)).toBe('https://studio.test/auth/auth-code-error')
  })

  it('開発環境では x-forwarded-host を無視する', async () => {
    vi.stubEnv('NODE_ENV', 'development')
    expect(await locationOf('?code=abc', headers)).toBe(`${ORIGIN}/dashboard`)
  })
})
