import "server-only";
import { getClientIp } from "@/lib/rateLimit";

// 관리자 계정 아이디인지(대소문자 무관). 로그인/아이디 찾기/비밀번호 찾기처럼
// 로그인 전 단계에서 "이 아이디가 관리자인지"를 보고 접근을 따로 다룰 때 쓴다.
export function isAdminLoginName(username: string): boolean {
  const adminUsername = process.env.ADMIN_USERNAME;
  return (
    Boolean(adminUsername) &&
    username.trim().toLowerCase() === adminUsername!.trim().toLowerCase()
  );
}

// 관리자 로그인을 허용할 IP 목록(ADMIN_ALLOWED_IPS, 쉼표로 구분). 값이 없으면
// 제한하지 않는다 - 지정하면 그 IP가 아닌 곳에서는 관리자 아이디/비밀번호를
// 알아도 로그인 시도 자체가 막힌다.
export async function isAdminIpAllowed(): Promise<boolean> {
  const raw = process.env.ADMIN_ALLOWED_IPS;
  if (!raw || !raw.trim()) return true;

  const allowed = raw
    .split(",")
    .map((ip) => ip.trim())
    .filter(Boolean);
  if (allowed.length === 0) return true;

  return allowed.includes(await getClientIp());
}
