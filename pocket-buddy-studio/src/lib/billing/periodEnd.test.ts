import { describe, it, expect } from 'vitest'
import { formatJstDate, getPeriodEndText } from '@/lib/billing/periodEnd'

describe('formatJstDate', () => {
  it.each([
    ['2027-01-30T15:00:00Z', '2027年1月31日'],
    ['2027-01-31T14:59:59Z', '2027年1月31日'],
    ['2027-01-31T15:00:00Z', '2027年2月1日'],
  ])('%s → 日本時間の %s', (iso, expected) => {
    expect(formatJstDate(iso)).toBe(expected)
  })

  it('不正な日付 → null', () => {
    expect(formatJstDate('invalid')).toBeNull()
    expect(formatJstDate('')).toBeNull()
  })
})

describe('getPeriodEndText', () => {
  const base = {
    plan: 'pro' as const,
    currentPeriodEnd: '2027-01-31T00:00:00Z',
    cancelAtPeriodEnd: false,
  }

  it('解約予定なし → 次回更新日', () => {
    expect(getPeriodEndText(base)).toBe('次回更新日: 2027年1月31日')
  })

  it('解約予定 → 利用できる期限', () => {
    expect(getPeriodEndText({ ...base, cancelAtPeriodEnd: true })).toBe(
      '2027年1月31日まで利用できます（解約予定）'
    )
  })

  it('free → 解約予定の有無によらず null', () => {
    expect(getPeriodEndText({ ...base, plan: 'free' })).toBeNull()
    expect(
      getPeriodEndText({ ...base, plan: 'free', cancelAtPeriodEnd: true })
    ).toBeNull()
  })

  it('currentPeriodEnd が無い / 不正 → null', () => {
    expect(getPeriodEndText({ ...base, currentPeriodEnd: null })).toBeNull()
    expect(
      getPeriodEndText({ ...base, currentPeriodEnd: 'invalid' })
    ).toBeNull()
  })
})
