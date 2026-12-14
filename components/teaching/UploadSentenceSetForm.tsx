"use client";

import { useActionState, useMemo, useRef, useState, useTransition } from "react";
import {
  previewSentenceSet,
  registerSentenceSet,
  type SentencePreviewState,
} from "@/app/(main)/mypage/teaching/[courseId]/sentence/actions";
import { weeksOf } from "@/lib/weeks";
import {
  annotateSentenceRows,
  countSentenceErrors,
  MAX_SENTENCE_QUESTIONS,
  MAX_SENTENCES,
  MIN_SENTENCES,
  type SentencePreviewRow,
  type SentenceRowInput,
} from "@/lib/sentenceUpload";
import EditablePreviewTable, {
  type EditableRow,
  type PreviewColumn,
} from "@/components/teaching/EditablePreviewTable";

import TimerField from "@/components/teaching/TimerField";
import { parseTimer } from "@/lib/testTimer";

const initialState: SentencePreviewState = {};

type Field = "intro" | "lines";

const COLUMNS: PreviewColumn<Field>[] = [
  { key: "intro", label: "첫 문장", multiline: true },
  {
    key: "lines",
    label: `이어지는 문장 (한 줄에 한 문장, ${MIN_SENTENCES}~${MAX_SENTENCES}개)`,
    multiline: true,
  },
];

const toEditRow = (row: SentencePreviewRow): EditableRow<Field> => ({
  row: row.row,
  values: { intro: row.intro, lines: row.sentences.join("\n") },
});

// 빈 줄은 건너뛰고 한 줄을 한 문장으로 본다.
const toInput = (row: EditableRow<Field>): SentenceRowInput => ({
  row: row.row,
  intro: row.values.intro,
  cells: row.values.lines
    .split("\n")
    .map((line) => line.trim())
    .filter(Boolean),
});

const INPUT_CLASS =
  "rounded-md border border-zinc-300 px-3 py-2 text-sm text-zinc-900 outline-none focus:border-brand";

export default function UploadSentenceSetForm({
  courseId,
  defaultWeek = null,
  totalWeeks,
}: {
  courseId: string;
  defaultWeek?: number | null;
  totalWeeks: number;
}) {
  const previewWithCourseId = previewSentenceSet.bind(null, courseId);
  const [state, previewAction, isPreviewing] = useActionState(previewWithCourseId, initialState);
  const [isRegistering, startRegister] = useTransition();
  const formRef = useRef<HTMLFormElement>(null);

  const weekFixed = defaultWeek !== null;
  const [week, setWeek] = useState(defaultWeek ? String(defaultWeek) : "");
  const [title, setTitle] = useState("");
  const [fileName, setFileName] = useState("");
  const [timer, setTimer] = useState("");
  // 파일을 다시 고르면 이전 미리보기는 더 이상 유효하지 않으니 숨긴다.
  const [hidePreview, setHidePreview] = useState(false);
  const [registerError, setRegisterError] = useState<string | null>(null);
  const [registeredCount, setRegisteredCount] = useState<number | null>(null);

  // 미리보기 표에서 고친 행. 새 미리보기를 받으면 그 결과로 다시 채운다.
  const [edits, setEdits] = useState<EditableRow<Field>[] | null>(null);
  const [sourceRows, setSourceRows] = useState(state.rows);
  if (state.rows !== sourceRows) {
    setSourceRows(state.rows);
    setEdits(state.rows ? state.rows.map(toEditRow) : null);
  }

  const rows = hidePreview ? null : edits;
  const annotated = useMemo(() => (rows ? annotateSentenceRows(rows.map(toInput)) : []), [rows]);
  const errorCount = countSentenceErrors(annotated);
  const canRegister =
    rows !== null &&
    rows.length > 0 &&
    errorCount === 0 &&
    Boolean(week) &&
    Boolean(title.trim()) &&
    parseTimer(timer) !== null;

  const register = () => {
    if (!rows) return;
    setRegisterError(null);
    startRegister(async () => {
      const result = await registerSentenceSet(courseId, {
        title,
        week: week ? Number(week) : null,
        timer,
        questions: rows.map(toInput),
      });
      if (result.error) {
        setRegisterError(result.error);
        return;
      }
      setRegisteredCount(result.successCount ?? rows.length);
      setHidePreview(true);
      setTitle("");
      setFileName("");
      formRef.current?.reset();
    });
  };

  return (
    <div className="flex flex-col gap-4">
      <form
        ref={formRef}
        action={(formData) => {
          setHidePreview(false);
          setRegisteredCount(null);
          setRegisterError(null);
          previewAction(formData);
        }}
        className="flex flex-col gap-4 rounded-lg border border-zinc-200 bg-white p-6"
      >
        {/* 주차 화면 안에서는 주차가 정해져 있으니 선택을 숨긴다. */}
        <div className={weekFixed ? "" : "grid gap-4 sm:grid-cols-[8rem_1fr]"}>
          {!weekFixed && (
            <label className="flex flex-col gap-1.5 text-sm font-medium text-zinc-700">
              주차
              <select
                value={week}
                onChange={(e) => setWeek(e.target.value)}
                required
                className={INPUT_CLASS}
              >
                <option value="" disabled>
                  주차 선택
                </option>
                {weeksOf(totalWeeks).map((w) => (
                  <option key={w} value={w}>
                    {w}주차
                  </option>
                ))}
              </select>
            </label>
          )}
          <label className="flex flex-col gap-1.5 text-sm font-medium text-zinc-700">
            문장 배열 세트 제목 (예: 1주차 문장 배열)
            <input
              value={title}
              onChange={(e) => setTitle(e.target.value)}
              required
              className={INPUT_CLASS}
            />
          </label>
        </div>

        {/* 파일 선택과 시험 타이머를 같은 줄에 둔다. */}
        <div className="flex flex-wrap items-end gap-x-10 gap-y-3">
          <div className="flex flex-col gap-1.5 text-sm font-medium text-zinc-700">
            <a
              href="/api/sentence-template"
              className="w-fit text-xs font-semibold text-brand-dark hover:underline"
            >
              엑셀 양식 다운로드
            </a>
            <div className="flex items-center gap-2">
              <label
                htmlFor="sentence-upload-file"
                className="w-fit cursor-pointer rounded-md border border-zinc-300 bg-white px-3 py-1.5 text-sm font-semibold text-zinc-700 hover:border-brand hover:text-brand-dark"
              >
                파일 선택
              </label>
              <span className="max-w-[16rem] truncate text-sm text-zinc-500">
                {fileName || "선택된 파일 없음"}
              </span>
            </div>
            <input
              id="sentence-upload-file"
              name="file"
              type="file"
              accept=".xlsx"
              required
              onChange={(e) => {
                setFileName(e.target.files?.[0]?.name ?? "");
                setHidePreview(true);
                setRegisteredCount(null);
              }}
              className="hidden"
            />
          </div>
          <TimerField value={timer} onChange={setTimer} />
        </div>

        {state.error && !hidePreview && (
          <p className="text-sm font-medium text-red-500">{state.error}</p>
        )}

        <button
          type="submit"
          disabled={isPreviewing}
          className="w-fit rounded-md bg-brand px-4 py-2 text-sm font-semibold text-white hover:bg-brand-dark disabled:opacity-60"
        >
          {isPreviewing ? "확인 중..." : "미리보기"}
        </button>
      </form>

      {registeredCount !== null && (
        <p className="rounded-lg border-2 border-brand/25 bg-brand-light/40 p-4 text-sm font-semibold text-brand-dark">
          문제 {registeredCount}개를 등록했습니다.
        </p>
      )}

      {rows && (
        <div className="flex flex-col gap-3 rounded-lg border border-zinc-200 bg-white p-4">
          <div className="flex flex-wrap items-center justify-between gap-3">
            <p className="text-sm font-semibold text-zinc-900">
              미리보기{" "}
              <span className="font-normal text-zinc-500">
                · {state.fileName} · 문제 {rows.length}개
              </span>
              <span
                className={
                  "ml-2 rounded-md px-2 py-0.5 text-xs font-semibold " +
                  (errorCount > 0 ? "bg-red-100 text-red-600" : "bg-brand-light text-brand-dark")
                }
              >
                {errorCount > 0 ? `오류 ${errorCount}건` : "오류 없음"}
              </span>
            </p>
            <button
              type="button"
              onClick={register}
              disabled={!canRegister || isRegistering}
              className="rounded-md bg-brand px-4 py-2 text-sm font-semibold text-white hover:bg-brand-dark disabled:cursor-not-allowed disabled:bg-brand disabled:opacity-50"
            >
              {isRegistering ? "등록 중..." : `${rows.length}개 문제 등록`}
            </button>
          </div>

          {errorCount === 0 && !canRegister && (
            <p className="text-xs text-zinc-500">
              {rows.length === 0
                ? "등록할 문제가 없습니다. 행을 추가하세요."
                : "주차와 문장 배열 세트 제목, 시험 타이머를 입력하면 등록할 수 있습니다."}
            </p>
          )}
          {registerError && <p className="text-sm font-medium text-red-500">{registerError}</p>}

          <EditablePreviewTable
            columns={COLUMNS}
            rows={rows}
            errors={annotated.map((row) => row.error)}
            onChange={setEdits}
            maxRows={MAX_SENTENCE_QUESTIONS}
            minWidth="880px"
          />
        </div>
      )}
    </div>
  );
}
