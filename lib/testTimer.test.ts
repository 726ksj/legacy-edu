import { describe, expect, it } from "vitest";
import { parseTimer, timerLabel } from "./testTimer";

describe("parseTimer", () => {
  it("시험 전체 시간을 초 단위 정수로 읽는다", () => {
    expect(parseTimer("300")).toBe(300);
    expect(parseTimer(" 45 ")).toBe(45);
  });

  it("비었거나 범위를 벗어나면 null", () => {
    for (const text of ["", "0", "-5", "1.5", "7201", "abc"]) {
      expect(parseTimer(text)).toBeNull();
    }
  });
});

describe("timerLabel", () => {
  it("정한 시간을 초로 보여 준다", () => {
    expect(timerLabel(300)).toBe("300초");
  });

  it("정하지 않은 세트는 제한 없음", () => {
    expect(timerLabel(null)).toBe("제한 없음");
  });
});
