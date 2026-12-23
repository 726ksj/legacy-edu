import type { Metadata } from "next";
import { createClient } from "@/lib/supabase/server";
import { CONTENT_DEFAULTS, type SiteContentMap } from "@/app/admin/content/keys";

export const metadata: Metadata = {
  title: "개인정보 처리방침 | LEGACY EDU",
};

// 본문 안의 {{키}}를 관리자가 입력한 사업자 정보로 바꾼다.
const TOKEN_KEYS = [
  "business_name",
  "business_address",
  "business_phone",
  "privacy_officer",
] as const;

export default async function PrivacyPolicyPage() {
  const supabase = await createClient();
  const { data: rows } = await supabase.from("site_content").select("key, value");

  const content: SiteContentMap = { ...CONTENT_DEFAULTS };
  for (const row of rows ?? []) {
    if (row.key in content) {
      content[row.key as keyof SiteContentMap] = row.value;
    }
  }

  let body = content.privacy_policy_body;
  for (const key of TOKEN_KEYS) {
    body = body.replaceAll(`{{${key}}}`, content[key]);
  }
  const paragraphs = body
    .split(/\n{2,}/)
    .map((p) => p.trim())
    .filter(Boolean);

  return (
    <section className="mx-auto flex w-full max-w-3xl flex-1 flex-col gap-10 px-4 py-6 sm:px-6 sm:py-16">
      <div className="flex flex-col gap-4">
        <span className="text-xs font-semibold uppercase tracking-[0.25em] text-brand">
          Privacy Policy
        </span>
        <h1 className="text-3xl font-bold tracking-tight text-zinc-900 sm:text-4xl">
          개인정보 처리방침
        </h1>
        <div className="h-[3px] w-12 rounded-full bg-brand" />
      </div>

      <div className="space-y-5 text-base leading-relaxed text-zinc-600">
        {paragraphs.map((paragraph, i) => (
          <p key={i} className="whitespace-pre-line">
            {paragraph}
          </p>
        ))}
      </div>
    </section>
  );
}
