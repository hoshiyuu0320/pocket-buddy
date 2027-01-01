import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest'
import { NextRequest } from 'next/server'

const mocks = vi.hoisted(() => ({
  getAuthenticatedUser: vi.fn(),
  from: vi.fn(),
  stripeConstructor: vi.fn(),
  customersCreate: vi.fn(),
  checkoutCreate: vi.fn(),
  portalCreate: vi.fn(),
  subscriptionsList: vi.fn(),
}))

vi.mock('@/lib/supabase/server', () => ({
  getAuthenticatedUser: mocks.getAuthenticatedUser,
}))
vi.mock('@/lib/supabaseAdmin', () => ({
  supabaseAdmin: { from: mocks.from },
}))
// 判定ヘルパー（@/lib/billing/stripe）は本物を使い、SDK だけ差し替える
vi.mock('stripe', () => ({
  default: class {
    customers = { create: mocks.customersCreate }
    checkout = { sessions: { create: mocks.checkoutCreate } }
    subscriptions = { list: mocks.subscriptionsList }
    billingPortal = { sessions: { create: mocks.portalCreate } }
    constructor(key: string) {
      mocks.stripeConstructor(key)
    }
  },
}))

const TEST_KEY = 'sk_test_dummy'
const LIVE_KEY = 'sk_live_dummy'
const ALLOWED = 'owner@example.com'
const OTHER = 'other@example.com'
const CHECKOUT_URL = 'https://checkout.example.com/session'
const PORTAL_URL = 'https://portal.example.com/session'

const BILLING_ROW = {
  stripe_customer_id: 'cus_test_1',
  subscription_status: 'active',
  current_period_end: '2027-01-29T00:00:00.000Z',
  cancel_at_period_end: true,
}

function setUser(email: string | undefined) {
  mocks.getAuthenticatedUser.mockResolvedValue({ id: 'trainer-1', email })
}

/** trainers.email を指定して supabaseAdmin.from(...).select().eq().maybeSingle() を差し替える */
function setTrainerEmail(email: string) {
  const rows: Record<string, unknown> = {
    trainers: {
      id: 'trainer-1',
      email,
      subscription_plan: 'pro',
      trial_ends_at: null,
    },
    trainer_billing: BILLING_ROW,
  }
  mocks.from.mockImplementation((table: string) => ({
    select: () => ({
      eq: () => ({
        maybeSingle: async () => ({ data: rows[table], error: null }),
      }),
    }),
  }))
}

// getStripe() のクライアントはモジュール内に保持されるため、テストごとに読み込み直す
async function postCheckout() {
  const { POST } = await import('@/app/api/billing/checkout/route')
  return POST(
    new NextRequest('http://localhost:3000/api/billing/checkout', {
      method: 'POST',
      body: JSON.stringify({ plan: 'pro' }),
    })
  )
}

async function postPortal() {
  const { POST } = await import('@/app/api/billing/portal/route')
  return POST(
    new NextRequest('http://localhost:3000/api/billing/portal', {
      method: 'POST',
    })
  )
}

async function getStatus() {
  const { GET } = await import('@/app/api/billing/status/route')
  return GET()
}

function expectNoSideEffects() {
  expect(mocks.from).not.toHaveBeenCalled()
  expect(mocks.stripeConstructor).not.toHaveBeenCalled()
  expect(mocks.customersCreate).not.toHaveBeenCalled()
  expect(mocks.checkoutCreate).not.toHaveBeenCalled()
  expect(mocks.portalCreate).not.toHaveBeenCalled()
  expect(mocks.subscriptionsList).not.toHaveBeenCalled()
}

beforeEach(() => {
  vi.resetModules()
  vi.resetAllMocks()
  vi.stubEnv('STRIPE_SECRET_KEY', TEST_KEY)
  vi.stubEnv('BILLING_TEST_ALLOWLIST', ALLOWED)
  vi.stubEnv('STRIPE_PRICE_PRO', 'price_pro_123')
  vi.stubEnv('STRIPE_PRICE_BUSINESS', 'price_biz_456')
  setUser(ALLOWED)
  setTrainerEmail(ALLOWED)
  mocks.checkoutCreate.mockResolvedValue({ id: 'cs_1', url: CHECKOUT_URL })
  mocks.portalCreate.mockResolvedValue({ url: PORTAL_URL })
  mocks.subscriptionsList.mockResolvedValue({ data: [] })
})

afterEach(() => {
  vi.unstubAllEnvs()
})

describe.each([
  { name: 'checkout', call: postCheckout, url: CHECKOUT_URL },
  { name: 'portal', call: postPortal, url: PORTAL_URL },
])('POST /api/billing/$name', ({ call, url }) => {
  it('テストキー + リスト外 → 403。DB も Stripe も呼ばない', async () => {
    setUser(OTHER)
    setTrainerEmail(OTHER)
    const res = await call()
    expect(res.status).toBe(403)
    expect(await res.json()).toEqual({ error: 'BILLING_TEST_MODE_RESTRICTED' })
    expectNoSideEffects()
  })

  it('trainers.email だけがリスト内でも 403（判定は user.email）', async () => {
    setUser(OTHER)
    setTrainerEmail(ALLOWED)
    const res = await call()
    expect(res.status).toBe(403)
    expectNoSideEffects()
  })

  it('テストキー + リスト内 → url を返す', async () => {
    const res = await call()
    expect(res.status).toBe(200)
    expect(await res.json()).toEqual({ url })
  })

  it('本番キー + リスト未設定 → 誰でも通る', async () => {
    vi.stubEnv('STRIPE_SECRET_KEY', LIVE_KEY)
    vi.stubEnv('BILLING_TEST_ALLOWLIST', undefined)
    setUser(OTHER)
    const res = await call()
    expect(res.status).toBe(200)
    expect(await res.json()).toEqual({ url })
  })

  it('キー未設定 → 従来どおり 503', async () => {
    vi.stubEnv('STRIPE_SECRET_KEY', undefined)
    const res = await call()
    expect(res.status).toBe(503)
    expect(await res.json()).toEqual({ error: 'BILLING_NOT_CONFIGURED' })
    expectNoSideEffects()
  })
})

describe('GET /api/billing/status', () => {
  it('billingConfigured だけがリスト内外で変わり、他の項目は同じ', async () => {
    const allowedRes = await getStatus()
    setUser(OTHER)
    const otherRes = await getStatus()
    expect(allowedRes.status).toBe(200)
    expect(otherRes.status).toBe(200)

    const allowed = await allowedRes.json()
    const other = await otherRes.json()
    expect(allowed).toEqual({
      billingConfigured: true,
      plan: 'pro',
      effectivePlan: 'pro',
      isTrial: false,
      trialDaysLeft: null,
      trialEndsAt: null,
      subscriptionStatus: 'active',
      currentPeriodEnd: BILLING_ROW.current_period_end,
      cancelAtPeriodEnd: true,
      hasStripeCustomer: true,
    })
    expect(other).toEqual({ ...allowed, billingConfigured: false })
  })
})
