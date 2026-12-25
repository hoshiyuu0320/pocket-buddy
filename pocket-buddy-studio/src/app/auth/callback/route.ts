import { NextResponse } from 'next/server'
import { createServerClient } from '@supabase/ssr'
import type { User } from '@supabase/supabase-js'
import { cookies } from 'next/headers'
import { supabaseAdmin } from '@/lib/supabaseAdmin'

function getBaseUrl(request: Request): string {
  const { origin } = new URL(request.url)
  if (process.env.NODE_ENV === 'development') return origin
  const forwardedHost = request.headers.get('x-forwarded-host')
  return forwardedHost ? `https://${forwardedHost}` : origin
}

function toErrorInfo(error: unknown) {
  const { name, code, status } = (error ?? {}) as { name?: string; code?: string; status?: number }
  return { name, code, status }
}

export async function GET(request: Request) {
  const { searchParams } = new URL(request.url)
  const baseUrl = getBaseUrl(request)
  const code = searchParams.get('code')
  const next = searchParams.get('next') ?? '/dashboard'

  if (code) {
    const cookieStore = await cookies()
    const supabase = createServerClient(
      process.env.NEXT_PUBLIC_SUPABASE_URL!,
      process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!,
      {
        cookies: {
          getAll() {
            return cookieStore.getAll()
          },
          setAll(cookiesToSet) {
            try {
              cookiesToSet.forEach(({ name, value, options }) =>
                cookieStore.set(name, value, options)
              )
            } catch {
              // The `setAll` method was called from a Server Component.
            }
          },
        },
      }
    )

    let user: User | null = null
    let exchangeError: unknown = null
    try {
      const { data, error } = await supabase.auth.exchangeCodeForSession(code)
      user = error ? null : data.user
      exchangeError = error
    } catch (error) {
      exchangeError = error
    }

    if (user) {
      // トレーナーレコードの upsert（ON CONFLICT DO NOTHING）
      let isNewUser = false
      try {
        const name =
          user.user_metadata?.full_name ||
          user.email?.split('@')[0] ||
          'Unknown'
        const email = user.email || ''
        const profileImageUrl = user.user_metadata?.avatar_url || null

        const { data: upsertData, error: upsertError } = await supabaseAdmin
          .from('trainers')
          .upsert(
            {
              id: user.id,
              name,
              email,
              profile_image_url: profileImageUrl,
            },
            { onConflict: 'id', ignoreDuplicates: true }
          )
          .select('created_at')
          .maybeSingle()

        if (upsertError) {
          console.error('トレーナーレコード作成エラー:', upsertError)
        }

        // ignoreDuplicates: true の場合、既存レコードは返らない（null）
        // データが返れば新規作成されたことを意味する
        isNewUser = upsertData !== null
      } catch (upsertError) {
        console.error('トレーナーレコード作成エラー:', upsertError)
        // セッションは有効なのでリダイレクトは続行
      }

      // リダイレクト先を構築
      const redirectPath = isNewUser
        ? `${next}${next.includes('?') ? '&' : '?'}welcome=true`
        : next

      return NextResponse.redirect(`${baseUrl}${redirectPath}`)
    }

    const errorInfo = toErrorInfo(exchangeError)
    console.error('認証コードの交換に失敗しました:', errorInfo)

    // code はメール確認の完了後にしか発行されない。別の端末・ブラウザで開いた場合などは
    // code_verifier が一致せず 4xx になるが、確認自体は済んでいるのでログインへ案内する。
    const { status } = errorInfo
    if (status !== undefined && status >= 400 && status < 500 && status !== 429) {
      return NextResponse.redirect(`${baseUrl}/login?notice=email-confirmed`)
    }
    return NextResponse.redirect(`${baseUrl}/auth/auth-code-error`)
  }

  if (searchParams.get('error_code') === 'otp_expired') {
    return NextResponse.redirect(`${baseUrl}/auth/auth-code-error?reason=link-expired`)
  }
  return NextResponse.redirect(`${baseUrl}/auth/auth-code-error`)
}
