-- 계정 삭제 요청.
--
-- 앱 스토어(Apple)는 앱 안에서 계정 삭제를 시작할 수 있어야 한다고 요구한다. 수강·수납 같은
-- 학원 데이터가 걸려 있어 바로 지우지 않고, 학생이 앱에서 요청을 남기면 학원이 확인한 뒤
-- 삭제한다. 요청은 학생당 대기 중인 것 하나만 둘 수 있고, 처리 전에는 학생이 취소할 수 있다.
--   status: pending(대기) | done(삭제 완료) | cancelled(학생이 취소)
-- 학원은 Supabase 대시보드에서 이 표의 pending 행을 보고 처리한 뒤 status를 done으로 바꾼다.

create table public.account_deletion_requests (
  id uuid primary key default gen_random_uuid(),
  profile_id uuid not null references public.profiles(id) on delete cascade,
  status text not null default 'pending' check (status in ('pending', 'done', 'cancelled')),
  requested_at timestamptz not null default now(),
  handled_at timestamptz
);

create unique index account_deletion_requests_one_pending
  on public.account_deletion_requests (profile_id) where status = 'pending';
create index account_deletion_requests_status_idx
  on public.account_deletion_requests (status, requested_at);

-- 정책 없이 RLS만 켠다(아래 함수로만 읽고 쓴다).
alter table public.account_deletion_requests enable row level security;
revoke all on public.account_deletion_requests from anon, authenticated;

-- 삭제를 요청한다. 이미 대기 중인 요청이 있으면 그 요청 시각을 돌려준다.
create or replace function public.request_account_deletion()
returns timestamptz
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_at timestamptz;
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;

  insert into public.account_deletion_requests (profile_id)
  values (v_uid)
  on conflict (profile_id) where status = 'pending' do nothing;

  select requested_at into v_at
  from public.account_deletion_requests
  where profile_id = v_uid and status = 'pending';
  return v_at;
end;
$$;

-- 대기 중인 내 삭제 요청의 요청 시각(없으면 null).
create or replace function public.get_account_deletion_request()
returns timestamptz
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;
  return (
    select requested_at from public.account_deletion_requests
    where profile_id = v_uid and status = 'pending'
  );
end;
$$;

-- 대기 중인 삭제 요청을 취소한다.
create or replace function public.cancel_account_deletion_request()
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;
  update public.account_deletion_requests
  set status = 'cancelled', handled_at = now()
  where profile_id = v_uid and status = 'pending';
end;
$$;

revoke all on function public.request_account_deletion() from public;
revoke all on function public.get_account_deletion_request() from public;
revoke all on function public.cancel_account_deletion_request() from public;
grant execute on function public.request_account_deletion() to authenticated;
grant execute on function public.get_account_deletion_request() to authenticated;
grant execute on function public.cancel_account_deletion_request() to authenticated;
