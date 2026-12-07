import { notFound } from "next/navigation";
import Link from "next/link";
import { createAdminClient } from "@/lib/supabase/admin";
import { requireCourseManager } from "@/lib/teachers";
import { formatDate } from "@/lib/formatDateTime";

export const dynamic = "force-dynamic";

interface QuestionRow {
  id: string;
  order_no: number;
  sentence: string;
  answer: string;
  distractor: string;
  explanation: string | null;
  blank_start: number;
  blank_end: number;
}

interface AttemptRow {
  question_id: string;
  round_no: number;
  is_correct: boolean | null;
  timed_out: boolean;
}

// 오답을 모아 볼 회차(6회차부터는 복습이라 뺀다).
const ROUNDS = [
  { no: 1, label: "1차 시험" },
  { no: 2, label: "1차 재시험" },
  { no: 3, label: "2차 시험" },
  { no: 4, label: "2차 재시험" },
  { no: 5, label: "3차 재시험" },
] as const;

interface RoundStat {
  taken: number;
  wrong: number;
  timedOut: number;
}

// 한 세트의 답한 풀이를 모두 가져온다(한 번에 1000행까지만 오므로 나눠 받는다).
async function fetchAttempts(
  supabase: ReturnType<typeof createAdminClient>,
  setId: string,
): Promise<AttemptRow[]> {
  const pageSize = 1000;
  const rows: AttemptRow[] = [];
  for (let from = 0; ; from += pageSize) {
    const { data, error } = await supabase
      .from("grammar_attempts")
      .select("question_id, round_no, is_correct, timed_out")
      .eq("grammar_set_id", setId)
      .lte("round_no", 5)
      .not("answered_at", "is", null)
      .order("id", { ascending: true })
      .range(from, from + pageSize - 1)
      .returns<AttemptRow[]>();
    if (error) throw new Error(error.message);
    rows.push(...(data ?? []));
    if (!data || data.length < pageSize) return rows;
  }
}

export default async function Page({
  params,
}: {
  params: Promise<{ courseId: string; setId: string }>;
}) {
  const { courseId, setId } = await params;

  // 관리자 또는 이 강좌에 배정된 강사만 들어올 수 있다.
  try {
    await requireCourseManager(courseId);
  } catch {
    notFound();
  }

  const supabase = createAdminClient();
  const [{ data: grammarSet }, { data: questions }, attempts] = await Promise.all([
    supabase
      .from("grammar_sets")
      .select("id, title, week, is_hidden, created_at")
      .eq("id", setId)
      .eq("course_id", courseId)
      .maybeSingle(),
    supabase
      .from("grammar_questions")
      .select("id, order_no, sentence, answer, distractor, explanation, blank_start, blank_end")
      .eq("grammar_set_id", setId)
      .order("order_no", { ascending: true })
      .returns<QuestionRow[]>(),
    fetchAttempts(supabase, setId),
  ]);

  if (!grammarSet) {
    notFound();
  }

  // 문제별·회차별 응시 수와 오답 수.
  const stats = new Map<string, Map<number, RoundStat>>();
  for (const attempt of attempts) {
    const byRound = stats.get(attempt.question_id) ?? new Map<number, RoundStat>();
    const stat = byRound.get(attempt.round_no) ?? { taken: 0, wrong: 0, timedOut: 0 };
    stat.taken += 1;
    if (!attempt.is_correct) stat.wrong += 1;
    if (attempt.timed_out) stat.timedOut += 1;
    byRound.set(attempt.round_no, stat);
    stats.set(attempt.question_id, byRound);
  }
  const roundsTaken = ROUNDS.filter((round) =>
    attempts.some((attempt) => attempt.round_no === round.no),
  );

  const weekLabel = grammarSet.week !== null ? `${grammarSet.week}주차` : "주차 미지정";

  return (
    <div className="mx-auto flex w-full max-w-6xl flex-1 flex-col gap-6 px-4 py-6 sm:px-6 sm:py-12">
      <div>
        <Link
          href={`/mypage/teaching/${courseId}/week/${grammarSet.week ?? "none"}`}
          className="text-sm font-semibold text-zinc-500 hover:text-brand-dark"
        >
          ← {weekLabel}
        </Link>
        <h1 className="mt-3 text-2xl font-bold text-zinc-900">{grammarSet.title}</h1>
        <p className="mt-1 text-sm text-zinc-500">
          {weekLabel} · 문제 {questions?.length ?? 0}개 · {formatDate(grammarSet.created_at)} 등록
          {grammarSet.is_hidden ? " · 비공개" : ""}
        </p>
      </div>

      {roundsTaken.length > 0 && (
        <section className="rounded-lg border border-zinc-200 bg-white p-4">
          <h2 className="text-sm font-bold text-zinc-900">회차별 오답</h2>
          <div className="mt-3 grid grid-cols-2 gap-2 sm:grid-cols-5">
            {roundsTaken.map((round) => {
              let taken = 0;
              let wrong = 0;
              for (const byRound of stats.values()) {
                const stat = byRound.get(round.no);
                if (stat) {
                  taken += stat.taken;
                  wrong += stat.wrong;
                }
              }
              return (
                <div key={round.no} className="rounded-md bg-zinc-50 px-3 py-2">
                  <p className="text-xs font-semibold text-zinc-500">{round.label}</p>
                  <p className="mt-0.5 text-sm font-bold text-zinc-900">
                    오답 {wrong}
                    <span className="font-normal text-zinc-400"> / 응답 {taken}</span>
                  </p>
                </div>
              );
            })}
          </div>
        </section>
      )}

      <ol className="flex flex-col gap-3">
        {questions?.map((question) => (
          <li key={question.id} className="rounded-lg border border-zinc-200 bg-white p-4">
            <div className="flex items-start gap-3">
              <span className="mt-0.5 flex h-6 w-6 shrink-0 items-center justify-center rounded-full bg-zinc-100 text-xs font-bold text-zinc-500">
                {question.order_no}
              </span>
              <div className="min-w-0 flex-1 space-y-2">
                <p className="text-sm text-zinc-900">
                  {question.sentence.slice(0, question.blank_start)}
                  <span className="rounded bg-brand-light px-1 font-semibold text-brand-dark">
                    {question.sentence.slice(question.blank_start, question.blank_end)}
                  </span>
                  {question.sentence.slice(question.blank_end)}
                </p>
                <p className="text-xs text-zinc-600">
                  <span className="font-semibold text-brand-dark">정답</span> {question.answer}
                  <span className="mx-2 text-zinc-300">|</span>
                  <span className="font-semibold text-zinc-500">다른 보기</span>{" "}
                  {question.distractor}
                </p>
                {question.explanation && (
                  <p className="text-xs text-zinc-500">해설: {question.explanation}</p>
                )}
                {roundsTaken.length > 0 && (
                  <div className="flex flex-wrap gap-1.5 pt-1">
                    {roundsTaken.map((round) => {
                      const stat = stats.get(question.id)?.get(round.no);
                      if (!stat) return null;
                      return (
                        <span
                          key={round.no}
                          className={`rounded-full px-2 py-0.5 text-xs font-semibold ${
                            stat.wrong > 0 ? "bg-red-50 text-red-600" : "bg-zinc-100 text-zinc-500"
                          }`}
                        >
                          {round.label} 오답 {stat.wrong}/{stat.taken}
                          {stat.timedOut > 0 ? ` (시간 초과 ${stat.timedOut})` : ""}
                        </span>
                      );
                    })}
                  </div>
                )}
              </div>
            </div>
          </li>
        ))}
      </ol>
    </div>
  );
}
