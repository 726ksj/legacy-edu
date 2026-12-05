"use server";

import { revalidatePath } from "next/cache";
import { createAdminClient } from "@/lib/supabase/admin";
import { requireAdmin } from "@/lib/supabase/server";
import { createMuxClient } from "@/lib/mux";

export interface CreateCourseState {
  error?: string;
  success?: boolean;
}

async function resolveInstructor(
  supabase: ReturnType<typeof createAdminClient>,
  instructorId: string,
) {
  const { data, error } = await supabase
    .from("instructors")
    .select("name, subject, profile_id")
    .eq("id", instructorId)
    .maybeSingle();

  if (error || !data) {
    throw new Error("선택한 강사를 찾을 수 없습니다.");
  }

  return data;
}

// 담당 강사/조교 계정은 강좌당 각각 하나만 지원한다(현재 단계 범위).
// role별로 기존 배정을 지우고 새로 고른 계정으로 다시 넣는 식으로 항상
// 최신 상태로 맞춘다 - 강사 배정을 바꿀 때 조교 배정까지 지워지면
// 안 되니 role을 걸고 지운다.
async function syncCourseStaff(
  supabase: ReturnType<typeof createAdminClient>,
  courseId: string,
  role: "teacher" | "assistant",
  profileId: string,
): Promise<string | null> {
  const { data: current, error: readError } = await supabase
    .from("course_teachers")
    .select("profile_id")
    .eq("course_id", courseId)
    .eq("role", role);
  if (readError) {
    return `담당 ${role === "teacher" ? "강사" : "조교"} 정보를 불러오지 못했습니다: ${readError.message}`;
  }

  const currentIds = (current ?? []).map((row) => row.profile_id as string);
  // 이미 원하는 상태면 건드리지 않는다.
  if (
    (profileId === "" && currentIds.length === 0) ||
    (profileId !== "" && currentIds.length === 1 && currentIds[0] === profileId)
  ) {
    return null;
  }

  const { error: deleteError } = await supabase
    .from("course_teachers")
    .delete()
    .eq("course_id", courseId)
    .eq("role", role);
  if (deleteError) {
    return `담당 배정을 바꾸지 못했습니다: ${deleteError.message}`;
  }

  if (profileId) {
    const { error: insertError } = await supabase
      .from("course_teachers")
      .insert({ course_id: courseId, profile_id: profileId, role });
    if (insertError) {
      // 지운 배정을 되돌려, 담당자가 비어 버리는 일을 막는다.
      if (currentIds.length > 0) {
        await supabase.from("course_teachers").insert(
          currentIds.map((id) => ({ course_id: courseId, profile_id: id, role })),
        );
      }
      return `담당 배정을 저장하지 못했습니다: ${insertError.message}`;
    }
  }
  return null;
}

// 조교로 고른 계정이 실제 조교 계정인지 확인한다(빈 값은 "배정 안 함").
async function validateAssistant(
  supabase: ReturnType<typeof createAdminClient>,
  profileId: string,
): Promise<string | null> {
  if (!profileId) return null;
  const { data } = await supabase
    .from("profiles")
    .select("role")
    .eq("id", profileId)
    .maybeSingle();
  return data?.role === "assistant" ? null : "선택한 조교 계정을 찾을 수 없습니다.";
}

function readCourseInfoField(formData: FormData, name: string) {
  const text = String(formData.get(name) ?? "").trim();
  return text || null;
}

function validateListingInput(formData: FormData): string | null {
  const price = String(formData.get("price") ?? "").replace(/,/g, "").trim();
  if (price && !/^\d+$/.test(price)) {
    return "가격은 0 이상의 숫자로 입력해주세요.";
  }
  const weeks = String(formData.get("durationWeeks") ?? "").trim();
  if (weeks && !/^[1-9]\d*$/.test(weeks)) {
    return "수강기간(주)은 1 이상의 정수로 입력해주세요.";
  }
  return null;
}

function readListingFields(formData: FormData) {
  const level = String(formData.get("level") ?? "").trim();
  const isBest = formData.get("isBest") === "on";
  const durationWeeksRaw = String(formData.get("durationWeeks") ?? "").trim();
  const priceRaw = String(formData.get("price") ?? "")
    .replace(/,/g, "")
    .trim();

  const durationWeeks = durationWeeksRaw ? Number(durationWeeksRaw) : null;

  return {
    level: level || null,
    is_best: isBest,
    duration_days: durationWeeks ? durationWeeks * 7 : null,
    // 수강기간(주)이 곧 주차별 관리의 주차 수다. 1~52주만 주차 구성을 쓴다.
    total_weeks:
      durationWeeks && durationWeeks >= 1 && durationWeeks <= 52
        ? Math.round(durationWeeks)
        : null,
    // 시작일 입력이 없는 폼(예전 수정 화면)에서 저장해도 값이 지워지지
    // 않도록, 필드가 폼에 있을 때만 갱신한다.
    ...(formData.has("startDate")
      ? { start_date: String(formData.get("startDate") ?? "").trim() || null }
      : {}),
    price: priceRaw ? Number(priceRaw) : 0,
    course_scope: readCourseInfoField(formData, "courseScope"),
    content_features: readCourseInfoField(formData, "contentFeatures"),
    target_audience: readCourseInfoField(formData, "targetAudience"),
  };
}

export async function createCourse(
  _prevState: CreateCourseState,
  formData: FormData,
): Promise<CreateCourseState> {
  await requireAdmin();
  const title = String(formData.get("title") ?? "").trim();
  const instructorId = String(formData.get("instructorId") ?? "").trim();
  const assistantProfileId = String(
    formData.get("assistantProfileId") ?? "",
  ).trim();
  const school = String(formData.get("school") ?? "").trim();
  const listingError = validateListingInput(formData);
  if (listingError) {
    return { error: listingError };
  }
  const listingFields = readListingFields(formData);

  if (!title || !instructorId) {
    return { error: "강좌명과 강사를 선택해주세요." };
  }

  const supabase = createAdminClient();
  const assistantError = await validateAssistant(supabase, assistantProfileId);
  if (assistantError) {
    return { error: assistantError };
  }

  let instructor;
  try {
    instructor = await resolveInstructor(supabase, instructorId);
  } catch (err) {
    return { error: err instanceof Error ? err.message : "강사 조회에 실패했습니다." };
  }

  // 선택한 강사의 로그인 계정이 곧 이 강좌의 담당 강사(영상 업로드/공지
  // 작성 권한)가 된다. 계정이 연결되지 않은 강사로는 강좌를 만들 수 없다.
  if (!instructor.profile_id) {
    return {
      error:
        "선택한 강사에 로그인 계정이 연결되어 있지 않습니다. 강사 관리에서 계정을 먼저 연결해주세요.",
    };
  }

  const { data: inserted, error } = await supabase
    .from("courses")
    .insert({
      subject: instructor.subject,
      title,
      teacher_name: instructor.name,
      instructor_id: instructorId,
      school: school || null,
      ...listingFields,
    })
    .select("id")
    .single();

  if (error || !inserted) {
    return { error: error?.message ?? "등록에 실패했습니다." };
  }

  const staffError =
    (await syncCourseStaff(supabase, inserted.id, "teacher", instructor.profile_id)) ??
    (await syncCourseStaff(supabase, inserted.id, "assistant", assistantProfileId));
  if (staffError) {
    // 담당자 없는 강좌가 남지 않도록 방금 만든 강좌를 되돌린다.
    await supabase.from("courses").delete().eq("id", inserted.id);
    return { error: staffError };
  }

  revalidatePath("/admin/courses");
  revalidatePath("/courses/high");
  revalidatePath("/courses/middle");
  revalidatePath(`/courses/${inserted.id}`);
  return { success: true };
}

export async function updateCourse(
  courseId: string,
  _prevState: CreateCourseState,
  formData: FormData,
): Promise<CreateCourseState> {
  await requireAdmin();
  const title = String(formData.get("title") ?? "").trim();
  const instructorId = String(formData.get("instructorId") ?? "").trim();
  const assistantProfileId = String(
    formData.get("assistantProfileId") ?? "",
  ).trim();
  const school = String(formData.get("school") ?? "").trim();
  const listingError = validateListingInput(formData);
  if (listingError) {
    return { error: listingError };
  }
  const listingFields = readListingFields(formData);

  if (!title || !instructorId) {
    return { error: "강좌명과 강사를 선택해주세요." };
  }

  const supabase = createAdminClient();
  const assistantError = await validateAssistant(supabase, assistantProfileId);
  if (assistantError) {
    return { error: assistantError };
  }

  let instructor;
  try {
    instructor = await resolveInstructor(supabase, instructorId);
  } catch (err) {
    return { error: err instanceof Error ? err.message : "강사 조회에 실패했습니다." };
  }

  const { error } = await supabase
    .from("courses")
    .update({
      subject: instructor.subject,
      title,
      teacher_name: instructor.name,
      instructor_id: instructorId,
      school: school || null,
      ...listingFields,
    })
    .eq("id", courseId);

  if (error) {
    return { error: error.message };
  }

  // 담당 강사 계정은 항상 선택한 강사 카드의 계정과 같게 맞춘다. 계정이
  // 연결되지 않은 강사라면 담당 강사 배정은 비워진다(예전에 따로 배정해 둔
  // 계정이 남아 다른 강사의 강좌를 관리하는 일이 없도록).
  const teacherError = await syncCourseStaff(
    supabase,
    courseId,
    "teacher",
    instructor.profile_id ?? "",
  );
  if (teacherError) {
    return { error: teacherError };
  }
  // 조교 선택이 없는 폼(예전 수정 화면)에서 저장해도 배정이 지워지지 않게
  // 필드가 있을 때만 맞춘다.
  if (formData.has("assistantProfileId")) {
    const assistantSyncError = await syncCourseStaff(
      supabase,
      courseId,
      "assistant",
      assistantProfileId,
    );
    if (assistantSyncError) {
      return { error: assistantSyncError };
    }
  }

  revalidatePath("/admin/courses");
  revalidatePath(`/admin/courses/${courseId}`);
  revalidatePath("/courses/high");
  revalidatePath("/courses/middle");
  revalidatePath(`/courses/${courseId}`);
  revalidatePath(`/my-classroom/${courseId}`);
  return { success: true };
}

export async function deleteCourse(id: string): Promise<{ error?: string }> {
  await requireAdmin();
  const supabase = createAdminClient();

  // 결제(주문) 내역이 있는 강좌는 DB가 삭제를 막는다. 영상부터 지워 버리면
  // 강좌는 남고 영상만 사라지므로, 먼저 확인해서 아예 시작하지 않는다.
  const { count: orderCount, error: orderError } = await supabase
    .from("order_items")
    .select("id", { count: "exact", head: true })
    .eq("course_id", id);
  if (orderError) {
    return { error: `삭제 전 확인에 실패했습니다: ${orderError.message}` };
  }
  if ((orderCount ?? 0) > 0) {
    return {
      error:
        "결제(주문) 내역이 있는 강좌는 삭제할 수 없습니다. 환불 이력 보존을 위해 남겨 두어야 합니다.",
    };
  }

  const { data: lessons } = await supabase
    .from("lessons")
    .select("mux_asset_id")
    .eq("course_id", id)
    .not("mux_asset_id", "is", null);

  // DB를 먼저 지운다. 실패하면 영상은 그대로 두고 오류를 알린다.
  const { error: deleteError } = await supabase.from("courses").delete().eq("id", id);
  if (deleteError) {
    return { error: `강좌를 삭제하지 못했습니다: ${deleteError.message}` };
  }

  // lessons 행은 FK CASCADE로 같이 지워지지만 Mux의 실제 영상 파일은 안 지워져서
  // 따로 지운다. 안 지우면 고아 파일로 남아 계속 과금된다.
  if (lessons && lessons.length > 0) {
    const mux = createMuxClient();
    await Promise.all(
      lessons.map((lesson) =>
        mux.video.assets.delete(lesson.mux_asset_id!).catch(() => {
          // 이미 없거나 삭제 실패해도 강좌 삭제는 끝난 상태
        }),
      ),
    );
  }

  revalidatePath("/admin/courses");
  return {};
}
