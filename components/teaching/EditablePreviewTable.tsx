"use client";

import { memo, useCallback, type Dispatch, type ReactNode, type SetStateAction } from "react";

// 엑셀 업로드 미리보기 표를 그 자리에서 고칠 수 있게 하는 공용 표.
// 칸을 고치거나 행을 지우고 더하면 onChange(폼의 setState)로 행 목록을 바꾸고, 각 업로드 폼이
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

interface RowProps<K extends string> {
  row: EditableRow<K>;
  error: string | undefined;
  columns: PreviewColumn<K>[];
  // 칸마다 아래에 덧붙일 내용(renderBelow가 있는 폼만).
  below: ReactNode[] | undefined;
  onUpdate: (rowNo: number, key: K, value: string) => void;
  onRemove: (rowNo: number) => void;
}

// 한 행. 단어장은 수천 행이 될 수 있어서, 자기 내용이나 오류가 바뀐 행만 다시 그린다.
function PreviewRowInner<K extends string>({
  row: r,
  error,
  columns,
  below,
  onUpdate,
  onRemove,
}: RowProps<K>) {
  return (
    <tr className={error ? "bg-red-50" : ""}>
      <td className="px-3 py-2 align-top text-zinc-400">{r.row}</td>
      {columns.map((column, columnIndex) => (
        <td key={column.key} className="px-1.5 py-1 align-top">
          {column.multiline ? (
            <textarea
              value={r.values[column.key]}
              onChange={(e) => onUpdate(r.row, column.key, e.target.value)}
              placeholder={column.placeholder}
              rows={3}
              aria-label={`${r.row}행 ${column.label}`}
              className={`${CELL_CLASS} resize-y leading-5`}
            />
          ) : (
            <input
              value={r.values[column.key]}
              onChange={(e) => onUpdate(r.row, column.key, e.target.value)}
              placeholder={column.placeholder}
              aria-label={`${r.row}행 ${column.label}`}
              className={CELL_CLASS}
            />
          )}
          {below?.[columnIndex]}
        </td>
      ))}
      {/* 상태 칸은 짧게 "오류"만 보이고, 이유는 마우스를 올리면 보인다. */}
      <td
        title={error}
        className={
          "whitespace-nowrap px-3 py-2 align-top text-xs font-semibold " +
          (error ? "cursor-help text-red-600" : "text-brand-dark")
        }
      >
        {error ? "오류" : "정상"}
      </td>
      <td className="px-2 py-1.5 align-top">
        <button
          type="button"
          onClick={() => onRemove(r.row)}
          className="whitespace-nowrap rounded px-1.5 py-0.5 text-xs font-semibold text-zinc-400 hover:bg-red-50 hover:text-red-500"
          aria-label={`${r.row}행 삭제`}
        >
          삭제
        </button>
      </td>
    </tr>
  );
}

const PreviewRow = memo(PreviewRowInner) as typeof PreviewRowInner;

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
  // 폼의 setState를 그대로 넘긴다(바뀌지 않는 함수라 행을 다시 그리지 않아도 된다).
  onChange: Dispatch<SetStateAction<EditableRow<K>[] | null>>;
  maxRows: number;
  // 칸 아래에 덧붙여 보여 줄 내용(예: 빈칸 표시, 배열 단위 조각).
  renderBelow?: (index: number, key: K) => ReactNode;
  minWidth?: string;
}) {
  // 행은 엑셀 행 번호로 찾는다(새로 더한 행도 겹치지 않는 번호를 받는다).
  const update = useCallback(
    (rowNo: number, key: K, value: string) =>
      onChange((prev) =>
        prev
          ? prev.map((r) => (r.row === rowNo ? { ...r, values: { ...r.values, [key]: value } } : r))
          : prev,
      ),
    [onChange],
  );
  const remove = useCallback(
    (rowNo: number) => onChange((prev) => (prev ? prev.filter((r) => r.row !== rowNo) : prev)),
    [onChange],
  );
  const add = () => onChange((prev) => (prev ? [...prev, emptyRow(prev, columns)] : prev));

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
              <th className="w-16 px-3 py-2">상태</th>
              <th className="w-14 px-2 py-2" aria-label="행 삭제" />
            </tr>
          </thead>
          <tbody className="divide-y divide-zinc-100">
            {rows.map((r, index) => (
              <PreviewRow
                key={r.row}
                row={r}
                error={errors[index]}
                columns={columns}
                below={renderBelow ? columns.map((c) => renderBelow(index, c.key)) : undefined}
                onUpdate={update}
                onRemove={remove}
              />
            ))}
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
