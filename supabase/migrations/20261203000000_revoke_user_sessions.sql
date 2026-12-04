-- 비밀번호 찾기로 비밀번호가 바뀌었을 때, 그 계정의 모든 로그인 세션을
-- 끊기 위한 함수. 로그인하지 않은 상태에서 서버(서비스 롤)가 호출하므로
-- 사용자 JWT 없이 user_id만으로 세션을 지운다. auth.sessions 행을 지우면
-- 연결된 refresh token도 함께 지워져, 각 기기는 다음 요청에서 로그아웃된다.
create or replace function public.revoke_user_sessions(p_user_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from auth.sessions where user_id = p_user_id;
end;
$$;

-- 서비스 롤만 호출할 수 있다 (브라우저의 anon/authenticated는 불가).
revoke all on function public.revoke_user_sessions(uuid) from public, anon, authenticated;
grant execute on function public.revoke_user_sessions(uuid) to service_role;
