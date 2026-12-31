import type { PlanId } from './plans'

/**
 * 契約期間の終了日（次回更新日 / 解約予定日）の表示文言を組み立てる純関数群。
 */

/** ISO 日時を日本時間の「2027年1月31日」形式にする。不正な日付は null */
export function formatJstDate(iso: string): string | null {
  const date = new Date(iso)
  if (Number.isNaN(date.getTime())) {
    return null
  }
  return new Intl.DateTimeFormat('ja-JP', {
    timeZone: 'Asia/Tokyo',
    year: 'numeric',
    month: 'long',
    day: 'numeric',
  }).format(date)
}

/** 期間終了日の文言。Free プラン、または日付が無い/不正な場合は null */
export function getPeriodEndText({
  plan,
  currentPeriodEnd,
  cancelAtPeriodEnd,
}: {
  plan: PlanId
  currentPeriodEnd: string | null
  cancelAtPeriodEnd: boolean
}): string | null {
  if (plan === 'free' || !currentPeriodEnd) {
    return null
  }

  const date = formatJstDate(currentPeriodEnd)
  if (!date) {
    return null
  }

  return cancelAtPeriodEnd
    ? `${date}まで利用できます（解約予定）`
    : `次回更新日: ${date}`
}
