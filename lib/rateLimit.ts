import "server-only";
import { headers } from "next/headers";
import { createAdminClient } from "@/lib/supabase/admin";

interface RateLimitOptions {
  windowMs: number;
  max: number;
}

// key별 시도 횟수를 세서 한도를 넘으면 거부한다. 호출 시점에 만료된
// 기록도 같이 지워서 별도 정리 배치 없이도 테이블이 계속 늘어나지
// 않는다.
export async function checkRateLimit(
  key: string,
  { windowMs, max }: RateLimitOptions,
): Promise<boolean> {
  const supabase = createAdminClient();
  const since = new Date(Date.now() - windowMs).toISOString();

  await supabase
    .from("rate_limit_attempts")
    .delete()
    .eq("key", key)
    .lt("created_at", since);

  const { count } = await supabase
    .from("rate_limit_attempts")
    .select("id", { count: "exact", head: true })
    .eq("key", key)
    .gte("created_at", since);

  if ((count ?? 0) >= max) {
    return false;
  }

  await supabase.from("rate_limit_attempts").insert({ key });
  return true;
}

// "실패한 시도만" 세는 한도용 도구들 - 로그인처럼 성공한 시도는 횟수에 넣지
// 않고, 실패했을 때만 recordAttempt로 쌓아서 한도를 넘었는지 본다.
// (checkRateLimit은 확인과 동시에 한 번 쓴 것으로 센다.)
export async function countRecentAttempts(
  key: string,
  windowMs: number,
): Promise<number> {
  const supabase = createAdminClient();
  const since = new Date(Date.now() - windowMs).toISOString();

  await supabase
    .from("rate_limit_attempts")
    .delete()
    .eq("key", key)
    .lt("created_at", since);

  const { count } = await supabase
    .from("rate_limit_attempts")
    .select("id", { count: "exact", head: true })
    .eq("key", key)
    .gte("created_at", since);

  return count ?? 0;
}

export async function recordAttempt(key: string): Promise<void> {
  const supabase = createAdminClient();
  await supabase.from("rate_limit_attempts").insert({ key });
}

export async function clearAttempts(key: string): Promise<void> {
  const supabase = createAdminClient();
  await supabase.from("rate_limit_attempts").delete().eq("key", key);
}

export async function getClientIp(): Promise<string> {
  const headerStore = await headers();
  const forwarded = headerStore.get("x-forwarded-for");
  if (forwarded) return forwarded.split(",")[0].trim();
  return headerStore.get("x-real-ip") ?? "unknown";
}
