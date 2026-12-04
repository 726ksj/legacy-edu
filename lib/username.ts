// 로그인 이메일(`아이디@legacyedu.local`)의 앞부분으로 쓰이므로 이메일에서
// 안전한 영문/숫자만 허용한다. 대소문자는 Supabase Auth가 이메일을 소문자로
// 다루기 때문에 소문자로 통일해서 "Abc"와 "abc"가 다른 아이디로 보이지 않게 한다.
export const USERNAME_REQUIREMENT_TEXT = "영문 소문자 + 숫자 조합 6자 이상";

export function normalizeUsername(raw: string): string {
  return raw.trim().toLowerCase();
}

export function isValidUsername(username: string): boolean {
  return /^(?=.*[a-z])(?=.*\d)[a-z0-9]{6,30}$/.test(username);
}
