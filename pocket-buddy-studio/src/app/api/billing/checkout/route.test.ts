import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest'
import { NextRequest } from 'next/server'

const mocks = vi.hoisted(() => ({
  getAuthenticatedUser: vi.fn(),
  from: vi.fn(),
  upsert: vi.fn(),
  customersCreate: vi.fn(),
  checkoutCreate: vi.fn(),
  subscriptionsList: vi.fn(),
  subscriptionsUpdate: vi.fn(),
}))

vi.mock('@/lib/supabase/server', () => ({
  getAuthenticatedUser: mocks.getAuthenticatedUser,
}))
vi.mock('@/lib/supabaseAdmin', () => ({
  supabaseAdmin: { from: mocks.from },
}))
// 判定ヘルパー（@/lib/billing/*）は本物を使い、SDK だけ差し替える
vi.mock('stripe', () => ({
  default: class {
    customers = { create: mocks.customersCreate }
    checkout = { sessions: { create: mocks.checkoutCreate } }
    subscriptions = {
      list: mocks.subscriptionsList,
      update: mocks.subscriptionsUpdate,
    }
  },
}))

const ALLOWED = 'owner@example.com'
const ORIGIN = 'http://localhost:3000'
const PRICE_PRO = 'price_pro_123'
const PRICE_BUSINESS = 'price_biz_456'
const CHECKOUT_URL = 'https://checkout.example.com/session'
const SUCCESS_URL = `${ORIGIN}/settings/billing?checkout=success`

type Plan = 'free' | 'pro' | 'business'

function setDb({
  plan = 'pro',
  customerId = 'cus_1',
}: { plan?: Plan; customerId?: string | null } = {}) {
  const rows: Record<string, unknown> = {
    trainers: { id: 'trainer-1', email: ALLOWED, subscription_plan: plan },
    trainer_billing: customerId ? { stripe_customer_id: customerId } : null,
  }
  mocks.from.mockImplementation((table: string) => ({
    select: () => ({
      eq: () => ({
        maybeSingle: async () => ({ data: rows[table], error: null }),
      }),
    }),
    upsert: mocks.upsert,
  }))
}

function makeSub(overrides: Record<string, unknown> = {}, priceId = PRICE_PRO) {
  return {
    id: 'sub_1',
    status: 'active',
    cancel_at_period_end: false,
    cancel_at: null,
    items: { data: [{ id: 'si_1', price: { id: priceId } }] },
    ...overrides,
  }
}

function setSubs(...subs: unknown[]) {
  mocks.subscriptionsList.mockResolvedValue({ data: subs })
}

// getStripe() のクライアントはモジュール内に保持されるため、テストごとに読み込み直す
async function postCheckout(plan: 'pro' | 'business') {
  const { POST } = await import('@/app/api/billing/checkout/route')
  return POST(
    new NextRequest(`${ORIGIN}/api/billing/checkout`, {
      method: 'POST',
      headers: { origin: ORIGIN },
      body: JSON.stringify({ plan }),
    })
  )
}

function expectNoCheckout() {
  expect(mocks.customersCreate).not.toHaveBeenCalled()
  expect(mocks.checkoutCreate).not.toHaveBeenCalled()
  expect(mocks.upsert).not.toHaveBeenCalled()
}

/** 409 で、Stripe 側を何も変更していないこと */
async function expectConflict(res: Response, error: string) {
  expect(res.status).toBe(409)
  expect(await res.json()).toEqual({ error })
  expect(mocks.subscriptionsUpdate).not.toHaveBeenCalled()
  expectNoCheckout()
}

/** アップグレードが正確な引数で1回だけ実行されたこと */
async function expectUpgraded(
  res: Response,
  cancellation: Record<string, unknown> = {}
) {
  expect(res.status).toBe(200)
  expect(await res.json()).toEqual({ url: SUCCESS_URL })
  expect(mocks.subscriptionsUpdate.mock.calls).toStrictEqual([
    [
      'sub_1',
      {
        items: [{ id: 'si_1', price: PRICE_BUSINESS }],
        proration_behavior: 'create_prorations',
        ...cancellation,
      },
    ],
  ])
  expectNoCheckout()
}

/** 従来どおりの Checkout が作られたこと */
async function expectCheckout(res: Response, customer: string) {
  expect(res.status).toBe(200)
  expect(await res.json()).toEqual({ url: CHECKOUT_URL })
  expect(mocks.checkoutCreate.mock.calls).toStrictEqual([
    [
      {
        mode: 'subscription',
        customer,
        line_items: [{ price: PRICE_BUSINESS, quantity: 1 }],
        allow_promotion_codes: true,
        client_reference_id: 'trainer-1',
        subscription_data: { metadata: { trainer_id: 'trainer-1' } },
        success_url: SUCCESS_URL,
        cancel_url: `${ORIGIN}/settings/billing?checkout=cancel`,
      },
    ],
  ])
  expect(mocks.subscriptionsUpdate).not.toHaveBeenCalled()
}

beforeEach(() => {
  vi.resetModules()
  vi.resetAllMocks()
  vi.spyOn(console, 'error').mockImplementation(() => {})
  vi.stubEnv('STRIPE_SECRET_KEY', 'sk_test_dummy')
  vi.stubEnv('BILLING_TEST_ALLOWLIST', ALLOWED)
  vi.stubEnv('STRIPE_PRICE_PRO', PRICE_PRO)
  vi.stubEnv('STRIPE_PRICE_BUSINESS', PRICE_BUSINESS)
  mocks.getAuthenticatedUser.mockResolvedValue({
    id: 'trainer-1',
    email: ALLOWED,
  })
  setDb()
  setSubs()
  mocks.upsert.mockResolvedValue({ error: null })
  mocks.customersCreate.mockResolvedValue({ id: 'cus_new' })
  mocks.checkoutCreate.mockResolvedValue({ id: 'cs_1', url: CHECKOUT_URL })
  mocks.subscriptionsUpdate.mockResolvedValue({ id: 'sub_1' })
})

afterEach(() => {
  vi.unstubAllEnvs()
  vi.restoreAllMocks()
})

describe('継続中の契約あり: アップグレード', () => {
  it.each(['active', 'trialing'])(
    '%s の pro → business は既存契約の価格を差し替える',
    async (status) => {
      setSubs(makeSub({ status }))
      await expectUpgraded(await postCheckout('business'))
      expect(mocks.subscriptionsList.mock.calls).toStrictEqual([
        [{ customer: 'cus_1', limit: 100 }],
      ])
    }
  )

  it('cancel_at のみの解約予定 → cancel_at だけを解除する', async () => {
    setSubs(makeSub({ cancel_at: 1800000000 }))
    await expectUpgraded(await postCheckout('business'), { cancel_at: '' })
  })

  it('cancel_at_period_end の解約予定 → cancel_at_period_end だけを解除する', async () => {
    setSubs(makeSub({ cancel_at_period_end: true, cancel_at: 1800000000 }))
    await expectUpgraded(await postCheckout('business'), {
      cancel_at_period_end: false,
    })
  })

  it('DB のプランが古くても Stripe の price で判定する', async () => {
    setDb({ plan: 'business' })
    setSubs(makeSub())
    await expectUpgraded(await postCheckout('business'))
  })

  it('incomplete が混ざっていても継続中の1件だけを対象にする', async () => {
    setSubs(makeSub({ id: 'sub_0', status: 'incomplete' }), makeSub())
    await expectUpgraded(await postCheckout('business'))
  })
})

describe('継続中の契約あり: 変更しない', () => {
  it.each([
    { name: '解約予定なし', overrides: {} },
    { name: 'cancel_at あり', overrides: { cancel_at: 1800000000 } },
    {
      name: 'cancel_at_period_end あり',
      overrides: { cancel_at_period_end: true },
    },
  ])('同一プラン（$name）→ 409', async ({ overrides }) => {
    setSubs(makeSub(overrides))
    await expectConflict(await postCheckout('pro'), 'ALREADY_ON_PLAN')
  })

  it('下位プラン指定 → 409', async () => {
    setDb({ plan: 'business' })
    setSubs(makeSub({}, PRICE_BUSINESS))
    await expectConflict(await postCheckout('pro'), 'DOWNGRADE_NOT_SUPPORTED')
  })

  it('未知の price は trainers.subscription_plan で同一プランと判定する', async () => {
    setDb({ plan: 'business' })
    setSubs(makeSub({}, 'price_old'))
    await expectConflict(await postCheckout('business'), 'ALREADY_ON_PLAN')
  })

  it.each(['past_due', 'unpaid', 'paused'])('%s → 409', async (status) => {
    setSubs(makeSub({ status }))
    await expectConflict(
      await postCheckout('business'),
      'SUBSCRIPTION_PAYMENT_ISSUE'
    )
  })

  it('2件 → 409。customer と subscription id をログに残す', async () => {
    setSubs(makeSub(), makeSub({ id: 'sub_2' }))
    await expectConflict(
      await postCheckout('business'),
      'MULTIPLE_SUBSCRIPTIONS'
    )
    expect(console.error).toHaveBeenCalledWith(expect.any(String), {
      customerId: 'cus_1',
      subscriptionIds: ['sub_1', 'sub_2'],
    })
  })
})

describe('契約なし: 従来の Checkout', () => {
  it('customer なし → list を呼ばず customer を作成して Checkout', async () => {
    setDb({ plan: 'free', customerId: null })
    await expectCheckout(await postCheckout('business'), 'cus_new')
    expect(mocks.subscriptionsList).not.toHaveBeenCalled()
    expect(mocks.customersCreate.mock.calls).toStrictEqual([
      [{ email: ALLOWED, metadata: { trainer_id: 'trainer-1' } }],
    ])
    expect(mocks.upsert).toHaveBeenCalledTimes(1)
  })

  it.each([
    { name: 'list が空', subs: [] },
    { name: 'incomplete のみ', subs: [makeSub({ status: 'incomplete' })] },
  ])('customer あり・$name → 既存 customer で Checkout', async ({ subs }) => {
    setSubs(...subs)
    await expectCheckout(await postCheckout('business'), 'cus_1')
    expect(mocks.customersCreate).not.toHaveBeenCalled()
  })
})

describe('異常系', () => {
  it('update が失敗 → 500。Checkout にフォールバックしない', async () => {
    setSubs(makeSub())
    mocks.subscriptionsUpdate.mockRejectedValue(new Error('stripe error'))
    const res = await postCheckout('business')
    expect(res.status).toBe(500)
    expectNoCheckout()
  })

  it('list が失敗 → 500。Checkout にフォールバックしない', async () => {
    mocks.subscriptionsList.mockRejectedValue(new Error('stripe error'))
    const res = await postCheckout('business')
    expect(res.status).toBe(500)
    expect(mocks.subscriptionsUpdate).not.toHaveBeenCalled()
    expectNoCheckout()
  })

  it('許可リスト外 → 403。list も update も呼ばない', async () => {
    mocks.getAuthenticatedUser.mockResolvedValue({
      id: 'trainer-1',
      email: 'other@example.com',
    })
    setSubs(makeSub())
    const res = await postCheckout('business')
    expect(res.status).toBe(403)
    expect(mocks.subscriptionsList).not.toHaveBeenCalled()
    expect(mocks.subscriptionsUpdate).not.toHaveBeenCalled()
    expectNoCheckout()
  })
})
