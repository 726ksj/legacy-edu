import Link from "next/link";
import { createAdminClient } from "@/lib/supabase/admin";
import { formatDate } from "@/lib/formatDateTime";
import UploadSentenceSetForm from "./UploadSentenceSetForm";
import { SentenceSetDeleteButton, SentenceSetHideButton } from "./SentenceSetActions";
import { timerLabel } from "@/lib/testTimer";

interface SentenceSetRow {
  id: string;
  title: string;
  week: number | null;
  is_hidden: boolean;
  timer_seconds: number | null;
  created_at: string;
  sentence_questions: { count: number }[];
}

// 한 주차의 문장 배열 세트 업로드 + 목록.
export default async function SentenceSection({
  courseId,
  week,
  totalWeeks,
}: {
  courseId: string;
  week: number | null;
  totalWeeks: number;
}) {
  if (week === null) {
    return (
      <p className="rounded-lg border border-zinc-200 bg-white px-4 py-10 text-center text-sm text-zinc-400">
        문장 배열은 주차를 정해서 등록합니다. 1~{totalWeeks}주차 화면에서 등록해주세요.
      </p>
    );
  }

  const supabase = createAdminClient();
  const { data: rows, error } = await supabase
    .from("sentence_sets")
    .select("id, title, week, is_hidden, created_at, timer_seconds, sentence_questions(count)")
    .eq("course_id", courseId)
    .eq("week", week)
    .order("created_at", { ascending: false })
    .returns<SentenceSetRow[]>();

  const sets = rows ?? [];

  return (
    <div className="flex flex-col gap-4">
      <UploadSentenceSetForm courseId={courseId} defaultWeek={week} totalWeeks={totalWeeks} />

      {error && (
        <p className="rounded-lg border border-red-200 bg-red-50 px-4 py-3 text-sm font-medium text-red-600">
          문장 배열 목록을 불러오지 못했습니다: {error.message}
        </p>
      )}

      <div className="overflow-x-auto rounded-lg border border-zinc-200 bg-white">
        <table className="w-full min-w-[760px] text-left text-sm">
          <thead className="bg-zinc-50 text-xs font-semibold text-zinc-500">
            <tr>
              <th className="px-4 py-3">제목</th>
              <th className="w-20 px-4 py-3">문제 수</th>
              <th className="w-32 px-4 py-3">타이머</th>
              <th className="w-28 px-4 py-3">등록일</th>
              <th className="w-20 px-2 py-3 text-center">문제 보기</th>
              <th className="w-20 px-2 py-3 text-center">숨김</th>
              <th className="w-20 px-2 py-3 text-center">삭제</th>
            </tr>
          </thead>
          <tbody className="divide-y divide-zinc-100">
            {sets.map((set) => (
              <tr key={set.id} className={set.is_hidden ? "bg-zinc-50" : ""}>
                <td className="px-4 py-3">
                  <p className="flex flex-wrap items-center gap-2 font-medium text-zinc-900">
                    {set.title}
                    {set.is_hidden && (
                      <span className="rounded bg-zinc-200 px-1.5 py-0.5 text-[11px] font-semibold text-zinc-600">
                        비공개
                      </span>
                    )}
                  </p>
                </td>
                <td className="px-4 py-3 text-zinc-700">{set.sentence_questions[0]?.count ?? 0}개</td>
                <td className="px-4 py-3 text-zinc-700">
                  {timerLabel(set.timer_seconds)}
                </td>
                <td className="px-4 py-3 text-zinc-500">{formatDate(set.created_at)}</td>
                <td className="px-2 py-3 text-center">
                  <Link
                    href={`/mypage/teaching/${courseId}/sentence/${set.id}`}
                    className="text-xs font-semibold text-brand-dark hover:underline"
                  >
                    문제 보기
                  </Link>
                </td>
                <td className="px-2 py-3 text-center">
                  <SentenceSetHideButton setId={set.id} courseId={courseId} hidden={set.is_hidden} />
                </td>
                <td className="px-2 py-3 text-center">
                  <SentenceSetDeleteButton setId={set.id} courseId={courseId} />
                </td>
              </tr>
            ))}
            {sets.length === 0 && (
              <tr>
                <td colSpan={7} className="px-4 py-8 text-center text-zinc-400">
                  {error ? "목록을 불러오지 못했습니다." : "등록된 문장 배열 세트가 없습니다."}
                </td>
              </tr>
            )}
          </tbody>
        </table>
      </div>
    </div>
  );
}
