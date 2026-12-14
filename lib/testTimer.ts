// 시험 타이머: 강사가 세트를 올릴 때 시험(한 회차) 전체 제한 시간을 초로 정한다.

export const MAX_TIMER_SECONDS = 7200;

export const TIMER_ERROR = `시험 타이머는 1~${MAX_TIMER_SECONDS}초 사이의 숫자로 입력해주세요.`;

// 입력한 글자를 초로 바꾼다. 1~7200 사이의 정수가 아니면 null.
export function parseTimer(input: string | null | undefined): number | null {
  const text = String(input ?? "").trim();
  if (!/^\d+$/.test(text)) return null;
  const seconds = Number(text);
  return seconds >= 1 && seconds <= MAX_TIMER_SECONDS ? seconds : null;
}

// 세트 목록에 보여 줄 전체 제한 시간. 정하지 않은 예전 세트는 제한이 없다.
export function timerLabel(seconds: number | null): string {
  return seconds === null ? "제한 없음" : `${seconds}초`;
}
