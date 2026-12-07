import { describe, expect, it } from "vitest";
import {
  annotateVocabRows,
  countVocabErrors,
  exampleHasWord,
  findMissingHeaders,
  normalizeHeader,
  stripExampleMarks,
} from "./vocabUpload";

describe("findMissingHeaders", () => {
  it("네 열이 모두 있으면 빈 배열", () => {
    expect(findMissingHeaders(["단어", "뜻", "예시 문장", "예시 문장 뜻"])).toEqual([]);
  });
  it("예시 문장 별칭을 인정한다", () => {
    expect(findMissingHeaders(["단어", "뜻", "예문", "예문 뜻"])).toEqual([]);
    expect(findMissingHeaders(["단어", "뜻", "예시문장", "예시문장뜻"])).toEqual([]);
  });
  it("예시 문장 뜻 열이 없으면 누락으로 알려 준다", () => {
    expect(findMissingHeaders(["단어", "뜻", "예시 문장"])).toEqual(["예시 문장 뜻"]);
  });
  it("예시 문장 뜻 열 이름은 예시 문장과 구분된다", () => {
    expect(normalizeHeader("예시 문장 뜻")).toBe("예시 문장 뜻");
    expect(normalizeHeader("예문 뜻")).toBe("예시 문장 뜻");
    expect(normalizeHeader("예문")).toBe("예시 문장");
  });
  it("없는 열 이름을 알려 준다", () => {
    expect(findMissingHeaders(["단어"])).toEqual(["뜻", "예시 문장", "예시 문장 뜻"]);
  });
});

describe("annotateVocabRows", () => {
  it("예시 문장 뜻이 비어 있으면 오류", () => {
    const rows = annotateVocabRows([
      { row: 2, word: "apple", meaning: "가", example: "an apple", exampleMeaning: " " },
    ]);
    expect(rows[0].error).toContain("예시 문장 뜻");
    expect(countVocabErrors(rows)).toBe(1);
  });
  it("정상 행에는 오류가 없다", () => {
    const rows = annotateVocabRows([
      { row: 2, word: "apple", meaning: "사과", example: "I eat an apple.", exampleMeaning: "해석" },
    ]);
    expect(rows[0].error).toBeUndefined();
  });

  it("단어, 뜻, 예시 문장이 비면 오류", () => {
    const rows = annotateVocabRows([
      { row: 2, word: "apple", meaning: "", example: "", exampleMeaning: "해석" },
    ]);
    expect(rows[0].error).toBe("뜻, 예시 문장이(가) 비어 있습니다.");
  });

  it("중복 단어는 두 번째부터 오류(대소문자 무시)", () => {
    const rows = annotateVocabRows([
      { row: 2, word: "Apple", meaning: "사과", example: "An apple.", exampleMeaning: "해석" },
      { row: 3, word: "apple", meaning: "사과", example: "Two apples.", exampleMeaning: "해석" },
    ]);
    expect(rows[0].error).toBeUndefined();
    expect(rows[1].error).toBe("2행과 같은 단어입니다.");
    expect(countVocabErrors(rows)).toBe(1);
  });

  it("앞뒤 공백을 제거한다", () => {
    const rows = annotateVocabRows([
      { row: 2, word: " apple ", meaning: " 사과", example: " An apple. ", exampleMeaning: "해석" },
    ]);
    expect(rows[0]).toMatchObject({
      word: "apple",
      meaning: "사과",
      example: "An apple.",
      exampleMeaning: "해석",
    });
  });
});

describe("예시 문장에 단어가 있어야 한다", () => {
  const annotate = (word: string, example: string) =>
    annotateVocabRows([{ row: 2, word, meaning: "뜻", example, exampleMeaning: "해석" }])[0];

  it("단어가 빠진 예시 문장은 오류", () => {
    expect(annotate("abandon", "He had to give up his plan.").error).toContain(
      "예시 문장에 단어가 없습니다",
    );
  });

  it("[대괄호] 짝이 맞지 않으면 오류", () => {
    expect(annotate("go", "She [went home.").error).toBe("예시 문장의 [대괄호] 짝이 맞지 않습니다.");
    expect(annotate("go", "She ]went[ home.").error).toBe("예시 문장의 [대괄호] 짝이 맞지 않습니다.");
  });

  it.each([
    ["abandon", "He had to abandon his plan."],
    ["Abandon", "ABANDONED cars filled the street."],
    ["study", "She studied hard."],
    ["study", "He studies every day."],
    ["stop", "The bus stopped suddenly."],
    ["big", "This box is bigger."],
    ["make", "They are making a cake."],
    ["happy", "She smiled happily."],
    ["simple", "Put simply, it failed."],
    ["leaf", "The leaves fell."],
    ["run", "He ran fast."],
    ["teach", "She taught us English."],
    ["child", "The children played."],
    ["good", "This is better."],
    ["develop", "The development of the city was quick."],
    ["take off", "The plane took off on time."],
    ["be good at", "She is good at math."],
    ["get rid of", "We got rid of the old sofa."],
    ["look forward to", "I am looking forward to the trip."],
    ["take care of one's health", "He takes care of his health."],
    ["well-known", "She is a well-known singer."],
    ["hypothesis", "Both hypotheses were wrong."],
    ["make up one's/his mind", "She made up her mind."],
    ["in spite/despite of", "We went out in spite of the rain."],
    ["A as well as B", "She speaks English as well as French."],
  ])("%s ← %s", (word, example) => {
    expect(exampleHasWord(word, example)).toBe(true);
  });

  it.each([
    ["abandon", "He gave up."],
    ["take off", "The plane left on time."],
    ["decide", "He made a choice."],
    ["be good at", "She is good."],
    ["in spite/despite of", "We went out in the rain."],
  ])("%s ✗ %s", (word, example) => {
    expect(exampleHasWord(word, example)).toBe(false);
  });

  it("[대괄호]로 표시하면 통과하고, 저장할 때는 대괄호를 지운다", () => {
    expect(exampleHasWord("seek", "They [sought] help.")).toBe(true);
    expect(stripExampleMarks("They [sought] help.")).toBe("They sought help.");
  });
});
