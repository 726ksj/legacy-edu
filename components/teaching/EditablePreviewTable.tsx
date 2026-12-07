"use client";

import type { ReactNode } from "react";

// 엑셀 업로드 미리보기 표를 그 자리에서 고칠 수 있게 하는 공용 표.
// 칸을 고치거나 행을 지우고 더하면 onChange로 새 행 목록을 넘기고, 각 업로드 폼이
// 같은 검증 함수(lib/*Upload.ts)로 오류를 다시 계산해 errors로 내려준다.
// 등록할 때도 서버가 같은 검증을 한 번 더 하므로 여기서 고친 값이 그대로 믿어지지는 않는다.

export interface PreviewColumn<K extends string> {
  key: K;
  label: string;
  // th에 붙일 너비 클래스(예: "w-32").
  width?: string;
  // 긴 글이면 여러 줄 입력칸을 쓴다.
  multiline?: boolean;
  placeholder?: string;
}

export interface EditableRow<K extends string> {
  // 엑셀 행 번호(오류 문구 "3행과 같은 문장"에 쓰인다). 새로 더한 행은 마지막 번호 다음.
  row: number;
  values: Record<K, string>;
}

const CELL_CLASS =
  "w-full rounded border border-transparent bg-transparent px-1.5 py-1 text-xs text-zinc-900 outline-none hover:border-zinc-200 focus:border-brand focus:bg-white";

export function emptyRow<K extends string>(
  rows: EditableRow<K>[],
  columns: PreviewColumn<K>[],
): EditableRow<K> {
  const next = rows.reduce((max, r) => Math.max(max, r.row), 1) + 1;
  const values = Object.fromEntries(columns.map((c) => [c.key, ""])) as Record<K, string>;
  return { row: next, values };
}

export default function EditablePreviewTable<K extends string>({
  columns,
  rows,
  errors,
  onChange,
  maxRows,
  renderBelow,
  minWidth = "720px",
}: {
  columns: PreviewColumn<K>[];
  rows: EditableRow<K>[];
  // rows와 같은 순서의 행별 오류(없으면 정상).
  errors: (string | undefined)[];
  onChange: (rows: EditableRow<K>[]) => void;
  maxRows: number;
  // 칸 아래에 덧붙여 보여 줄 내용(예: 빈칸 표시, 배열 단위 조각).
  renderBelow?: (index: number, key: K) => ReactNode;
  minWidth?: string;
}) {
  const update = (index: number, key: K, value: string) => {
    onChange(
      rows.map((r, i) => (i === index ? { ...r, values: { ...r.values, [key]: value } } : r)),
    );
  };
  const remove = (index: number) => onChange(rows.filter((_, i) => i !== index));
  const add = () => onChange([...rows, emptyRow(rows, columns)]);

  return (
    <div className="flex flex-col gap-2">
      <div className="max-h-[32rem] overflow-auto rounded-md border border-zinc-200">
        <table className="w-full text-left text-sm" style={{ minWidth }}>
          <thead className="sticky top-0 z-10 bg-zinc-50 text-xs font-semibold text-zinc-500">
            <tr>
              <th className="w-12 px-3 py-2">행</th>
              {columns.map((column) => (
                <th key={column.key} className={`px-3 py-2 ${column.width ?? ""}`}>
                  {column.label}
                </th>
              ))}
              <th className="w-40 px-3 py-2">상태</th>
              <th className="w-14 px-2 py-2" aria-label="행 삭제" />
            </tr>
          </thead>
          <tbody className="divide-y divide-zinc-100">
            {rows.map((r, index) => {
              const error = errors[index];
              return (
                <tr key={r.row} className={error ? "bg-red-50" : ""}>
                  <td className="px-3 py-2 align-top text-zinc-400">{r.row}</td>
                  {columns.map((column) => (
                    <td key={column.key} className="px-1.5 py-1 align-top">
                      {column.multiline ? (
                        <textarea
                          value={r.values[column.key]}
                          onChange={(e) => update(index, column.key, e.target.value)}
                          placeholder={column.placeholder}
                          rows={3}
                          aria-label={`${r.row}행 ${column.label}`}
                          className={`${CELL_CLASS} resize-y leading-5`}
                        />
                      ) : (
                        <input
                          value={r.values[column.key]}
                          onChange={(e) => update(index, column.key, e.target.value)}
                          placeholder={column.placeholder}
                          aria-label={`${r.row}행 ${column.label}`}
                          className={CELL_CLASS}
                        />
                      )}
                      {renderBelow?.(index, column.key)}
                    </td>
                  ))}
                  <td
                    className={
                      "px-3 py-2 align-top text-xs font-semibold " +
                      (error ? "text-red-600" : "text-brand-dark")
                    }
                  >
                    {error ?? "정상"}
                  </td>
                  <td className="px-2 py-1.5 align-top">
                    <button
                      type="button"
                      onClick={() => remove(index)}
                      className="whitespace-nowrap rounded px-1.5 py-0.5 text-xs font-semibold text-zinc-400 hover:bg-red-50 hover:text-red-500"
                      aria-label={`${r.row}행 삭제`}
                    >
                      삭제
                    </button>
                  </td>
                </tr>
              );
            })}
          </tbody>
        </table>
      </div>
      <button
        type="button"
        onClick={add}
        disabled={rows.length >= maxRows}
        className="w-fit rounded-md border border-dashed border-zinc-300 px-3 py-1.5 text-xs font-semibold text-zinc-600 hover:border-brand hover:text-brand-dark disabled:opacity-40"
      >
        + 행 추가 {rows.length >= maxRows ? `(최대 ${maxRows}개)` : ""}
      </button>
    </div>
  );
}
