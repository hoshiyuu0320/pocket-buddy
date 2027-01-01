import { NextRequest, NextResponse } from 'next/server'
import type Stripe from 'stripe'
import { getAuthenticatedUser } from '@/lib/supabase/server'
import { supabaseAdmin } from '@/lib/supabaseAdmin'
import {
  getStripe,
  isBillingAllowedFor,
  isBillingConfigured,
} from '@/lib/billing/stripe'
import { PLANS, planFromPriceId, type PlanId } from '@/lib/billing/plans'

/**
 * 継続中の契約とみなすステータス。
 * incomplete / incomplete_expired / canceled は契約なしとして扱う。
 */
const ONGOING_STATUSES = new Set<string>([
  'active',
  'trialing',
  'past_due',
  'unpaid',
  'paused',
])

/**
 * リダイレクト先のベース URL を解決する。
 * 優先順: リクエストヘッダーの origin → NEXT_PUBLIC_APP_URL → req.nextUrl.origin
 */
function resolveOrigin(req: NextRequest): string {
  const originHeader = req.headers.get('origin')
  if (originHeader) return originHeader
  if (process.env.NEXT_PUBLIC_APP_URL) return process.env.NEXT_PUBLIC_APP_URL
  return req.nextUrl.origin
}

/**
 * Stripe 側で継続中の契約を取得する。
 * DB の subscription_status は Webhook の遅延で古いことがあり、
 * 判定に使うと二重契約を防げないため、Stripe に直接問い合わせる。
 */
async function listOngoingSubscriptions(
  stripe: Stripe,
  customerId: string
): Promise<Stripe.Subscription[]> {
  // list は既定で canceled を含まない
  const { data } = await stripe.subscriptions.list({
    customer: customerId,
    limit: 100,
  })
  return data.filter((sub) => ONGOING_STATUSES.has(sub.status))
}

/**
 * 継続中の契約がある場合の処理。新規 Checkout は作らず、
 * アップグレードなら既存サブスクリプションの価格を差し替える。
 * プランの反映は Webhook に任せ、ここでは DB を書かない。
 */
async function changeExistingPlan(params: {
  stripe: Stripe
  customerId: string
  subscriptions: Stripe.Subscription[]
  plan: 'pro' | 'business'
  priceId: string
  dbPlan: PlanId
  origin: string
}): Promise<NextResponse> {
  const { stripe, customerId, subscriptions, plan, priceId, dbPlan, origin } =
    params

  // どれを変更しても二重課金が残るため、自動では触らない
  if (subscriptions.length > 1) {
    console.error('checkout: 継続中の契約が複数あります:', {
      customerId,
      subscriptionIds: subscriptions.map((sub) => sub.id),
    })
    return NextResponse.json(
      { error: 'MULTIPLE_SUBSCRIPTIONS' },
      { status: 409 }
    )
  }

  const sub = subscriptions[0]

  // 支払いの解消が先
  if (sub.status !== 'active' && sub.status !== 'trialing') {
    return NextResponse.json(
      { error: 'SUBSCRIPTION_PAYMENT_ISSUE' },
      { status: 409 }
    )
  }

  const item = sub.items.data[0]
  // 価格改定前の price などで逆引きできない場合は DB のプランで代替する
  const currentPlan = planFromPriceId(item.price.id) ?? dbPlan

  if (currentPlan === plan) {
    return NextResponse.json({ error: 'ALREADY_ON_PLAN' }, { status: 409 })
  }
  if (PLANS[currentPlan].priceJpy > PLANS[plan].priceJpy) {
    return NextResponse.json(
      { error: 'DOWNGRADE_NOT_SUPPORTED' },
      { status: 409 }
    )
  }

  // 解約予定があれば解除する（両パラメータの同時指定は不可のため片方だけ送る）
  const clearCancellation: Stripe.SubscriptionUpdateParams =
    sub.cancel_at_period_end
      ? { cancel_at_period_end: false }
      : sub.cancel_at != null
        ? { cancel_at: '' }
        : {}

  await stripe.subscriptions.update(sub.id, {
    items: [{ id: item.id, price: priceId }],
    proration_behavior: 'create_prorations',
    ...clearCancellation,
  })

  return NextResponse.json({
    url: `${origin}/settings/billing?checkout=success`,
  })
}

/**
 * POST /api/billing/checkout
 * Body: { plan: 'pro' | 'business' }
 * 契約がなければ Stripe Checkout セッションを作成し、リダイレクト先 URL を返す。
 * 継続中の契約があれば既存サブスクリプションのプランを変更する。
 */
export async function POST(req: NextRequest) {
  try {
    // 認証必須
    const user = await getAuthenticatedUser()
    if (!user) {
      return NextResponse.json({ error: 'UNAUTHORIZED' }, { status: 401 })
    }

    // リクエストボディ検証
    let plan: unknown
    try {
      const body = await req.json()
      plan = body?.plan
    } catch {
      return NextResponse.json({ error: 'INVALID_BODY' }, { status: 400 })
    }
    if (plan !== 'pro' && plan !== 'business') {
      return NextResponse.json({ error: 'INVALID_PLAN' }, { status: 400 })
    }

    // Stripe 未設定（キー申請中）の場合は 503
    if (!isBillingConfigured()) {
      return NextResponse.json(
        { error: 'BILLING_NOT_CONFIGURED' },
        { status: 503 }
      )
    }

    // テストモード中は許可リストのユーザーのみ（判定は認証側の user.email で行う）
    if (!isBillingAllowedFor(user.email)) {
      return NextResponse.json(
        { error: 'BILLING_TEST_MODE_RESTRICTED' },
        { status: 403 }
      )
    }

    const priceId =
      plan === 'pro'
        ? process.env.STRIPE_PRICE_PRO
        : process.env.STRIPE_PRICE_BUSINESS
    if (!priceId) {
      return NextResponse.json(
        { error: 'BILLING_NOT_CONFIGURED' },
        { status: 503 }
      )
    }

    // trainers 行の取得
    const { data: trainer, error: trainerError } = await supabaseAdmin
      .from('trainers')
      .select('id, email, subscription_plan')
      .eq('id', user.id)
      .maybeSingle()
    if (trainerError) {
      console.error('checkout: trainers 取得エラー:', trainerError)
      return NextResponse.json({ error: 'INTERNAL_ERROR' }, { status: 500 })
    }
    if (!trainer) {
      return NextResponse.json({ error: 'TRAINER_NOT_FOUND' }, { status: 404 })
    }

    // trainer_billing の取得
    const { data: billing, error: billingError } = await supabaseAdmin
      .from('trainer_billing')
      .select('stripe_customer_id')
      .eq('trainer_id', user.id)
      .maybeSingle()
    if (billingError) {
      console.error('checkout: trainer_billing 取得エラー:', billingError)
      return NextResponse.json({ error: 'INTERNAL_ERROR' }, { status: 500 })
    }

    const stripe = getStripe()
    const origin = resolveOrigin(req)

    // 継続中の契約があればプラン変更、Stripe Customer が未作成なら作成して保存
    let customerId: string | null = billing?.stripe_customer_id ?? null
    if (customerId) {
      const subscriptions = await listOngoingSubscriptions(stripe, customerId)
      if (subscriptions.length > 0) {
        return await changeExistingPlan({
          stripe,
          customerId,
          subscriptions,
          plan,
          priceId,
          dbPlan: trainer.subscription_plan,
          origin,
        })
      }
    } else {
      const customer = await stripe.customers.create({
        email: trainer.email || user.email || undefined,
        metadata: { trainer_id: user.id },
      })
      customerId = customer.id

      const { error: upsertError } = await supabaseAdmin
        .from('trainer_billing')
        .upsert(
          {
            trainer_id: user.id,
            stripe_customer_id: customerId,
            updated_at: new Date().toISOString(),
          },
          { onConflict: 'trainer_id' }
        )
      if (upsertError) {
        console.error('checkout: trainer_billing upsert エラー:', upsertError)
        return NextResponse.json({ error: 'INTERNAL_ERROR' }, { status: 500 })
      }
    }

    const session = await stripe.checkout.sessions.create({
      mode: 'subscription',
      customer: customerId,
      line_items: [{ price: priceId, quantity: 1 }],
      allow_promotion_codes: true,
      client_reference_id: user.id,
      subscription_data: { metadata: { trainer_id: user.id } },
      success_url: `${origin}/settings/billing?checkout=success`,
      cancel_url: `${origin}/settings/billing?checkout=cancel`,
    })

    if (!session.url) {
      console.error('checkout: セッション URL が空です:', session.id)
      return NextResponse.json({ error: 'INTERNAL_ERROR' }, { status: 500 })
    }

    return NextResponse.json({ url: session.url })
  } catch (error) {
    console.error('checkout: 予期しないエラー:', error)
    return NextResponse.json({ error: 'INTERNAL_ERROR' }, { status: 500 })
  }
}
