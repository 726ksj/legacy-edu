import { Fragment } from "react";
import { notFound } from "next/navigation";
import Link from "next/link";
import { createAdminClient } from "@/lib/supabase/admin";
import { requireCourseGradeManager } from "@/lib/teachers";
import { currentWeek, weeksOf } from "@/lib/weeks";
import {
  buildStudentResults,
  type ResultAttempt,
  type ResultStudent,
} from "@/lib/vocabResults";

export const dynamic = "force-dynamic";

type TestType = "vocab" | "writing" | "order" | "sentence";

const TEST_TYPES: { key: TestType; label: string }[] = [
  { key: "vocab", label: "단어(VOCA)" },
  { key: "writing", label: "어순 배열" },
  { key: "order", label: "순서 배열" },
  { key: "sentence", label: "문장 배열" },
];

interface SetRow {
  id: string;
  title: string;
  week: number | null;
  created_at: string;
}

interface VocabAssignmentRow {
  vocab_sets: SetRow | null;
}

interface EnrollmentRow {
  profiles: ResultStudent | null;
}

interface VocabAttemptRow extends ResultAttempt {
  vocab_set_id: string;
}

interface CompletionRow {
  profile_id: string;
  set_id: string;
  is_late: boolean | null;
  score: number | null;
  points: number | null;
  max_points: number | null;
}

const SET_TABLE = {
  writing: "writing_sets",
  order: "order_sets",
  sentence: "sentence_sets",
} as const;

const COMPLETION_TABLE = {
  writing: "writing_set_completions",
  order: "order_set_completions",
  sentence: "sentence_set_completions",
} as const;

const SET_ID_COLUMN = {
  writing: "writing_set_id",
  order: "order_set_id",
  sentence: "sentence_set_id",
} as const;

const ROUND_COLUMNS = [
  { roundNo: 1, label: "1차 시험" },
  { roundNo: 2, label: "1차 재시험" },
  { roundNo: 3, label: "2차 시험" },
  { roundNo: 4, label: "2차 재시험" },
];

function formatScore(score: number | null | undefined) {
  return score === null || score === undefined ? "-" : `${Math.round(score * 10) / 10}`;
}

function chipClass(active: boolean) {
  return (
    "rounded-full px-3 py-1.5 text-xs font-semibold " +
    (active
      ? "bg-zinc-800 text-white"
      : "border border-zinc-200 bg-white text-zinc-600 hover:border-zinc-400")
  );
}

// 한 줄(학생 × 시험 세트)에 보여줄 값.
interface ResultLine {
  key: string;
  testLabel: string;
  rounds: (number | null)[];
  finalScore: number | null;
  late: boolean;
}

export default async function Page({
  params,
  searchParams,
}: {
  params: Promise<{ courseId: string }>;
  searchParams: Promise<{ week?: string }>;
}) {
  const { courseId } = await params;
  const { week: weekParam } = await searchParams;

  // 관리자, 담당 강사, 담당 조교만 볼 수 있다(조회 전용).
  try {
    await requireCourseGradeManager(courseId);
  } catch {
    notFound();
  }

  const supabase = createAdminClient();

  const { data: course } = await supabase
    .from("courses")
    .select("id, title, start_date, total_weeks")
    .eq("id", courseId)
    .maybeSingle();
  if (!course) {
    notFound();
  }

  const [vocabAssignments, writingSets, orderSets, sentenceSets, { data: enrollmentRows }] =
    await Promise.all([
      supabase
        .from("vocab_assignments")
        .select("vocab_sets(id, title, week, created_at)")
        .eq("course_id", courseId)
        .returns<VocabAssignmentRow[]>(),
      supabase.from(SET_TABLE.writing).select("id, title, week, created_at").eq("course_id", courseId).returns<SetRow[]>(),
      supabase.from(SET_TABLE.order).select("id, title, week, created_at").eq("course_id", courseId).returns<SetRow[]>(),
      supabase.from(SET_TABLE.sentence).select("id, title, week, created_at").eq("course_id", courseId).returns<SetRow[]>(),
      supabase
        .from("enrollments")
        .select("profiles(id, name, username, school, grade)")
        .eq("course_id", courseId)
        .returns<EnrollmentRow[]>(),
    ]);

  let loadError: string | null =
    vocabAssignments.error?.message ??
    writingSets.error?.message ??
    orderSets.error?.message ??
    sentenceSets.error?.message ??
    null;

  const byCreated = (a: SetRow, b: SetRow) => a.created_at.localeCompare(b.created_at);
  const setsByType: Record<TestType, SetRow[]> = {
    vocab: (vocabAssignments.data ?? [])
      .map((row) => row.vocab_sets)
      .filter((set): set is SetRow => set !== null)
      .sort(byCreated),
    writing: (writingSets.data ?? []).sort(byCreated),
    order: (orderSets.data ?? []).sort(byCreated),
    sentence: (sentenceSets.data ?? []).sort(byCreated),
  };

  const students = (enrollmentRows ?? [])
    .map((row) => row.profiles)
    .filter((profile): profile is ResultStudent => profile !== null)
    .sort((a, b) => a.name.localeCompare(b.name, "ko"));
  const studentIds = students.map((s) => s.id);

  // 주차 선택: 기본은 이번 주, 이번 주 자료가 없으면 자료가 있는 가장 최근 주차.
  const totalWeeks = course.total_weeks as number | null;
  const weekOptions = weeksOf(totalWeeks);
  const hasSetsInWeek = (w: number | null) =>
    TEST_TYPES.some((t) => setsByType[t.key].some((s) => s.week === w));
  const hasUnassigned = hasSetsInWeek(null);

  let week: number | null;
  if (weekParam === "none") {
    week = null;
  } else if (weekParam && weekOptions.includes(Number(weekParam))) {
    week = Number(weekParam);
  } else {
    const thisWeek = totalWeeks ? currentWeek(course.start_date, totalWeeks) : null;
    const withSets = weekOptions.filter(hasSetsInWeek);
    week =
      thisWeek && hasSetsInWeek(thisWeek)
        ? thisWeek
        : (withSets[withSets.length - 1] ?? weekOptions[0] ?? null);
  }

  const weekSets: Record<TestType, SetRow[]> = {
    vocab: setsByType.vocab.filter((s) => s.week === week),
    writing: setsByType.writing.filter((s) => s.week === week),
    order: setsByType.order.filter((s) => s.week === week),
    sentence: setsByType.sentence.filter((s) => s.week === week),
  };

  // 선택한 주차의 모든 시험 결과를 한 번에 가져온다.
  const vocabSetIds = weekSets.vocab.map((s) => s.id);
  const [vocabAttempts, ...completionResults] = students.length === 0
    ? [{ data: [] as VocabAttemptRow[], error: null }, ...(["writing", "order", "sentence"] as const).map(() => ({ data: [] as CompletionRow[], error: null }))]
    : await Promise.all([
        vocabSetIds.length > 0
          ? supabase
              .from("vocab_test_attempts")
              .select("profile_id, vocab_set_id, round_no, status, score, correct_count, total_count, is_late")
              .in("vocab_set_id", vocabSetIds)
              .in("profile_id", studentIds)
              .returns<VocabAttemptRow[]>()
          : Promise.resolve({ data: [] as VocabAttemptRow[], error: null }),
        ...(["writing", "order", "sentence"] as const).map(async (type) => {
          const ids = weekSets[type].map((s) => s.id);
          if (ids.length === 0) return { data: [] as CompletionRow[], error: null };
          const columns =
            type === "writing"
              ? `profile_id, ${SET_ID_COLUMN[type]}, points, max_points`
              : `profile_id, ${SET_ID_COLUMN[type]}, is_late, score`;
          const { data, error } = await supabase
            .from(COMPLETION_TABLE[type])
            .select(columns)
            .in(SET_ID_COLUMN[type], ids)
            .in("profile_id", studentIds)
            .returns<Record<string, unknown>[]>();
          return {
            data: (data ?? []).map((row) => ({
              profile_id: row.profile_id as string,
              set_id: row[SET_ID_COLUMN[type]] as string,
              is_late: (row.is_late as boolean | undefined) ?? null,
              score: (row.score as number | null | undefined) ?? null,
              points: (row.points as number | null | undefined) ?? null,
              max_points: (row.max_points as number | null | undefined) ?? null,
            })) as CompletionRow[],
            error,
          };
        }),
      ]);
  loadError =
    loadError ??
    vocabAttempts.error?.message ??
    completionResults.find((r) => r.error)?.error?.message ??
    null;

  const completionsByType: Record<Exclude<TestType, "vocab">, CompletionRow[]> = {
    writing: completionResults[0].data,
    order: completionResults[1].data,
    sentence: completionResults[2].data,
  };

  // 학생별로 시험 줄을 만든다(주차에 같은 종류 시험이 여러 개면 세트마다 한 줄).
  const linesFor = (student: ResultStudent): ResultLine[] =>
    TEST_TYPES.flatMap(({ key, label }) => {
      const sets = weekSets[key];
      if (sets.length === 0) {
        return [
          {
            key: `${student.id}-${key}`,
            testLabel: label,
            rounds: ROUND_COLUMNS.map(() => null),
            finalScore: null,
            late: false,
          },
        ];
      }
      return sets.map((set): ResultLine => {
        const testLabel = sets.length > 1 ? `${label} · ${set.title}` : label;
        if (key === "vocab") {
          const attempts = (vocabAttempts.data ?? []).filter(
            (a) => a.vocab_set_id === set.id,
          );
          const [row] = buildStudentResults([student], attempts);
          return {
            key: `${student.id}-${set.id}`,
            testLabel,
            rounds: ROUND_COLUMNS.map(({ roundNo }) => {
              const attempt = row.rounds[roundNo];
              return attempt?.status === "completed" ? (attempt.score ?? null) : null;
            }),
            finalScore: row.totalScore,
            late: row.late,
          };
        }
        // 어순/순서/문장 배열은 차수 없이 세트를 끝까지 풀면 점수 1개가 남는다.
        const completion = completionsByType[key].find(
          (c) => c.profile_id === student.id && c.set_id === set.id,
        );
        const percent = !completion
          ? null
          : key === "writing"
            ? completion.max_points
              ? Math.round(((completion.points ?? 0) * 100) / completion.max_points)
              : null
            : completion.score === null
              ? null
              : Math.round(Number(completion.score));
        return {
          key: `${student.id}-${set.id}`,
          testLabel,
          rounds: ROUND_COLUMNS.map((_, index) => (index === 0 ? percent : null)),
          finalScore: percent,
          late: completion?.is_late === true,
        };
      });
    });

  const base = `/mypage/teaching/${courseId}/results`;
  const weekHref = (value: string) => `${base}?week=${value}`;

  return (
    <div className="mx-auto flex w-full max-w-6xl flex-1 flex-col gap-6 px-4 py-6 sm:px-6 sm:py-12">
      <div>
        <Link
          href={`/mypage/teaching/${courseId}`}
          className="text-sm font-semibold text-zinc-500 hover:text-brand-dark"
        >
          ← {course.title}
        </Link>
        <h1 className="mt-3 text-2xl font-bold text-zinc-900 sm:text-3xl">학습 결과</h1>
      </div>

      {loadError && (
        <p className="rounded-lg border border-red-200 bg-red-50 px-4 py-3 text-sm font-medium text-red-600">
          일부 정보를 불러오지 못했습니다: {loadError}
        </p>
      )}

      <div className="flex flex-wrap items-center gap-2">
        {weekOptions.map((w) => (
          <Link key={w} href={weekHref(String(w))} className={chipClass(week === w)}>
            {w}주차
          </Link>
        ))}
        {hasUnassigned && (
          <Link href={weekHref("none")} className={chipClass(week === null)}>
            주차 미지정
          </Link>
        )}
      </div>

      {students.length === 0 ? (
        <p className="rounded-xl border border-zinc-200 bg-white px-4 py-10 text-center text-sm text-zinc-400">
          수강생이 없습니다.
        </p>
      ) : (
        <div className="overflow-x-auto rounded-xl border border-zinc-200 bg-white">
          <table className="w-full min-w-[820px] table-fixed border-collapse text-left text-sm">
            <colgroup>
              <col className="w-[110px]" />
              <col />
              {ROUND_COLUMNS.map((col) => (
                <col key={col.roundNo} className="w-[96px]" />
              ))}
              <col className="w-[110px]" />
            </colgroup>
            <thead className="bg-zinc-50 text-xs font-semibold text-zinc-500">
              <tr>
                <th className="border-b border-r border-zinc-200 px-4 py-3">이름</th>
                <th className="border-b border-r border-zinc-200 px-3 py-3">시험</th>
                {ROUND_COLUMNS.map((col) => (
                  <th key={col.roundNo} className="border-b border-r border-zinc-200 px-3 py-3 text-center">
                    {col.label}
                  </th>
                ))}
                <th className="border-b border-zinc-200 px-3 py-3 text-center">최종 점수</th>
              </tr>
            </thead>
            <tbody>
              {students.map((student) => {
                const lines = linesFor(student);
                return (
                  <Fragment key={student.id}>
                    {lines.map((line, index) => (
                      <tr
                        key={line.key}
                        className={index === lines.length - 1 ? "border-b-2 border-zinc-200" : "border-b border-zinc-100"}
                      >
                        {index === 0 && (
                          <td
                            rowSpan={lines.length}
                            className="border-r border-zinc-200 px-4 py-3 align-middle"
                          >
                            <p className="font-medium text-zinc-900">{student.name}</p>
                          </td>
                        )}
                        <td className="truncate border-r border-zinc-100 px-3 py-2 text-zinc-700">
                          {line.testLabel}
                        </td>
                        {line.rounds.map((score, i) => (
                          <td key={i} className="border-r border-zinc-100 px-3 py-2 text-center text-zinc-700">
                            {formatScore(score)}
                          </td>
                        ))}
                        <td className="px-3 py-2 text-center font-semibold text-zinc-900">
                          {formatScore(line.finalScore)}
                          {line.late && (
                            <span className="ml-1.5 rounded-full bg-amber-100 px-1.5 py-0.5 text-[10px] font-semibold text-amber-700">
                              지각
                            </span>
                          )}
                        </td>
                      </tr>
                    ))}
                  </Fragment>
                );
              })}
            </tbody>
          </table>
        </div>
      )}
    </div>
  );
}
