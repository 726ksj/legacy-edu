-- 문제당 시간 방식은 완전히 없앤다. 시험 타이머는 강사가 정한 전체 시간만 쓰고,
-- 시간을 정하지 않은 예전 세트(timer_seconds가 null)는 시간 제한이 없다.
-- get_test_timer의 seconds가 null이면 앱은 타이머를 보여 주지 않는다.

create or replace function public.get_test_timer(
  p_kind text,
  p_set_id uuid,
  p_round smallint
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_found boolean := false;
  v_seconds integer;
  v_started timestamptz;
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;

  if p_kind = 'vocab' then
    select true, timer_seconds into v_found, v_seconds
    from public.vocab_sets where id = p_set_id;
    select min(started_at) into v_started
    from public.vocab_test_attempts
    where profile_id = v_uid and vocab_set_id = p_set_id and round_no = p_round;
  elsif p_kind = 'writing' then
    select true, timer_seconds into v_found, v_seconds
    from public.writing_sets where id = p_set_id;
    select min(started_at) into v_started
    from public.writing_attempts
    where profile_id = v_uid and writing_set_id = p_set_id and round_no = p_round;
  elsif p_kind = 'order' then
    select true, timer_seconds into v_found, v_seconds
    from public.order_sets where id = p_set_id;
    select min(started_at) into v_started
    from public.order_attempts
    where profile_id = v_uid and order_set_id = p_set_id and round_no = p_round;
  elsif p_kind = 'sentence' then
    select true, timer_seconds into v_found, v_seconds
    from public.sentence_sets where id = p_set_id;
    select min(started_at) into v_started
    from public.sentence_attempts
    where profile_id = v_uid and sentence_set_id = p_set_id and round_no = p_round;
  elsif p_kind = 'grammar' then
    select true, timer_seconds into v_found, v_seconds
    from public.grammar_sets where id = p_set_id;
    select min(started_at) into v_started
    from public.grammar_attempts
    where profile_id = v_uid and grammar_set_id = p_set_id and round_no = p_round;
  else
    raise exception 'unknown kind';
  end if;

  if not coalesce(v_found, false) then
    raise exception 'set not found';
  end if;

  return jsonb_build_object(
    'seconds', v_seconds,
    'elapsed_seconds', coalesce(greatest(0, extract(epoch from now() - v_started)), 0)
  );
end;
$$;

revoke all on function public.get_test_timer(text, uuid, smallint) from public;
grant execute on function public.get_test_timer(text, uuid, smallint) to authenticated;
