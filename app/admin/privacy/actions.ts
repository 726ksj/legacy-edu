"use server";

import { revalidatePath } from "next/cache";
import { createAdminClient } from "@/lib/supabase/admin";
import { requireAdmin } from "@/lib/supabase/server";
import { PRIVACY_KEYS } from "../content/keys";

export interface PrivacyState {
  error?: string;
  success?: boolean;
}

export async function updatePrivacyPolicy(
  _prevState: PrivacyState,
  formData: FormData,
): Promise<PrivacyState> {
  await requireAdmin();
  const rows = PRIVACY_KEYS.map((key) => ({
    key,
    value: String(formData.get(key) ?? "").trim(),
  }));

  if (rows.some((row) => !row.value)) {
    return { error: "모든 항목을 입력해주세요." };
  }

  const supabase = createAdminClient();
  const { error } = await supabase.from("site_content").upsert(rows);
  if (error) {
    return { error: error.message };
  }

  revalidatePath("/admin/privacy");
  revalidatePath("/privacy");
  return { success: true };
}
