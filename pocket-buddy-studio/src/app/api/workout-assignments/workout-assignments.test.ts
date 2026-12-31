import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { NextRequest } from 'next/server'

const mocks = vi.hoisted(() => ({
  requireTrainer: vi.fn(),
  adminFrom: vi.fn(),
}))

vi.mock('@/lib/api/guards', async () => {
  const { NextResponse } = await import('next/server')
  const owns = async () => true
  return {
    requireTrainer: mocks.requireTrainer,
    trainerOwnsClient: owns,
    trainerOwnsPlan: owns,
    trainerOwnsSession: owns,
    trainerOwnsTicket: owns,
    notFoundResponse: () =>
      NextResponse.json({ error: 'NOT_FOUND' }, { status: 404 }),
  }
})

vi.mock('@/lib/supabaseAdmin', () => ({
  supabaseAdmin: { from: mocks.adminFrom },
}))

import { POST } from './route'

type Result = { data?: unknown; error: unknown }
type Call = { op: string; payload?: unknown; filters: unknown[][] }

const OVERLAP = {
  code: 'P0001',
  message: 'SESSION_OVERLAP',
  details: '2027-01-08 10:00',
  hint: null,
}

let calls: Call[]
let results: Record<string, Result>

/** 「テーブル.操作」ごとに results の値を返し、実行した操作を calls に記録する */
const fakeFrom = (table: string) => {
  const call: Call = { op: `${table}.select`, filters: [] }
  calls.push(call)
  const write = (op: string) => (payload?: unknown) => {
    call.op = `${table}.${op}`
    call.payload = payload
    return builder
  }
  const settle = async () => results[call.op] ?? { data: null, error: null }
  const builder = {
    insert: write('insert'),
    update: write('update'),
    delete: write('delete'),
    select: () => builder,
    order: () => builder,
    eq: (...args: unknown[]) => {
      call.filters.push(args)
      return builder
    },
    single: settle,
    then: (resolve: (r: Result) => unknown, reject: (e: unknown) => unknown) =>
      settle().then(resolve, reject),
  }
  return builder
}

const post = () =>
  POST(
    new NextRequest('http://localhost/api/workout-assignments', {
      method: 'POST',
      body: JSON.stringify({
        clientId: 'client-1',
        planId: 'plan-1',
        assignedDate: '2027-01-08',
        ticketId: 'ticket-1',
        sessionDateTime: '2027-01-08T01:00:00.000Z',
        createSession: true,
      }),
      headers: { 'Content-Type': 'application/json' },
    })
  )

const callsOf = (op: string) => calls.filter((c) => c.op === op)

beforeEach(() => {
  calls = []
  results = {
    'workout_assignments.insert': { data: { id: 'assignment-1' }, error: null },
    'workout_exercises.select': {
      data: [{ name: 'スクワット', sets: 3, reps: 10, weight: 60, order_index: 0 }],
      error: null,
    },
    'workout_plans.select': { data: { estimated_minutes: 45 }, error: null },
    'sessions.insert': { data: { id: 'session-1' }, error: null },
    'tickets.select': { data: { remaining_sessions: 5 }, error: null },
  }
  mocks.requireTrainer.mockReset().mockResolvedValue({ user: { id: 'trainer-1' }, response: null })
  mocks.adminFrom.mockReset().mockImplementation(fakeFrom)
  vi.spyOn(console, 'error').mockImplementation(() => {})
})

afterEach(() => {
  vi.restoreAllMocks()
})

describe('POST /api/workout-assignments（createSession）', () => {
  it('重ならなければ従来どおりセッションを紐付け、チケットを1回分減らす', async () => {
    const res = await post()

    expect(res.status).toBe(200)
    expect(await res.json()).toEqual({ status: 'ok', data: { id: 'assignment-1' } })
    expect(callsOf('sessions.insert')[0].payload).toMatchObject({
      trainer_id: 'trainer-1',
      client_id: 'client-1',
      session_date: '2027-01-08T01:00:00.000Z',
      duration_minutes: 45,
      ticket_id: 'ticket-1',
    })
    expect(callsOf('workout_assignments.update')).toEqual([
      {
        op: 'workout_assignments.update',
        payload: { session_id: 'session-1' },
        filters: [['id', 'assignment-1']],
      },
    ])
    expect(callsOf('tickets.update')[0].payload).toEqual({ remaining_sessions: 4 })
    expect(callsOf('workout_assignments.delete')).toHaveLength(0)
  })

  it('重なりなら 409 と文面を返し、作ったアサインメントだけを消してチケットは減らさない', async () => {
    results['sessions.insert'] = { data: null, error: OVERLAP }

    const res = await post()

    expect(res.status).toBe(409)
    expect((await res.json()).error).toMatch(/^1\/8 10:00 は他のセッションと重なるため/)
    expect(callsOf('workout_assignments.delete').map((c) => c.filters)).toEqual([
      [['id', 'assignment-1']],
    ])
    expect(callsOf('workout_assignments.update')).toHaveLength(0)
    expect(callsOf('tickets.update')).toHaveLength(0)
  })

  it('アサインメントの削除に失敗したらログに残し、409 を返す', async () => {
    const rollbackError = { code: 'XX000', message: 'boom' }
    results['sessions.insert'] = { data: null, error: OVERLAP }
    results['workout_assignments.delete'] = { error: rollbackError }

    const res = await post()

    expect(res.status).toBe(409)
    expect(console.error).toHaveBeenCalledWith(expect.any(String), 'assignment-1', rollbackError)
  })

  it('重なり以外のセッション作成エラーは従来どおり 500', async () => {
    results['sessions.insert'] = { data: null, error: { code: '23514', message: 'check' } }

    const res = await post()

    expect(res.status).toBe(500)
    expect(callsOf('workout_assignments.delete')).toHaveLength(0)
    expect(callsOf('tickets.update')).toHaveLength(0)
  })
})
