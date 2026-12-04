import { createAdminClient } from "@/lib/supabase/admin";
import SiteContentForm from "./SiteContentForm";
import { CONTENT_DEFAULTS, type SiteContentMap } from "./keys";

export const dynamic = "force-dynamic";

export default async function Page() {
  const supabase = createAdminClient();
  const { data: rows, error } = await supabase
    .from("site_content")
    .select("key, value");

  const content: SiteContentMap = { ...CONTENT_DEFAULTS };
  for (const row of rows ?? []) {
    if (row.key in content) {
      content[row.key as keyof SiteContentMap] = row.value;
    }
  }

  return (
    <div className="flex flex-1 flex-col p-8">
      <h1 className="text-2xl font-bold text-zinc-900">홈/소개 문구 관리</h1>
      {error && (
        <p className="mt-6 text-sm font-medium text-red-500">
          내용을 불러오지 못했습니다: {error.message}
        </p>
      )}

      <div className="mt-6">
        <SiteContentForm content={content} />
      </div>
    </div>
  );
}
