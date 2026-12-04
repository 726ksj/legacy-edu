import "server-only";
import * as Sentry from "@sentry/nextjs";
import { createAdminClient } from "@/lib/supabase/admin";

// 이 계정의 모든 기기 로그인 상태를 끊는다. 비밀번호를 바꾼 뒤 예전
// 비밀번호로 로그인돼 있던 기기가 계속 쓰이지 않게 하는 용도다.
// (DB 함수 revoke_user_sessions가 있어야 한다 - supabase/migrations 참고.)
// 비밀번호 변경 자체는 이미 끝난 상태라, 여기서 실패해도 변경을 되돌리지
// 않고 오류만 기록한다.
export async function revokeAllSessions(userId: string): Promise<void> {
  const supabase = createAdminClient();
  const { error } = await supabase.rpc("revoke_user_sessions", {
    p_user_id: userId,
  });
  if (error) {
    Sentry.captureException(new Error(`revoke_user_sessions: ${error.message}`), {
      tags: { area: "revoke-sessions" },
    });
  }
}
