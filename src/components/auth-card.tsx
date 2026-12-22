import type { ReactNode } from "react";

export function AuthCard({ title, children }: { title: string; children: ReactNode }) {
  return (
    <main className="flex min-h-dvh items-center justify-center px-4 py-[max(24px,env(safe-area-inset-top))]">
      <div className="float w-full max-w-[400px] rounded-[14px] p-6">
        <h1 className="text-[18px] font-semibold tracking-[-0.02em]">{title}</h1>
        {children}
      </div>
    </main>
  );
}
export const Alert = ({ children }: { children: ReactNode }) =>
  <p role="alert" className="mb-4 rounded-[8px] border border-rose-400/20 bg-rose-400/10 px-3 py-2.5 text-[13px] text-rose-300">{children}</p>;
