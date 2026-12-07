// 어법 선택 엑셀 업로드의 헤더/행 검증. ExcelJS와 무관한 순수 함수로 두어
// 서버 액션(미리보기·등록)과 단위 테스트가 같은 규칙을 쓴다.
//
// 한 행이 한 문제다: "영어 문장"에 정답 표현이 들어간 원문을, "정답"에 빈칸이 될 표현을,
// "다른 보기"에 함께 보여 줄 틀린 표현을, "해설"에 풀이 후 보여 줄 설명을 입력한다.
// 빈칸 자리는 문장 안에서 정답 표현을 찾아 정한다. 같은 표현이 문장에 여러 번 나오면
// 빈칸으로 만들 곳을 [대괄호]로 감싸 표시한다(예: That is not to [say] they were untrained.).

import { languageError } from "./textChecks";

export const GRAMMAR_HEADERS = ["영어 문장", "정답", "다른 보기", "해설"] as const;
export const REQUIRED_GRAMMAR_HEADERS = ["영어 문장", "정답", "다른 보기"] as const;
export const MAX_GRAMMAR_QUESTIONS = 30;

export interface GrammarRowInput {
  row: number;
  sentence: string;
  answer: string;
  distractor: string;
  explanation: string;
}

export interface GrammarPreviewRow extends GrammarRowInput {
  // 대괄호를 뺀 원문과 그 안에서 빈칸이 될 자리(0부터, blankEnd는 포함하지 않음).
  blankStart: number;
  blankEnd: number;
  error?: string;
}

const normalize = (text: string) => text.replace(/\s+/g, " ").trim();

const escapeRegExp = (text: string) => text.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");

export function findMissingGrammarHeaders(headers: string[]): string[] {
  const present = new Set(headers.map((h) => h.trim()));
  return REQUIRED_GRAMMAR_HEADERS.filter((header) => !present.has(header));
}

// 문장에서 빈칸 자리를 찾는다. 대괄호 표시가 있으면 그 자리, 없으면 정답 표현이
// 단어 단위로 딱 한 번 나오는 자리.
export function locateBlank(
  rawSentence: string,
  answer: string,
): { sentence: string; start: number; end: number } | { error: string } {
  const bracket = rawSentence.match(/\[([^\]]+)\]/g);
  if (bracket) {
    if (bracket.length > 1) {
      return { error: "[대괄호]는 한 문장에 한 곳만 표시할 수 있습니다." };
    }
    const start = rawSentence.indexOf("[");
    const close = rawSentence.indexOf("]");
    const inner = normalize(rawSentence.slice(start + 1, close));
    if (inner !== answer) {
      return { error: `[대괄호] 안의 표현(${inner})이 정답과 다릅니다.` };
    }
    const sentence = rawSentence.slice(0, start) + inner + rawSentence.slice(close + 1);
    return { sentence, start, end: start + inner.length };
  }

  const pattern = new RegExp(`(?<![A-Za-z0-9'])${escapeRegExp(answer)}(?![A-Za-z0-9'])`, "g");
  const matches = [...rawSentence.matchAll(pattern)];
  if (matches.length === 0) {
    return { error: "영어 문장 안에 정답 표현이 없습니다." };
  }
  if (matches.length > 1) {
    return { error: "정답 표현이 문장에 여러 번 나옵니다. 빈칸으로 만들 곳을 [대괄호]로 감싸주세요." };
  }
  const start = matches[0].index ?? 0;
  return { sentence: rawSentence, start, end: start + answer.length };
}

// 행별 검증과 공백 정리.
//  - 영어 문장, 정답, 다른 보기는 필수(해설은 선택)
//  - 정답과 다른 보기는 달라야 한다
//  - 정답 표현이 문장 안에서 한 자리로 정해져야 한다
//  - 같은 문장은 한 번만
export function annotateGrammarRows(rows: GrammarRowInput[]): GrammarPreviewRow[] {
  const seen = new Map<string, number>();

  return rows.map((input) => {
    const base: GrammarPreviewRow = {
      row: input.row,
      sentence: normalize(input.sentence),
      answer: normalize(input.answer),
      distractor: normalize(input.distractor),
      explanation: normalize(input.explanation),
      blankStart: 0,
      blankEnd: 0,
    };

    const missing = [
      !base.sentence && "영어 문장",
      !base.answer && "정답",
      !base.distractor && "다른 보기",
    ].filter(Boolean);
    if (missing.length > 0) {
      return { ...base, error: `${missing.join(", ")}이(가) 비어 있습니다.` };
    }
    const language = languageError(
      [
        ["영어 문장", base.sentence],
        ["정답", base.answer],
        ["다른 보기", base.distractor],
      ],
      [],
    );
    if (language) {
      return { ...base, error: language };
    }
    if (base.answer.toLowerCase() === base.distractor.toLowerCase()) {
      return { ...base, error: "정답과 다른 보기가 같습니다." };
    }

    const located = locateBlank(base.sentence, base.answer);
    if ("error" in located) {
      return { ...base, error: located.error };
    }
    const row: GrammarPreviewRow = {
      ...base,
      sentence: located.sentence,
      blankStart: located.start,
      blankEnd: located.end,
    };

    const key = row.sentence.toLowerCase();
    const first = seen.get(key);
    if (first !== undefined) {
      row.error = `${first}행과 같은 문장입니다.`;
    } else {
      seen.set(key, input.row);
    }
    return row;
  });
}

export function countGrammarErrors(rows: GrammarPreviewRow[]): number {
  return rows.filter((row) => row.error).length;
}

// 미리보기 행을 다시 고칠 수 있는 입력값으로 되돌린다. 정답 표현이 문장에 여러 번 나와
// [대괄호]로 빈칸 자리를 정했던 행은 그 자리에 대괄호를 다시 씌운다.
export function grammarInputFromPreview(row: GrammarPreviewRow): GrammarRowInput {
  const base: GrammarRowInput = {
    row: row.row,
    sentence: row.sentence,
    answer: row.answer,
    distractor: row.distractor,
    explanation: row.explanation,
  };
  if (row.blankEnd <= row.blankStart) return base;
  const plain = locateBlank(row.sentence, row.answer);
  if (!("error" in plain) && plain.start === row.blankStart) return base;
  return {
    ...base,
    sentence:
      row.sentence.slice(0, row.blankStart) +
      `[${row.sentence.slice(row.blankStart, row.blankEnd)}]` +
      row.sentence.slice(row.blankEnd),
  };
}
