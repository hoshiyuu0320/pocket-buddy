import type { Metadata } from 'next';
import Link from 'next/link';
import { AlertCircle } from 'lucide-react';
import AppHeader from '@/components/AppHeader';

export const metadata: Metadata = {
    title: '認証エラー',
    robots: { index: false },
};

type AuthCodeErrorPageProps = {
    searchParams: Promise<{ reason?: string | string[] }>
}

export default async function AuthCodeErrorPage({ searchParams }: AuthCodeErrorPageProps) {
    const { reason } = await searchParams
    const linkExpired = reason === 'link-expired'

    return (
        <>
            <AppHeader />
            <div className="pt-14">
                <main className="flex flex-col items-center justify-center min-h-screen bg-[#F8FAFC] px-4">
                    <div className="w-full max-w-md">
                        {/* Logo */}
                        <div className="text-center mb-8">
                            <span className="text-[#0F172A] text-xl font-bold tracking-tight">Pocket Buddy Studio</span>
                        </div>

                        {/* Card */}
                        <div className="bg-white border border-[#E2E8F0] rounded-md p-8">
                            <div className="flex items-center gap-2 mb-2">
                                <AlertCircle className="w-5 h-5 text-[#DC2626] shrink-0" aria-hidden="true" />
                                <h1 className="text-[#0F172A] text-xl font-bold">
                                    {linkExpired ? 'リンクが無効です' : '認証を完了できませんでした'}
                                </h1>
                            </div>
                            <p role="alert" className="text-[#475569] text-sm leading-relaxed">
                                {linkExpired
                                    ? 'リンクの有効期限が切れているか、すでに使用されています。'
                                    : '時間をおいて再度お試しください。'}
                            </p>
                            <p className="mt-4 text-[#475569] text-sm leading-relaxed">
                                メールアドレスの確認がすでに完了している場合は、そのままログインできます。確認が済んでいない場合は、もう一度新規登録を行うと確認メールが再送されます。
                            </p>
                            <Link
                                href="/login"
                                className="mt-8 w-full h-11 flex items-center justify-center bg-[#14B8A6] hover:bg-[#0D9488] text-white text-sm font-semibold rounded-md transition-colors"
                            >
                                ログイン画面へ
                            </Link>
                            <div className="mt-6 text-center">
                                <Link
                                    href="/signup"
                                    className="text-sm font-medium text-[#14B8A6] hover:text-[#0D9488] transition-colors"
                                >
                                    新規登録をやり直す
                                </Link>
                            </div>
                        </div>
                    </div>
                </main>
            </div>
        </>
    );
}
