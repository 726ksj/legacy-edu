// 업로드 칸의 언어 확인. 엑셀에서 열을 바꿔 넣는 실수(뜻 칸에 영어, 영어 칸에 한글)를 잡는다.

const HANGUL = /[ㄱ-ㆎ가-힣]/;
const LATIN = /[A-Za-z]/;

export const hasHangul = (text: string): boolean => HANGUL.test(text);
export const hasLatin = (text: string): boolean => LATIN.test(text);

// 한글이 있어야 하는 칸(뜻, 해석) 중 한글이 없는 칸 이름.
export function missingHangul(fields: [label: string, value: string][]): string[] {
  return fields.filter(([, value]) => value && !hasHangul(value)).map(([label]) => label);
}

// 영어가 있어야 하는 칸 중 영어 글자가 없는 칸 이름.
export function missingLatin(fields: [label: string, value: string][]): string[] {
  return fields.filter(([, value]) => value && !hasLatin(value)).map(([label]) => label);
}

// 언어 확인 결과를 한 줄 오류로 만든다. 문제가 없으면 undefined.
export function languageError(
  englishFields: [label: string, value: string][],
  koreanFields: [label: string, value: string][],
): string | undefined {
  const noLatin = missingLatin(englishFields);
  if (noLatin.length > 0) {
    return `${noLatin.join(", ")}에 영어가 없습니다. 열이 바뀌지 않았는지 확인해주세요.`;
  }
  const noHangul = missingHangul(koreanFields);
  if (noHangul.length > 0) {
    return `${noHangul.join(", ")}에 한글이 없습니다. 열이 바뀌지 않았는지 확인해주세요.`;
  }
  return undefined;
}
