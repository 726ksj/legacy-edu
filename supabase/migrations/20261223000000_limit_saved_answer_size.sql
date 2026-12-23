-- save_test_answer: 저장하는 답안의 크기를 제한한다(1000자).
--
-- 지금까지는 답안(jsonb)의 크기 제한이 없어서, 학생이 공개 anon 키로 함수를 직접 불러
-- 문제마다 수 MB짜리 값을 저장할 수 있었다. 정상 답안은 번호 하나(예: 2)이거나 번호 배열
-- (예: [3,1,2,4])이라 1000자를 넘지 않는다. 그 밖의 정의는 20261222000000과 같다.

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

  -- 답안은 번호 하나이거나 번호 배열이라 아주 작다. 큰 값을 계속 저장해 DB를 부풀리지 못하게 막는다.
  if p_answer is not null and length(p_answer::text) > 1000 then
    raise exception 'answer too large';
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
