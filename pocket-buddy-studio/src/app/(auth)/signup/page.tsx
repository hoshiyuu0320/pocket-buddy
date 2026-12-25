"use client"

import { useEffect, useRef, useState } from "react"
import Link from "next/link"
import { CheckCircle2 } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { signUpTrainer } from '@/lib/auth/signUpTrainer';
import { useRouter } from 'next/navigation';

/** パスワード入力欄を赤枠にするバリデーションエラーの種類 */
type PasswordErrorKind = 'mismatch' | 'length'

const inputClassName = (hasError: boolean) =>
    `w-full bg-white border rounded-md px-3 py-2.5 text-sm text-[#0F172A] placeholder:text-[#94A3B8] focus:outline-none focus:ring-2 transition-colors disabled:bg-[#F8FAFC] disabled:text-[#475569] disabled:cursor-not-allowed ${
        hasError
            ? "border-[#DC2626] focus:border-[#DC2626] focus:ring-[#DC2626]/10"
            : "border-[#E2E8F0] focus:border-[#14B8A6] focus:ring-[#14B8A6]/10"
    }`

export default function SignUpPage() {
    const [fullName, setFullName] = useState("");
    const [email, setEmail] = useState("");
    const [password, setPassword] = useState("");
    const [confirmPassword, setConfirmPassword] = useState("");
    const [agreedToTerms, setAgreedToTerms] = useState(false);
    const [formError, setFormError] = useState<string | null>(null);
    const [passwordErrorKind, setPasswordErrorKind] = useState<PasswordErrorKind | null>(null);
    const [submitting, setSubmitting] = useState(false);
    /** 確認メールの送信先。null の間はフォームを表示する */
    const [sentTo, setSentTo] = useState<string | null>(null);
    /** state の反映前に発生する同一 tick の二重送信を防ぐ */
    const submittingRef = useRef(false);
    const returnToEmailRef = useRef(false);
    const sentHeadingRef = useRef<HTMLHeadingElement>(null);
    const emailInputRef = useRef<HTMLInputElement>(null);
    const router = useRouter();

    // フォームと案内カードの切り替えで失われるフォーカスを移す
    useEffect(() => {
        if (sentTo !== null) {
            sentHeadingRef.current?.focus();
        } else if (returnToEmailRef.current) {
            returnToEmailRef.current = false;
            emailInputRef.current?.focus();
        }
    }, [sentTo]);

    const handleSignUp = async (e: React.FormEvent<HTMLFormElement>) => {
        e.preventDefault();
        if (submittingRef.current) return;
        setFormError(null);
        setPasswordErrorKind(null);

        if (password !== confirmPassword) {
            setFormError('パスワードが一致しません');
            setPasswordErrorKind('mismatch');
            return;
        }
        if (password.length < 6) {
            setFormError('パスワードは6文字以上である必要があります');
            setPasswordErrorKind('length');
            return;
        }

        submittingRef.current = true;
        setSubmitting(true);
        const result = await signUpTrainer({ fullName, email, password });

        if (result.status === 'signed_in') {
            // 遷移完了まで submitting を維持して二重送信を防ぐ
            router.push('/dashboard?welcome=true');
            return;
        }
        if (result.status === 'confirmation_sent') {
            setSentTo(email);
        } else {
            setFormError(result.message);
        }
        submittingRef.current = false;
        setSubmitting(false);
    }

    const returnToForm = () => {
        returnToEmailRef.current = true;
        setSentTo(null);
    }

    const moveLoginPage = () => {
        router.push('/login');
    }

    const clearFormError = () => {
        setFormError(null)
        setPasswordErrorKind(null)
    }

    const handleFullNameChange = (e: React.ChangeEvent<HTMLInputElement>) => {
        setFullName(e.target.value)
        clearFormError()
    }

    const handleEmailChange = (e: React.ChangeEvent<HTMLInputElement>) => {
        setEmail(e.target.value)
        clearFormError()
    }

    const handlePasswordChange = (e: React.ChangeEvent<HTMLInputElement>) => {
        setPassword(e.target.value)
        clearFormError()
    }

    const handleConfirmPasswordChange = (e: React.ChangeEvent<HTMLInputElement>) => {
        setConfirmPassword(e.target.value)
        clearFormError()
    }

    const handleGoogleSignUp = async () => {
        if (submittingRef.current) return
        setFormError(null)
        setPasswordErrorKind(null)
        try {
            const { error } = await supabase.auth.signInWithOAuth({
                provider: 'google',
                options: { redirectTo: `${location.origin}/auth/callback` },
            })
            if (error) setFormError('Google認証に失敗しました')
        } catch {
            setFormError('Google認証に失敗しました')
        }
    }


    return (
        <main className="flex flex-col items-center justify-center min-h-screen bg-[#F8FAFC] px-4">
            <div className="w-full max-w-md">
                {/* Logo */}
                <div className="text-center mb-8">
                    <span className="text-[#0F172A] text-xl font-bold tracking-tight">
                        Pocket Buddy Studio
                    </span>
                </div>

                {/* Card */}
                <div className="bg-white border border-[#E2E8F0] rounded-md p-8">
                    {sentTo !== null ? (
                        <div>
                            <div className="flex items-center gap-2 mb-2">
                                <CheckCircle2 className="w-5 h-5 text-[#14B8A6] shrink-0" aria-hidden="true" />
                                <h1
                                    ref={sentHeadingRef}
                                    tabIndex={-1}
                                    className="text-[#0F172A] text-xl font-bold focus:outline-none"
                                >
                                    確認メールを送信しました
                                </h1>
                            </div>
                            <div role="status" className="text-sm text-[#475569] leading-relaxed">
                                <p>
                                    送信先: <span className="font-medium text-[#0F172A] break-all">{sentTo}</span>
                                </p>
                                <p className="mt-2">メール内のリンクを開くと登録が完了します。</p>
                            </div>
                            <div className="mt-6 pt-6 border-t border-[#E2E8F0] text-sm text-[#475569] leading-relaxed">
                                <p className="font-medium text-[#0F172A]">メールが届かない場合</p>
                                <ul className="mt-2 space-y-1 list-disc pl-5">
                                    <li>迷惑メールフォルダをご確認ください。</li>
                                    <li>すでに登録済みの場合は、メールが届かないことがあります。ログインをお試しください。</li>
                                </ul>
                            </div>
                            <Link
                                href="/login"
                                className="mt-8 w-full h-11 flex items-center justify-center bg-[#14B8A6] hover:bg-[#0D9488] text-white text-sm font-semibold rounded-md transition-colors"
                            >
                                ログイン画面へ
                            </Link>
                            <button
                                type="button"
                                onClick={returnToForm}
                                className="mt-3 w-full h-11 bg-white border border-[#E2E8F0] rounded-md text-sm font-medium text-[#0F172A] hover:bg-[#F8FAFC] transition-colors cursor-pointer"
                            >
                                メールアドレスを入力し直す
                            </button>
                        </div>
                    ) : (
                        <>
                            <div className="mb-6">
                                <h1 className="text-xl font-bold text-[#0F172A]">アカウント作成</h1>
                                <p className="text-sm text-[#475569] mt-1">トレーナーアカウントを作成してください</p>
                            </div>

                            <form onSubmit={handleSignUp} aria-busy={submitting}>
                                <fieldset disabled={submitting} className="min-w-0 space-y-5">
                                    <div className="space-y-1.5">
                                        <label
                                            className="block text-sm font-medium text-[#0F172A]"
                                            htmlFor="fullName"
                                        >
                                            お名前
                                        </label>
                                        <input
                                            id="fullName"
                                            type="text"
                                            placeholder="山田 太郎"
                                            className={inputClassName(false)}
                                            value={fullName}
                                            onChange={handleFullNameChange}
                                            required
                                        />
                                    </div>

                                    <div className="space-y-1.5">
                                        <label
                                            className="block text-sm font-medium text-[#0F172A]"
                                            htmlFor="email"
                                        >
                                            メールアドレス
                                        </label>
                                        <input
                                            ref={emailInputRef}
                                            id="email"
                                            type="email"
                                            placeholder="you@example.com"
                                            className={inputClassName(false)}
                                            value={email}
                                            onChange={handleEmailChange}
                                            required
                                        />
                                    </div>

                                    <div className="space-y-1.5">
                                        <label
                                            className="block text-sm font-medium text-[#0F172A]"
                                            htmlFor="password"
                                        >
                                            パスワード
                                        </label>
                                        <input
                                            id="password"
                                            type="password"
                                            placeholder="パスワードを入力"
                                            aria-invalid={passwordErrorKind ? true : undefined}
                                            aria-describedby={passwordErrorKind ? "signup-error" : undefined}
                                            className={inputClassName(passwordErrorKind !== null)}
                                            value={password}
                                            onChange={handlePasswordChange}
                                            required
                                        />
                                        <p className="text-xs text-[#94A3B8]">6文字以上で入力してください</p>
                                    </div>

                                    <div className="space-y-1.5">
                                        <label
                                            className="block text-sm font-medium text-[#0F172A]"
                                            htmlFor="confirmPassword"
                                        >
                                            パスワード確認
                                        </label>
                                        <input
                                            id="confirmPassword"
                                            type="password"
                                            placeholder="パスワードを再入力"
                                            aria-invalid={passwordErrorKind === 'mismatch' ? true : undefined}
                                            aria-describedby={passwordErrorKind === 'mismatch' ? "signup-error" : undefined}
                                            className={inputClassName(passwordErrorKind === 'mismatch')}
                                            value={confirmPassword}
                                            onChange={handleConfirmPasswordChange}
                                            required
                                        />
                                    </div>

                                    <div className="flex items-start gap-2">
                                        <input
                                            id="agreeToTerms"
                                            type="checkbox"
                                            checked={agreedToTerms}
                                            onChange={(e) => {
                                                setAgreedToTerms(e.target.checked)
                                                clearFormError()
                                            }}
                                            className="mt-0.5 h-4 w-4 shrink-0 rounded border-[#E2E8F0] accent-[#14B8A6] cursor-pointer"
                                        />
                                        <label
                                            htmlFor="agreeToTerms"
                                            className="text-sm text-[#475569] cursor-pointer"
                                        >
                                            <a
                                                href="/terms"
                                                target="_blank"
                                                rel="noopener noreferrer"
                                                className="text-[#14B8A6] hover:text-[#0D9488] underline transition-colors"
                                            >
                                                利用規約
                                            </a>
                                            および
                                            <a
                                                href="/privacy"
                                                target="_blank"
                                                rel="noopener noreferrer"
                                                className="text-[#14B8A6] hover:text-[#0D9488] underline transition-colors"
                                            >
                                                プライバシーポリシー
                                            </a>
                                            に同意します
                                        </label>
                                    </div>

                                    {formError && (
                                        <p id="signup-error" role="alert" className="text-sm text-[#DC2626]">
                                            {formError}
                                        </p>
                                    )}

                                    <div className="pt-1">
                                        <button
                                            type="submit"
                                            disabled={!agreedToTerms || submitting}
                                            className="w-full h-11 bg-[#14B8A6] hover:bg-[#0D9488] text-white text-sm font-semibold rounded-md px-4 py-2.5 transition-colors cursor-pointer disabled:bg-[#94A3B8] disabled:hover:bg-[#94A3B8] disabled:cursor-not-allowed"
                                        >
                                            {submitting ? '登録中...' : '新規登録'}
                                        </button>
                                    </div>
                                </fieldset>
                            </form>

                            {/* Divider */}
                            <div className="flex items-center gap-3 my-6">
                                <div className="flex-1 h-px bg-[#E2E8F0]" />
                                <span className="text-xs text-[#94A3B8]">または</span>
                                <div className="flex-1 h-px bg-[#E2E8F0]" />
                            </div>

                            {/* Social Auth */}
                            <button
                                type="button"
                                onClick={handleGoogleSignUp}
                                disabled={submitting}
                                className="w-full flex items-center justify-center gap-2 h-11 bg-white border border-[#E2E8F0] rounded-md text-sm font-medium text-[#0F172A] hover:bg-[#F8FAFC] transition-colors cursor-pointer disabled:opacity-60 disabled:cursor-not-allowed disabled:hover:bg-white"
                            >
                                <svg width="18" height="18" viewBox="0 0 18 18" xmlns="http://www.w3.org/2000/svg">
                                    <path d="M17.64 9.2c0-.637-.057-1.251-.164-1.84H9v3.481h4.844a4.14 4.14 0 0 1-1.796 2.716v2.259h2.908c1.702-1.567 2.684-3.875 2.684-6.615Z" fill="#4285F4"/>
                                    <path d="M9 18c2.43 0 4.467-.806 5.956-2.184l-2.908-2.259c-.806.54-1.837.86-3.048.86-2.344 0-4.328-1.584-5.036-3.711H.957v2.332A8.997 8.997 0 0 0 9 18Z" fill="#34A853"/>
                                    <path d="M3.964 10.706A5.41 5.41 0 0 1 3.682 9c0-.593.102-1.17.282-1.706V4.962H.957A8.996 8.996 0 0 0 0 9c0 1.452.348 2.827.957 4.038l3.007-2.332Z" fill="#FBBC05"/>
                                    <path d="M9 3.58c1.321 0 2.508.454 3.44 1.345l2.582-2.58C13.463.891 11.426 0 9 0A8.997 8.997 0 0 0 .957 4.962L3.964 7.294C4.672 5.163 6.656 3.58 9 3.58Z" fill="#EA4335"/>
                                </svg>
                                Googleで登録
                            </button>

                            {/* Login link */}
                            <div className="mt-6 text-center">
                                <span className="text-sm text-[#475569]">すでにアカウントをお持ちですか？</span>
                                <button
                                    type="button"
                                    onClick={moveLoginPage}
                                    className="ml-1.5 text-sm font-medium text-[#14B8A6] hover:text-[#0D9488] transition-colors cursor-pointer"
                                >
                                    ログイン
                                </button>
                            </div>
                        </>
                    )}
                </div>
            </div>
        </main>
    );
}
