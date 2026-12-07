import ExcelJS from "exceljs";
import { getAuthUser } from "@/lib/supabase/server";
import { GRAMMAR_HEADERS, MAX_GRAMMAR_QUESTIONS } from "@/lib/grammarUpload";

export const dynamic = "force-dynamic";

// 어법 선택 문제 업로드용 엑셀 양식. 한 행이 한 문제다.
export async function GET() {
  const user = await getAuthUser();
  if (!user) {
    return new Response("로그인이 필요합니다.", { status: 401 });
  }

  const workbook = new ExcelJS.Workbook();
  const sheet = workbook.addWorksheet("어법 선택");

  sheet.columns = GRAMMAR_HEADERS.map((header) => ({
    header,
    key: header,
    width: header === "영어 문장" || header === "해설" ? 56 : 20,
  }));
  sheet.getRow(1).font = { bold: true };
  // 첫 열 제목에 메모로 입력 방법을 안내한다(셀 값이 아니라 업로드 읽기에는 영향이 없다).
  sheet.getCell("A1").note = `한 파일에는 최대 ${MAX_GRAMMAR_QUESTIONS}문제까지 올릴 수 있습니다. 영어 문장에는 정답 표현이 들어간 원문을 입력하고, 빈칸이 될 정답 자리를 반드시 [대괄호]로 감싸주세요(예: That is not to [say] they were untrained.). 대괄호 안은 정답 칸과 같아야 합니다. 해설은 비워도 됩니다.`;

  sheet.addRow(["That is not to [say] they were untrained.", "say", "saying", "to부정사 뒤 동사원형"]);
  sheet.addRow([
    "The number of students who [are] absent has increased.",
    "are",
    "is",
    "선행사 students(복수)에 맞춘 동사",
  ]);
  sheet.eachRow((row) => {
    row.alignment = { vertical: "top", wrapText: true };
  });

  const buffer = await workbook.xlsx.writeBuffer();

  return new Response(buffer as ArrayBuffer, {
    headers: {
      "Content-Type": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
      "Content-Disposition": `attachment; filename="grammar-template.xlsx"; filename*=UTF-8''${encodeURIComponent("어법 선택_업로드_양식.xlsx")}`,
      "Cache-Control": "no-store",
    },
  });
}
