-- profiles는 회원의 신분(role, 강사/조교 여부)과 연락처를 담고 있어서, 로그인한
-- 사용자가 브라우저(공개 anon 키 + 본인 JWT)로 직접 수정할 수 있으면 안 된다.
-- 기존 profiles_update_own 정책은 컬럼 제한이 없어서, 로그인한 학생이 자기
-- role을 'teacher'로 바꾸는 요청을 직접 보낼 수 있었다.
--
-- 앱의 모든 profiles 쓰기(가입, 회원정보 수정, 관리자 수정/삭제)는 서버에서
-- 서비스 롤(createAdminClient)로만 이뤄지므로, 클라이언트 역할(anon,
-- authenticated)의 쓰기 권한과 수정 정책을 전부 걷어내도 앱 동작은 그대로다.
-- 서비스 롤은 RLS와 이 권한 회수의 영향을 받지 않는다.
--
-- 읽기는 서버 컴포넌트가 로그인 사용자 JWT로 본인 행을 조회하는 곳이 있어서
-- authenticated의 SELECT와 profiles_select_own 정책은 그대로 둔다.

drop policy if exists "profiles_update_own" on public.profiles;

revoke insert, update, delete, truncate, references, trigger
  on table public.profiles from anon, authenticated;

-- 비로그인(anon)은 profiles를 읽을 일이 없다 (RLS상 어차피 0행이지만 권한도 회수).
revoke select on table public.profiles from anon;
