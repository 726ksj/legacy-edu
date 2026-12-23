"use client";

import { useActionState } from "react";
import { updatePrivacyPolicy, type PrivacyState } from "./actions";
import type { SiteContentMap } from "../content/keys";

const initialState: PrivacyState = {};

export default function PrivacyForm({ content }: { content: SiteContentMap }) {
  const [state, formAction, isPending] = useActionState(
    updatePrivacyPolicy,
    initialState,
  );

  return (
    <form
      action={formAction}
      className="flex flex-col gap-6 rounded-lg border border-zinc-200 bg-white p-6"
    >
      <label className="flex flex-col gap-1.5 text-sm font-medium text-zinc-700">
        개인정보 보호책임자
        <input
          name="privacy_officer"
          defaultValue={content.privacy_officer}
          required
          className="rounded-md border border-zinc-300 px-3 py-2 text-sm text-zinc-900 outline-none focus:border-brand"
        />
        <span className="text-xs font-normal text-zinc-500">
          예: 성명: 홍길동 / 직책: 원장 / 연락처: 010-0000-0000
        </span>
      </label>

      <label className="flex flex-col gap-1.5 text-sm font-medium text-zinc-700">
        개인정보 처리방침 본문
        <span className="text-xs font-normal text-zinc-500">
          {"{{business_name}}, {{business_address}}, {{business_phone}}, {{privacy_officer}}는 저장된 사업자 정보와 보호책임자로 자동으로 바뀝니다. 지우지 말고 그대로 두세요. 빈 줄로 문단을 나눕니다."}
        </span>
        <textarea
          name="privacy_policy_body"
          defaultValue={content.privacy_policy_body}
          required
          rows={30}
          className="rounded-md border border-zinc-300 px-3 py-2 text-sm text-zinc-900 outline-none focus:border-brand"
        />
      </label>

      {state.error && (
        <p className="text-sm font-medium text-red-500">{state.error}</p>
      )}
      {state.success && (
        <p className="text-sm font-medium text-brand-dark">저장되었습니다.</p>
      )}

      <div className="flex items-center gap-3">
        <button
          type="submit"
          disabled={isPending}
          className="rounded-md bg-brand px-4 py-2 text-sm font-semibold text-white hover:bg-brand-dark disabled:opacity-60"
        >
          {isPending ? "저장 중..." : "저장"}
        </button>
        <a
          href="/privacy"
          target="_blank"
          rel="noreferrer"
          className="text-sm text-zinc-500 underline hover:text-brand-dark"
        >
          공개 페이지 보기
        </a>
      </div>
    </form>
  );
}
