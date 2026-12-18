-- 시험 제한 시간을 서버에서도 검사한다.
--
-- 지금까지는 제한 시간(timer_seconds)을 앱만 재서, 공개 anon 키로 save_test_answer를 직접
-- 부르면 시간이 지나도 답을 계속 고칠 수 있었다. 이제 회차를 시작한 뒤(그 회차의 첫 문제를
-- 연 시각) 제한 시간 + 여유 시간이 지나면 답을 저장하거나 지울 수 없다.
--  - 시간이 지난 회차도 forfeit_*(제출)는 그대로 된다: 시간 안에 저장한 답까지만 채점되고
--    나머지는 오답 처리된다.
--  - 복습(round_no 6 이상)과 제한 시간이 없는 세트(timer_seconds null)는 검사하지 않는다.
--  - 여유 시간(15초)은 네트워크 지연과 앱·서버 시계 차이를 흡수한다.

create or replace function public.test_answer_time_over(p_kind text, p_attempt_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  c_grace constant integer := 15;
  v_attempts text;
  v_set_col text;
  v_sets text;
  v_set uuid;
  v_round smallint;
  v_profile uuid;
  v_seconds integer;
  v_started timestamptz;
begin
  if p_kind = 'vocab' then
    v_attempts := 'vocab_test_attempts'; v_set_col := 'vocab_set_id'; v_sets := 'vocab_sets';
  elsif p_kind in ('writing', 'order', 'sentence', 'grammar') then
    v_attempts := p_kind || '_attempts'; v_set_col := p_kind || '_set_id'; v_sets := p_kind || '_sets';
  else
    raise exception 'unknown kind';
  end if;

  execute format('select %I, round_no, profile_id from public.%I where id = $1', v_set_col, v_attempts)
    into v_set, v_round, v_profile
    using p_attempt_id;

  -- 찾지 못하면 호출한 쪽의 다른 검사에서 걸러진다.
  if v_set is null or v_round >= 6 then
    return false;
  end if;

  execute format('select timer_seconds from public.%I where id = $1', v_sets)
    into v_seconds
    using v_set;
  if v_seconds is null then
    return false;
  end if;

  -- 회차 시작 = 이 학생이 그 회차에서 가장 먼저 연 문제의 시각 (get_test_timer와 같은 기준).
  execute format(
    'select min(started_at) from public.%I where profile_id = $1 and %I = $2 and round_no = $3',
    v_attempts, v_set_col)
    into v_started
    using v_profile, v_set, v_round;
  if v_started is null then
    return false;
  end if;

  return now() > v_started + make_interval(secs => v_seconds + c_grace);
end;
$$;

revoke all on function public.test_answer_time_over(text, uuid) from public, anon, authenticated;
grant execute on function public.test_answer_time_over(text, uuid) to service_role;

-- save_test_answer: 20261219의 정의에 "시간 초과" 검사만 더했다.
create or replace function public.save_test_answer(
  p_kind text,
  p_attempt_id uuid,
  p_position integer,
  p_answer jsonb
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_position integer := case when p_kind = 'vocab' then p_position else 0 end;
  v_open boolean;
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;

  if p_kind = 'vocab' then
    v_open := exists (
      select 1 from public.vocab_test_attempts a
      join public.vocab_test_questions q on q.attempt_id = a.id
      where a.id = p_attempt_id and a.profile_id = v_uid and a.status = 'in_progress'
        and q.position = v_position and q.selected_index is null);
  elsif p_kind = 'writing' then
    v_open := exists (
      select 1 from public.writing_attempts a
      where a.id = p_attempt_id and a.profile_id = v_uid and a.submitted_at is null);
  elsif p_kind = 'order' then
    v_open := exists (
      select 1 from public.order_attempts a
      where a.id = p_attempt_id and a.profile_id = v_uid and a.answered_at is null);
  elsif p_kind = 'sentence' then
    v_open := exists (
      select 1 from public.sentence_attempts a
      where a.id = p_attempt_id and a.profile_id = v_uid and a.answered_at is null);
  elsif p_kind = 'grammar' then
    v_open := exists (
      select 1 from public.grammar_attempts a
      where a.id = p_attempt_id and a.profile_id = v_uid and a.answered_at is null);
  else
    raise exception 'unknown kind';
  end if;

  if not v_open then
    raise exception 'attempt closed';
  end if;

  if public.test_answer_time_over(p_kind, p_attempt_id) then
    raise exception 'time over';
  end if;

  if p_answer is null or p_answer = 'null'::jsonb then
    delete from public.test_saved_answers
    where profile_id = v_uid and kind = p_kind and attempt_id = p_attempt_id
      and position = v_position;
  else
    insert into public.test_saved_answers (profile_id, kind, attempt_id, position, answer)
    values (v_uid, p_kind, p_attempt_id, v_position, p_answer)
    on conflict (profile_id, kind, attempt_id, position)
    do update set answer = excluded.answer, saved_at = now();
  end if;
end;
$$;

revoke all on function public.save_test_answer(text, uuid, integer, jsonb) from public;
grant execute on function public.save_test_answer(text, uuid, integer, jsonb) to authenticated;
