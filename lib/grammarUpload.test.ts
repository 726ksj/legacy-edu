import { describe, expect, it } from "vitest";
import {
  annotateGrammarRows,
  countGrammarErrors,
  findMissingGrammarHeaders,
  grammarInputFromPreview,
  locateBlank,
  type GrammarRowInput,
} from "./grammarUpload";

const input = (overrides: Partial<GrammarRowInput> = {}): GrammarRowInput => ({
  row: 2,
  sentence: "That is not to say they were untrained.",
  answer: "say",
  distractor: "saying",
  explanation: "to부정사 뒤 동사원형",
  ...overrides,
});

describe("findMissingGrammarHeaders", () => {
  it("해설 열은 없어도 된다", () => {
    expect(findMissingGrammarHeaders(["영어 문장", "정답", "다른 보기"])).toEqual([]);
    expect(findMissingGrammarHeaders(["영어 문장", "정답"])).toEqual(["다른 보기"]);
  });
});

describe("locateBlank", () => {
  it("정답 표현이 단어 단위로 한 번 나오면 그 자리를 빈칸으로 한다", () => {
    expect(locateBlank("That is not to say they were untrained.", "say")).toEqual({
      sentence: "That is not to say they were untrained.",
      start: 15,
      end: 18,
    });
  });

  it("다른 단어 안에 들어간 표현은 세지 않는다", () => {
    expect(locateBlank("They say it is easy.", "it")).toMatchObject({ start: 9, end: 11 });
  });

  it("여러 번 나오면 대괄호 표시를 요구한다", () => {
    const result = locateBlank("I want to go to school.", "to");
    expect("error" in result && result.error).toContain("[대괄호]");
  });

  it("대괄호로 표시한 자리를 쓰고 대괄호는 지운다", () => {
    expect(locateBlank("I want to go [to] school.", "to")).toEqual({
      sentence: "I want to go to school.",
      start: 13,
      end: 15,
    });
  });

  it("대괄호 안 표현이 정답과 다르면 오류", () => {
    const result = locateBlank("I want [to] go.", "go");
    expect("error" in result).toBe(true);
  });
});

describe("annotateGrammarRows", () => {
  it("정상 행은 오류가 없다", () => {
    const [row] = annotateGrammarRows([input()]);
    expect(row.error).toBeUndefined();
    expect(row.sentence.slice(row.blankStart, row.blankEnd)).toBe("say");
  });

  it("필수 칸이 비면 알려 준다", () => {
    const [row] = annotateGrammarRows([input({ answer: "", distractor: " " })]);
    expect(row.error).toBe("정답, 다른 보기이(가) 비어 있습니다.");
  });

  it("정답과 다른 보기가 같으면 오류", () => {
    const [row] = annotateGrammarRows([input({ distractor: "Say" })]);
    expect(row.error).toBe("정답과 다른 보기가 같습니다.");
  });

  it("문장에 정답이 없으면 오류", () => {
    const [row] = annotateGrammarRows([input({ answer: "tell", distractor: "told" })]);
    expect(row.error).toBe("영어 문장 안에 정답 표현이 없습니다.");
  });

  it("같은 문장은 한 번만", () => {
    const rows = annotateGrammarRows([input(), input({ row: 3 })]);
    expect(rows[1].error).toBe("2행과 같은 문장입니다.");
    expect(countGrammarErrors(rows)).toBe(1);
  });
});

describe("grammarInputFromPreview", () => {
  const make = (sentence: string, answer: string) => ({
    row: 2,
    sentence,
    answer,
    distractor: "x",
    explanation: "",
  });

  it("keeps a sentence whose answer appears once as is", () => {
    const [row] = annotateGrammarRows([make("She has lived here.", "has")]);
    expect(grammarInputFromPreview(row).sentence).toBe("She has lived here.");
  });

  it("puts the brackets back when the answer appears more than once", () => {
    const raw = "That is not to [say] they say nothing.";
    const [row] = annotateGrammarRows([make(raw, "say")]);
    expect(row.error).toBeUndefined();
    const back = grammarInputFromPreview(row);
    expect(back.sentence).toBe(raw);
    expect(annotateGrammarRows([back])[0]).toEqual(row);
  });
});
