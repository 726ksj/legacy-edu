"use server";

import ExcelJS from "exceljs";
import { revalidatePath } from "next/cache";
import { createAdminClient } from "@/lib/supabase/admin";
import { requireCourseManager } from "@/lib/teachers";
import { cellToString } from "@/lib/scoreUpload";
import { parseWeekField } from "@/lib/weeks";
import { validateWeekForCourse } from "@/lib/courseWeeks";
import {
  MAX_GRAMMAR_QUESTIONS,
  REQUIRED_GRAMMAR_HEADERS,
  annotateGrammarRows,
  countGrammarErrors,
  findMissingGrammarHeaders,
  type GrammarPreviewRow,
  type GrammarRowInput,
} from "@/lib/grammarUpload";
import { parseTimer, TIMER_ERROR } from "@/lib/testTimer";

function revalidateGrammarPages(courseId: string) {
  revalidatePath(`/mypage/teaching/${courseId}`, "layout");
}

async function assertGrammarSetInCourse(
  supabase: ReturnType<typeof createAdminClient>,
  setId: string,
  courseId: string,
) {
  const { data } = await supabase
    .from("grammar_sets")
    .select("id")
    .eq("id", setId)
    .eq("course_id", courseId)
    .maybeSingle();
  if (!data) {
    throw new Error("이 강좌의 어법 선택 세트가 아닙니다.");
  }
}

export interface GrammarPreviewState {
  error?: string;
  fileName?: string;
  rows?: GrammarPreviewRow[];
}

// 엑셀을 읽어 DB에 쓰지 않고 행별 검증 결과만 돌려준다(미리보기). 오류가 있으면
// 엑셀을 고쳐 다시 올리게 하고, 오류가 없을 때만 registerGrammarSet으로 등록한다.
export async function previewGrammarSet(
  courseId: string,
  _prevState: GrammarPreviewState,
  formData: FormData,
): Promise<GrammarPreviewState> {
  await requireCourseManager(courseId);
  const file = formData.get("file");

  if (!(file instanceof File) || file.size === 0) {
    return { error: "엑셀 파일을 선택해주세요." };
  }

  const workbook = new ExcelJS.Workbook();
  try {
    await workbook.xlsx.load(await file.arrayBuffer());
  } catch {
    return { error: "엑셀 파일을 읽지 못했습니다. .xlsx 파일인지 확인해주세요." };
  }

  const worksheet = workbook.worksheets[0];
  if (!worksheet) {
    return { error: "시트를 찾을 수 없습니다." };
  }

  const columnIndex = new Map<string, number>();
  const headers: string[] = [];
  worksheet.getRow(1).eachCell((cell, colNumber) => {
    const header = cellToString(cell.value).trim();
    if (header) {
      headers.push(header);
      columnIndex.set(header, colNumber);
    }
  });

  const missing = findMissingGrammarHeaders(headers);
  if (missing.length > 0) {
    return {
      error: `엑셀 첫 행에 다음 열이 없습니다: ${missing.join(", ")} (필수 열: ${REQUIRED_GRAMMAR_HEADERS.join(", ")})`,
    };
  }

  const inputs: GrammarRowInput[] = [];
  worksheet.eachRow((row, rowNumber) => {
    if (rowNumber === 1) return;
    const get = (header: string) => {
      const col = columnIndex.get(header);
      return col ? cellToString(row.getCell(col).value) : "";
    };
    const input: GrammarRowInput = {
      row: rowNumber,
      sentence: get("영어 문장"),
      answer: get("정답"),
      distractor: get("다른 보기"),
      explanation: get("해설"),
    };
    // 완전히 빈 행은 조용히 건너뛴다 (엑셀 끝부분에 흔함).
    if (!input.sentence && !input.answer && !input.distractor && !input.explanation) return;
    inputs.push(input);
  });

  if (inputs.length === 0) {
    return { error: "업로드할 문제가 없습니다." };
  }
  if (inputs.length > MAX_GRAMMAR_QUESTIONS) {
    return {
      error: `한 세트에는 문제 ${MAX_GRAMMAR_QUESTIONS}개까지 등록할 수 있습니다. 파일을 나눠 올려주세요.`,
    };
  }

  return { fileName: file.name, rows: annotateGrammarRows(inputs) };
}

export interface RegisterGrammarSetInput {
  // 시험 전체 제한 시간(초). 입력한 글자 그대로.
  timer: string;
  title: string;
  week: number | null;
  questions: GrammarRowInput[];
}

// 미리보기에서 오류가 없던 문제를 어법 선택 세트로 저장한다. 클라이언트가 보낸
// 값이라 서버에서 같은 규칙으로 한 번 더 검증한다.
export async function registerGrammarSet(
  courseId: string,
  input: RegisterGrammarSetInput,
): Promise<{ error?: string; successCount?: number }> {
  const user = await requireCourseManager(courseId);
  const title = input.title.trim();
  const week = parseWeekField(input.week === null ? null : String(input.week));

  if (!week) {
    return { error: "주차를 선택해주세요." };
  }
  const weekError = await validateWeekForCourse(courseId, week);
  if (weekError) {
    return { error: weekError };
  }
  if (!title) {
    return { error: "어법 선택 세트 제목을 입력해주세요." };
  }
  if (input.questions.length === 0 || input.questions.length > MAX_GRAMMAR_QUESTIONS) {
    return { error: "등록할 문제가 올바르지 않습니다." };
  }

  const rows = annotateGrammarRows(input.questions);
  if (countGrammarErrors(rows) > 0) {
    return {
      error: "오류가 있는 행이 있어 등록할 수 없습니다. 표에서 오류를 고친 뒤 다시 등록해주세요.",
    };
  }

  const timerSeconds = parseTimer(input.timer);
  if (timerSeconds === null) {
    return { error: TIMER_ERROR };
  }

  const supabase = createAdminClient();

  const { data: grammarSet, error: setError } = await supabase
    .from("grammar_sets")
    .insert({
      course_id: courseId,
      week,
      title,
      created_by: user.id,
      timer_seconds: timerSeconds,
    })
    .select("id")
    .single();
  if (setError || !grammarSet) {
    return { error: `세트 생성 중 오류가 발생했습니다: ${setError?.message ?? ""}` };
  }

  const { error: questionsError } = await supabase.from("grammar_questions").insert(
    rows.map((row, index) => ({
      grammar_set_id: grammarSet.id,
      order_no: index + 1,
      sentence: row.sentence,
      answer: row.answer,
      distractor: row.distractor,
      explanation: row.explanation || null,
      blank_start: row.blankStart,
      blank_end: row.blankEnd,
    })),
  );
  if (questionsError) {
    // 문제 저장에 실패하면 방금 만든 세트도 함께 정리해서 빈 세트가 남지 않게 한다.
    await supabase.from("grammar_sets").delete().eq("id", grammarSet.id);
    return { error: `문제 저장 중 오류가 발생했습니다: ${questionsError.message}` };
  }

  revalidateGrammarPages(courseId);
  return { successCount: rows.length };
}

export async function deleteGrammarSet(setId: string, courseId: string) {
  await requireCourseManager(courseId);
  const supabase = createAdminClient();
  await assertGrammarSetInCourse(supabase, setId, courseId);

  await supabase.from("grammar_sets").delete().eq("id", setId);
  revalidateGrammarPages(courseId);
}

// 학생에게 임시로 숨기거나 다시 공개한다. 문제는 그대로 두고 is_hidden만 바꾼다.
export async function setGrammarSetHidden(setId: string, courseId: string, hidden: boolean) {
  await requireCourseManager(courseId);
  const supabase = createAdminClient();
  await assertGrammarSetInCourse(supabase, setId, courseId);

  await supabase.from("grammar_sets").update({ is_hidden: hidden }).eq("id", setId);
  revalidateGrammarPages(courseId);
}
