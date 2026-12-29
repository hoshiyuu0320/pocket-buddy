import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest'
import {
  isBillingAllowedFor,
  isBillingConfigured,
  isStripeTestMode,
} from '@/lib/billing/stripe'

const TEST_KEY = 'sk_test_dummy'
const LIVE_KEY = 'sk_live_dummy'
const ALLOWED = 'owner@example.com'
const OTHER = 'other@example.com'

beforeEach(() => {
  // 実行環境の env に左右されないよう、毎回未設定から始める
  vi.stubEnv('STRIPE_SECRET_KEY', undefined)
  vi.stubEnv('BILLING_TEST_ALLOWLIST', undefined)
})

afterEach(() => {
  vi.unstubAllEnvs()
})

describe('isStripeTestMode', () => {
  it('sk_test_ で始まるキーのときだけ true', () => {
    vi.stubEnv('STRIPE_SECRET_KEY', TEST_KEY)
    expect(isStripeTestMode()).toBe(true)
  })

  it.each([LIVE_KEY, 'xsk_test_dummy', '', undefined])(
    'キーが %s なら false',
    (key) => {
      vi.stubEnv('STRIPE_SECRET_KEY', key)
      expect(isStripeTestMode()).toBe(false)
    }
  )
})

describe('isBillingAllowedFor', () => {
  describe('キー未設定', () => {
    it.each([undefined, ''])(
      'キーが %s ならリスト内のメールでも不許可',
      (key) => {
        vi.stubEnv('STRIPE_SECRET_KEY', key)
        vi.stubEnv('BILLING_TEST_ALLOWLIST', ALLOWED)
        expect(isBillingConfigured()).toBe(false)
        expect(isBillingAllowedFor(ALLOWED)).toBe(false)
      }
    )
  })

  describe('本番キー', () => {
    beforeEach(() => {
      vi.stubEnv('STRIPE_SECRET_KEY', LIVE_KEY)
    })

    it('リスト未設定で許可', () => {
      expect(isBillingAllowedFor(OTHER)).toBe(true)
    })

    it('リスト外のメールでも許可（リストは無視）', () => {
      vi.stubEnv('BILLING_TEST_ALLOWLIST', ALLOWED)
      expect(isBillingAllowedFor(OTHER)).toBe(true)
    })
  })

  describe('テストキー', () => {
    beforeEach(() => {
      vi.stubEnv('STRIPE_SECRET_KEY', TEST_KEY)
      vi.stubEnv('BILLING_TEST_ALLOWLIST', `${ALLOWED},second@example.com`)
    })

    it('リスト内のメールは許可（2件目以降も）', () => {
      expect(isBillingAllowedFor(ALLOWED)).toBe(true)
      expect(isBillingAllowedFor('second@example.com')).toBe(true)
    })

    it('メール側の大文字小文字・前後の空白は無視する', () => {
      expect(isBillingAllowedFor('  Owner@Example.COM ')).toBe(true)
    })

    it('リスト側の大文字小文字・空白・空要素は無視する', () => {
      vi.stubEnv(
        'BILLING_TEST_ALLOWLIST',
        ' second@example.com , ,  OWNER@Example.com ,'
      )
      expect(isBillingAllowedFor(ALLOWED)).toBe(true)
    })

    it('リスト外のメールは不許可', () => {
      expect(isBillingAllowedFor(OTHER)).toBe(false)
    })

    it.each([undefined, '', '   ', ' , ,, '])(
      'リストが %j なら誰も許可しない',
      (list) => {
        vi.stubEnv('BILLING_TEST_ALLOWLIST', list)
        expect(isBillingAllowedFor(ALLOWED)).toBe(false)
        expect(isBillingAllowedFor('')).toBe(false)
      }
    )

    it.each([null, undefined, '', '   '])(
      'メールが %j なら不許可（リストに空要素があっても）',
      (email) => {
        vi.stubEnv('BILLING_TEST_ALLOWLIST', `${ALLOWED},,`)
        expect(isBillingAllowedFor(email)).toBe(false)
      }
    )

    it.each([
      'owner@example.co',
      'wner@example.com',
      'xowner@example.com',
      'owner@example.com.example.org',
      'owner',
      `${ALLOWED},second@example.com`,
    ])('部分一致（%s）は不許可', (email) => {
      expect(isBillingAllowedFor(email)).toBe(false)
    })
  })
})
