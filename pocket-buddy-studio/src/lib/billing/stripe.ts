import Stripe from 'stripe'

/**
 * Stripe クライアントの遅延初期化。
 *
 * STRIPE_SECRET_KEY はオーナー申請中で未設定の可能性があるため、
 * module スコープでは絶対に参照しない。env 未設定でも import 自体は安全で、
 * ビルド・デプロイ・他機能に影響しない。
 */

let stripeClient: Stripe | null = null

/** STRIPE_SECRET_KEY が設定されているか（課金機能が有効か） */
export function isBillingConfigured(): boolean {
  return Boolean(process.env.STRIPE_SECRET_KEY)
}

/** Stripe のテストキー（sk_test_）で動いているか */
export function isStripeTestMode(): boolean {
  return (process.env.STRIPE_SECRET_KEY ?? '').startsWith('sk_test_')
}

/**
 * このユーザーに課金操作を許可してよいか。
 * テストモード中は BILLING_TEST_ALLOWLIST（カンマ区切り）のメールだけを許可する。
 * リスト未設定なら誰も許可しない。本番キーではリストを無視して全員許可する。
 *
 * 渡すのは認証済みの user.email のみ。trainers.email は本人がクライアントから
 * UPDATE できる列（20260712000000_add_billing_foundation.sql の GRANT）なので、
 * 判定に使うとガードを回避できる。
 */
export function isBillingAllowedFor(email: string | null | undefined): boolean {
  if (!isBillingConfigured()) return false
  if (!isStripeTestMode()) return true

  const normalizedEmail = email?.trim().toLowerCase()
  if (!normalizedEmail) return false

  const allowlist = (process.env.BILLING_TEST_ALLOWLIST ?? '')
    .split(',')
    .map((entry) => entry.trim().toLowerCase())
    .filter(Boolean)
  return allowlist.includes(normalizedEmail)
}

/**
 * Stripe クライアントを返す（初回呼び出し時に生成）。
 * STRIPE_SECRET_KEY 未設定なら throw する。
 * 呼び出し側は事前に isBillingConfigured() でガードすること。
 */
export function getStripe(): Stripe {
  const secretKey = process.env.STRIPE_SECRET_KEY
  if (!secretKey) {
    throw new Error(
      'STRIPE_SECRET_KEY is not configured. Billing features are unavailable.'
    )
  }
  if (!stripeClient) {
    // apiVersion は SDK デフォルト（pinned version）に任せる
    stripeClient = new Stripe(secretKey)
  }
  return stripeClient
}
