import { describe, it, expect } from 'vitest'
import { isSessionOverlapError, sessionOverlapMessage } from './sessionOverlap'

const overlap = (details: unknown = '2027-01-08 10:00') => ({
  code: 'P0001',
  message: 'SESSION_OVERLAP',
  details,
  hint: null,
})

describe('isSessionOverlapError', () => {
  it('SESSION_OVERLAP なら true', () => {
    expect(isSessionOverlapError(overlap())).toBe(true)
    expect(isSessionOverlapError(Object.assign(new Error('SESSION_OVERLAP'), { code: 'P0001' }))).toBe(true)
  })

  it.each([
    ['別の P0001', { code: 'P0001', message: 'BOOKING_TOO_LATE' }],
    ['別のコード', { code: '23505', message: 'SESSION_OVERLAP' }],
    ['普通の Error', new Error('SESSION_OVERLAP')],
    ['文字列', 'SESSION_OVERLAP'],
    ['null', null],
    ['undefined', undefined],
  ])('%s なら false', (_label, error) => {
    expect(isSessionOverlapError(error)).toBe(false)
  })
})

describe('sessionOverlapMessage', () => {
  it('details の開始時刻を月日と時刻で示す', () => {
    expect(sessionOverlapMessage(overlap())).toBe(
      '1/8 10:00 は他のセッションと重なるため保存できません（予約設定のバッファを含みます）。別の時間を選んでください。'
    )
    expect(sessionOverlapMessage(overlap('2026-12-31 09:05'))).toContain('12/31 09:05 は')
  })

  it.each([[null], [undefined], [''], [123], ['2027-13-08 10:00'], ['2027-01-08T10:00:00Z'], ['2027-01-08 25:00']])(
    'details が %s なら日時なしの文面にする',
    (details) => {
      expect(sessionOverlapMessage({ ...overlap(), details })).toBe(
        '他のセッションと重なるため保存できません（予約設定のバッファを含みます）。別の時間を選んでください。'
      )
    }
  )

  it('エラーがオブジェクトでなくても落ちない', () => {
    expect(sessionOverlapMessage(null)).toMatch(/^他のセッションと重なる/)
  })
})
