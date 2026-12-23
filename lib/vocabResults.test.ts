import { describe, expect, it } from "vitest";
import {
  buildStudentResults,
  compositeScore,
  summarizeResults,
  type ResultAttempt,
  type ResultStudent,
} from "./vocabResults";

const student = (id: string, name: string): ResultStudent => ({
  id,
  name,
  username: id,
  school: null,
  grade: null,
});

const attempt = (
  profile_id: string,
  round_no: number,
  score: number | null,
  status: "in_progress" | "completed" = "completed",
): ResultAttempt => ({ profile_id, round_no, status, score, correct_count: 0, total_count: 6 });

describe("compositeScore", () => {
  it("1차·2차 시험 중 높은 점수를 반올림한다", () => {
    expect(compositeScore(33.3, 66.7)).toBe(67);
    expect(compositeScore(90, 70)).toBe(90);
  });
  it("2차 시험이 없으면 null", () => {
    expect(compositeScore(80, null)).toBeNull();
  });
  it("1차 시험을 모두 맞히면 2차 시험 없이 1차 점수", () => {
    expect(compositeScore(100, null, true)).toBe(100);
  });
});

describe("buildStudentResults", () => {
  const students = [student("a", "가"), student("b", "나"), student("c", "다")];
  const rows = buildStudentResults(students, [
    attempt("a", 1, 33.3),
    attempt("a", 2, 50),
    attempt("a", 3, 66.7),
    attempt("b", 1, null, "in_progress"),
  ]);

  it("2차 시험까지 끝낸 학생은 완료와 높은 점수", () => {
    expect(rows[0]).toMatchObject({ status: "completed", firstScore: 33.3, finalScore: 66.7, totalScore: 67 });
  });
  it("1차 시험을 모두 맞힌 학생은 2차 시험 없이 완료", () => {
    const [row] = buildStudentResults(
      [student("a", "가")],
      [{ ...attempt("a", 1, 100), correct_count: 6, total_count: 6 }],
    );
    expect(row).toMatchObject({ status: "completed", finalScore: null, totalScore: 100 });
  });
  it("시도만 있으면 진행 중, 없으면 미응시", () => {
    expect(rows[1].status).toBe("in_progress");
    expect(rows[1].firstScore).toBeNull();
    expect(rows[2].status).toBe("not_started");
  });
  it("지각 응시 기록이 있으면 late", () => {
    const lateRows = buildStudentResults(
      [student("a", "가"), student("b", "나")],
      [{ ...attempt("a", 1, 50), is_late: true }, attempt("b", 1, 50)],
    );
    expect(lateRows.map((r) => r.late)).toEqual([true, false]);
  });
  it("요약", () => {
    expect(summarizeResults(rows)).toEqual({ completed: 1, inProgress: 1, notStarted: 1, averageTotal: 67 });
  });
});
