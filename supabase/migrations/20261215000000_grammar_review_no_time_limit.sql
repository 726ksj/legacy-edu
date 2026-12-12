-- 복습(회차 6 이상)에는 문제당 제한 시간이 없다.
-- 어법 선택은 서버도 문제를 연 지 13초가 지나 들어온 답을 시간 초과(오답)로 보던 것을,
-- 복습 회차에서는 적용하지 않는다. 1차·2차 시험의 동작은 그대로다.

create or replace function public.answer_grammar_question(
  p_attempt_id uuid,
  p_selected_index integer
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_a public.grammar_attempts%rowtype;
  v_done boolean := false;
  v_timed_out boolean;
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;

  select * into v_a
  from public.grammar_attempts
  where id = p_attempt_id and profile_id = v_uid
  for update;
  if not found then
    raise exception 'attempt not found';
  end if;

  if v_a.answered_at is null then
    if p_selected_index is not null
       and (p_selected_index < 0 or p_selected_index >= jsonb_array_length(v_a.options)) then
      raise exception 'invalid choice';
    end if;

    -- 복습 회차(6 이상)에는 제한 시간이 없어, 선택 없이 제출한 경우만 시간 초과다.
    v_timed_out := p_selected_index is null
      or (v_a.round_no < 6 and now() - v_a.started_at > interval '13 seconds');

    update public.grammar_attempts
    set selected_index = p_selected_index,
        is_correct = (not v_timed_out and p_selected_index = v_a.correct_index),
        timed_out = v_timed_out,
        answered_at = now()
    where id = p_attempt_id
    returning * into v_a;

    v_done := public.grammar_after_answer(v_uid, v_a.grammar_set_id, v_a.round_no);
  end if;

  return public.grammar_attempt_payload(p_attempt_id)
    || jsonb_build_object(
         'correct_option', v_a.options ->> v_a.correct_index,
         'round_completed', v_done,
         'set_completed', v_done
       );
end;
$$;
