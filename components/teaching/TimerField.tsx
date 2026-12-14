"use client";

import { MAX_TIMER_SECONDS, parseTimer, TIMER_ERROR } from "@/lib/testTimer";

// 업로드 화면의 시험 타이머: 시험 전체 제한 시간(초). 파일 선택 버튼과 같은 줄에 둔다.
export default function TimerField({
  value,
  onChange,
}: {
  value: string;
  onChange: (next: string) => void;
}) {
  return (
    <div className="flex flex-col gap-1">
      <label className="flex items-center gap-2 text-sm font-medium text-zinc-700">
        시험 타이머
        <input
          type="number"
          inputMode="numeric"
          min={1}
          max={MAX_TIMER_SECONDS}
          value={value}
          onChange={(e) => onChange(e.target.value)}
          placeholder="예: 300"
          className="w-28 rounded-md border border-zinc-300 bg-white px-3 py-1.5 text-sm text-zinc-900 outline-none focus:border-brand"
        />
        <span className="font-normal text-zinc-500">초</span>
      </label>
      {value !== "" && parseTimer(value) === null && (
        <p className="text-xs font-medium text-red-500">{TIMER_ERROR}</p>
      )}
    </div>
  );
}
