import { describe, expect, it } from "vitest";
import { annotateVocabRows } from "./vocabUpload";
import { annotateWritingRows } from "./writingUpload";
import { annotateGrammarRows } from "./grammarUpload";
import { hasHangul, hasLatin, languageError } from "./textChecks";

describe("textChecks", () => {
  it("한글·영어 글자를 찾는다", () => {
    expect(hasHangul("~을 포기하다")).toBe(true);
    expect(hasHangul("give up")).toBe(false);
    expect(hasLatin("He left.")).toBe(true);
    expect(hasLatin("그는 떠났다.")).toBe(false);
  });

  it("빈 칸은 언어 확인에서 건너뛴다", () => {
    expect(languageError([["영어 문장", ""]], [["뜻", ""]])).toBeUndefined();
  });
});

describe("열이 바뀐 행을 잡는다", () => {
  it("단어장: 뜻 칸에 영어가 들어가면 오류", () => {
    const [row] = annotateVocabRows([
      { row: 2, word: "abandon", meaning: "give up", example: "He had to abandon it.", exampleMeaning: "해석" },
    ]);
    expect(row.error).toBe("뜻에 한글이 없습니다. 열이 바뀌지 않았는지 확인해주세요.");
  });

  it("단어장: 예시 문장과 뜻이 바뀌면 오류", () => {
    const [row] = annotateVocabRows([
      {
        row: 2,
        word: "abandon",
        meaning: "버리다",
        example: "그는 계획을 포기했다.",
        exampleMeaning: "He had to abandon his plan.",
      },
    ]);
    expect(row.error).toBe("예시 문장에 영어가 없습니다. 열이 바뀌지 않았는지 확인해주세요.");
  });

  it("어순 배열: 영어 문장과 뜻이 바뀌면 오류", () => {
    const [row] = annotateWritingRows([
      { row: 2, english: "나는 학생이다", korean: "I am a student.", chunksText: "" },
    ]);
    expect(row.error).toContain("영어 문장에 영어가 없습니다");
  });

  it("어법 선택: 다른 보기에 한글만 있으면 오류", () => {
    const [row] = annotateGrammarRows([
      { row: 2, sentence: "She has lived here.", answer: "has", distractor: "동사", explanation: "" },
    ]);
    expect(row.error).toContain("다른 보기에 영어가 없습니다");
  });
});
