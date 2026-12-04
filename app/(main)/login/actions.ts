"use server";

import { redirect } from "next/navigation";
import { cookies, headers } from "next/headers";
import { createClient } from "@/lib/supabase/server";
import { DEVICE_COOKIE_NAME, MAX_DEVICES_PER_USER } from "@/lib/device";
import {
  clearAttempts,
  countRecentAttempts,
  getClientIp,
  recordAttempt,
} from "@/lib/rateLimit";
import { isAdminIpAllowed, isAdminLoginName } from "@/lib/adminAccess";
import { normalizeUsername } from "@/lib/username";

export interface LoginState {
  error?: string;
}

const EMAIL_DOMAIN = "legacyedu.local";

// 로그인 "실패" 횟수 제한(관리자 계정 포함 동일). 아이디별로 막으면 그 아이디를
// 노린 비밀번호 대입이 막히고, IP별로 막으면 여러 아이디를 돌려가며 찍어보는
// 것이 막힌다. 한도를 넘으면 일정 시간 동안 맞는 비밀번호로도 로그인할 수
// 없다(영구 잠금은 아님 - 남이 일부러 잠가버리는 것을 피하려고 시간이 지나면
// 자동으로 풀린다). IP 한도는 학원 와이파이처럼 한 IP를 여럿이 쓰는 경우를
// 감안해 넉넉하다.
const LOGIN_POLICY = {
  user: { max: 5, windowMs: 15 * 60 * 1000, label: "15분" },
  ip: { max: 30, windowMs: 15 * 60 * 1000 },
} as const;

const INVALID_CREDENTIALS_MESSAGE = "아이디 또는 비밀번호가 올바르지 않습니다.";

// redirect 파라미터는 URL 쿼리에서 그대로 들어오는 값이라, 외부 도메인으로
// 보내는 open redirect에 악용되지 않도록 우리 사이트 내부 상대 경로만
// 허용한다.
function safeRedirectPath(path: string): string | null {
  if (!path.startsWith("/") || path.startsWith("//") || path.includes("://")) {
    return null;
  }
  return path;
}

export async function login(
  _prevState: LoginState,
  formData: FormData,
): Promise<LoginState> {
  const username = normalizeUsername(String(formData.get("username") ?? ""));
  const password = String(formData.get("password") ?? "");
  const redirectTo = safeRedirectPath(String(formData.get("redirect") ?? ""));

  if (!username || !password) {
    return { error: "아이디와 비밀번호를 입력해주세요." };
  }

  const isAdmin = isAdminLoginName(username);

  // 관리자 로그인을 허용 IP로 제한해 둔 경우(ADMIN_ALLOWED_IPS), 그 밖의
  // 곳에서는 비밀번호를 확인해 보지도 않고 일반 실패와 똑같은 메시지로
  // 돌려보낸다 - 관리자 계정이 존재하는지, 막힌 것인지 알 수 없게 한다.
  if (isAdmin && !(await isAdminIpAllowed())) {
    return { error: INVALID_CREDENTIALS_MESSAGE };
  }

  const policy = LOGIN_POLICY.user;
  const ip = await getClientIp();
  const userKey = `login-fail:user:${username.slice(0, 64)}`;
  const ipKey = `login-fail:ip:${ip}`;

  const [userFailures, ipFailures] = await Promise.all([
    countRecentAttempts(userKey, policy.windowMs),
    countRecentAttempts(ipKey, LOGIN_POLICY.ip.windowMs),
  ]);

  const lockedMessage = `로그인 시도가 너무 많습니다. ${policy.label} 후 다시 시도해주세요.`;
  if (userFailures >= policy.max || ipFailures >= LOGIN_POLICY.ip.max) {
    return { error: lockedMessage };
  }

  const supabase = await createClient();
  const { data, error } = await supabase.auth.signInWithPassword({
    email: `${username}@${EMAIL_DOMAIN}`,
    password,
  });

  if (error || !data.user) {
    await Promise.all([recordAttempt(userKey), recordAttempt(ipKey)]);

    const remaining = policy.max - (userFailures + 1);
    if (remaining <= 0) return { error: lockedMessage };
    // 존재하지 않는 아이디도 똑같이 세므로 남은 횟수가 계정 존재 여부를
    // 알려주지는 않는다.
    if (remaining <= 2) {
      return {
        error: `${INVALID_CREDENTIALS_MESSAGE} (남은 시도 ${remaining}회)`,
      };
    }
    return { error: INVALID_CREDENTIALS_MESSAGE };
  }

  await clearAttempts(userKey);

  if (!isAdmin) {
    const deviceError = await registerDevice(supabase, data.user.id);
    if (deviceError) {
      await supabase.auth.signOut();
      return { error: deviceError };
    }
  }

  if (isAdmin) {
    redirect("/admin");
  }

  redirect(redirectTo ?? "/");
}

async function registerDevice(
  supabase: Awaited<ReturnType<typeof createClient>>,
  userId: string,
): Promise<string | null> {
  const cookieStore = await cookies();
  const deviceId = cookieStore.get(DEVICE_COOKIE_NAME)?.value;
  if (!deviceId) return null;

  const { data: existing } = await supabase
    .from("user_devices")
    .select("id")
    .eq("user_id", userId)
    .eq("device_id", deviceId)
    .maybeSingle();

  if (existing) {
    await supabase
      .from("user_devices")
      .update({ last_seen_at: new Date().toISOString() })
      .eq("id", existing.id);
    return null;
  }

  const { data: devices } = await supabase
    .from("user_devices")
    .select("id")
    .eq("user_id", userId)
    .order("last_seen_at", { ascending: true });

  const excess = (devices?.length ?? 0) - MAX_DEVICES_PER_USER + 1;
  if (excess > 0) {
    const idsToEvict = devices!.slice(0, excess).map((device) => device.id);
    await supabase.from("user_devices").delete().in("id", idsToEvict);
  }

  const headerStore = await headers();
  const { error } = await supabase.from("user_devices").insert({
    user_id: userId,
    device_id: deviceId,
    user_agent: headerStore.get("user-agent"),
  });

  if (error) {
    return "기기 등록 중 오류가 발생했습니다. 다시 시도해주세요.";
  }

  return null;
}
