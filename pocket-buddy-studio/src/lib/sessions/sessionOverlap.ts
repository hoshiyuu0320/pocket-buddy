/**
 * セッションの重なりエラー（DB の sessions トリガーが返す SESSION_OVERLAP）の判定と文面。
 * 重なりの検証そのものは DB が行うので、ここには持たない。
 */

/** SESSION_OVERLAP の details。書き込もうとした開始時刻（JST、'YYYY-MM-DD HH:MM'） */
const DETAILS_PATTERN = /^\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01]) ((?:[01]\d|2[0-3]):[0-5]\d)$/

export function isSessionOverlapError(error: unknown): boolean {
  if (typeof error !== 'object' || error === null) return false
  const { code, message } = error as { code?: unknown; message?: unknown }
  return code === 'P0001' && message === 'SESSION_OVERLAP'
}

/** details が想定外の形なら日時なしの文面にする */
export function sessionOverlapMessage(error: unknown): string {
  const details = (error as { details?: unknown } | null | undefined)?.details
  const match = typeof details === 'string' ? DETAILS_PATTERN.exec(details) : null
  // details は JST の文字列なので、Date を通さずそのまま使う（実行環境の時間帯でずれないように）
  const subject = match ? `${Number(match[1])}/${Number(match[2])} ${match[3]} は` : ''
  return `${subject}他のセッションと重なるため保存できません（予約設定のバッファを含みます）。別の時間を選んでください。`
}
