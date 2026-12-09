-- 단어 테스트에 문제당 10초 제한 시간을 둔다. 시간 안에 답하지 못하면 앱이 선택 번호 -1로
-- 제출하고, 서버는 이를 오답(시간 초과)으로 기록한다(오답노트에도 쌓인다).
-- 그 밖의 동작은 이전 answer_vocab_question과 같다.

create or replace function public.answer_vocab_question(
  p_attempt_id uuid,
  p_position integer,
  p_selected_index integer
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_attempt public.vocab_test_attempts%rowtype;
  v_q public.vocab_test_questions%rowtype;
  v_correct_count integer;
  v_finished boolean := false;
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;

  select * into v_attempt
  from public.vocab_test_attempts
  where id = p_attempt_id and profile_id = v_uid
  for update;
  if not found then
    raise exception 'attempt not found';
  end if;

  select * into v_q
  from public.vocab_test_questions
  where attempt_id = p_attempt_id and position = p_position
  for update;
  if not found then
    raise exception 'question not found';
  end if;

  if v_q.selected_index is not null then
    return jsonb_build_object(
      'is_correct', v_q.is_correct,
      'correct_index', v_q.correct_index,
      'finished', v_attempt.status = 'completed'
    );
  end if;

  if v_attempt.status <> 'in_progress' then
    raise exception 'attempt already completed';
  end if;
  -- -1은 제한 시간(10초) 안에 답하지 못한 시간 초과다. 자동으로 오답 처리한다.
  if p_selected_index is null
     or p_selected_index < -1
     or p_selected_index >= jsonb_array_length(v_q.choices) then
    raise exception 'invalid choice';
  end if;

  update public.vocab_test_questions
  set selected_index = p_selected_index,
      is_correct = (p_selected_index = v_q.correct_index),
      answered_at = now()
  where attempt_id = p_attempt_id and position = p_position;

  -- 틀린 단어는 오답노트에 쌓인다: 처음이면 새로 만들고, 이미 있으면 틀린 횟수만
  -- 올린다. 졸업했던 단어를 다시 틀리면 오답노트로 돌아오고(복귀) 졸업 칸은
  -- 0부터 다시 시작한다.
  -- 복습(6회 이상)에서 틀린 단어는 오답노트에 쌓지 않는다.
  if p_selected_index <> v_q.correct_index and v_attempt.round_no <= 5 then
    insert into public.vocab_wrong_notes
      (profile_id, word_id, vocab_set_id)
    values
      (v_uid, v_q.word_id, v_attempt.vocab_set_id)
    on conflict (profile_id, word_id) do update
    set wrong_count = public.vocab_wrong_notes.wrong_count + 1,
        last_wrong_at = now(),
        return_count = public.vocab_wrong_notes.return_count
          + case when public.vocab_wrong_notes.status = 'graduated' then 1 else 0 end,
        status = 'active',
        streak = 0,
        last_correct_date = null,
        graduated_at = null;
  end if;

  if not exists (
    select 1 from public.vocab_test_questions
    where attempt_id = p_attempt_id and selected_index is null
  ) then
    select count(*) into v_correct_count
    from public.vocab_test_questions
    where attempt_id = p_attempt_id and is_correct;

    update public.vocab_test_attempts
    set status = 'completed',
        completed_at = now(),
        correct_count = v_correct_count,
        score = round(v_correct_count * 100.0 / total_count, 1)
    where id = p_attempt_id;

    if v_attempt.round_no = 3 then
      perform public.vocab_record_final_result(p_attempt_id);
    end if;
    v_finished := true;
  end if;

  return jsonb_build_object(
    'is_correct', p_selected_index = v_q.correct_index,
    'correct_index', v_q.correct_index,
    'finished', v_finished
  );
end;
$$;

