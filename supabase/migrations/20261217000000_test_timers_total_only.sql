-- 시험 타이머는 "시험 전체" 시간만 쓴다(문제당 방식은 없앤다).
--   - timer_mode 열을 없애고 timer_seconds(시험 한 회차 전체 초)만 남긴다.
--   - timer_seconds가 null인 예전 세트는 "유형별 문제당 시간 × 문제 수"를 전체 시간으로 쓴다
--     (단어 10초, 어순 20초, 순서 40초, 문장 60초, 어법 10초).
--   - 전체 시간은 앱이 재고, 다 되면 회차를 그대로 제출한다. 서버의 어법 선택 문제당 시간 검사도 없앤다.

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
  v_count integer;
  v_started timestamptz;
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;

  if p_kind = 'vocab' then
    select true, timer_seconds into v_found, v_seconds
    from public.vocab_sets where id = p_set_id;
    -- 단어 시험은 단어장에서 최대 30개가 출제된다. 시작한 회차가 있으면 그 문제 수를 쓴다.
    select min(started_at), max(total_count) into v_started, v_count
    from public.vocab_test_attempts
    where profile_id = v_uid and vocab_set_id = p_set_id and round_no = p_round;
    if v_count is null then
      select least(count(*), 30) into v_count from public.vocab_words where vocab_set_id = p_set_id;
    end if;
    v_count := v_count * 10;
  elsif p_kind = 'writing' then
    select true, timer_seconds into v_found, v_seconds
    from public.writing_sets where id = p_set_id;
    select min(started_at) into v_started
    from public.writing_attempts
    where profile_id = v_uid and writing_set_id = p_set_id and round_no = p_round;
    select count(*) * 20 into v_count from public.writing_sentences where writing_set_id = p_set_id;
  elsif p_kind = 'order' then
    select true, timer_seconds into v_found, v_seconds
    from public.order_sets where id = p_set_id;
    select min(started_at) into v_started
    from public.order_attempts
    where profile_id = v_uid and order_set_id = p_set_id and round_no = p_round;
    select count(*) * 40 into v_count from public.order_questions where order_set_id = p_set_id;
  elsif p_kind = 'sentence' then
    select true, timer_seconds into v_found, v_seconds
    from public.sentence_sets where id = p_set_id;
    select min(started_at) into v_started
    from public.sentence_attempts
    where profile_id = v_uid and sentence_set_id = p_set_id and round_no = p_round;
    select count(*) * 60 into v_count from public.sentence_questions where sentence_set_id = p_set_id;
  elsif p_kind = 'grammar' then
    select true, timer_seconds into v_found, v_seconds
    from public.grammar_sets where id = p_set_id;
    select min(started_at) into v_started
    from public.grammar_attempts
    where profile_id = v_uid and grammar_set_id = p_set_id and round_no = p_round;
    select count(*) * 10 into v_count from public.grammar_questions where grammar_set_id = p_set_id;
  else
    raise exception 'unknown kind';
  end if;

  if not coalesce(v_found, false) then
    raise exception 'set not found';
  end if;

  return jsonb_build_object(
    'seconds', coalesce(v_seconds, greatest(v_count, 1)),
    'elapsed_seconds', coalesce(greatest(0, extract(epoch from now() - v_started)), 0)
  );
end;
$$;

revoke all on function public.get_test_timer(text, uuid, smallint) from public;
grant execute on function public.get_test_timer(text, uuid, smallint) to authenticated;

create or replace function public.grammar_attempt_payload(p_attempt_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select jsonb_build_object(
    'attempt_id', a.id,
    'question_id', q.id,
    'order_no', q.order_no,
    'round_no', a.round_no,
    'before', substr(q.sentence, 1, q.blank_start),
    'after', substr(q.sentence, q.blank_end + 1),
    'options', a.options,
    'started_at', a.started_at,
    'answered', a.answered_at is not null,
    'selected_index', a.selected_index,
    'is_correct', a.is_correct,
    'timed_out', a.timed_out,
    'correct_index', case when a.answered_at is not null then a.correct_index end,
    'answer', case when a.answered_at is not null then q.answer end,
    'explanation', case when a.answered_at is not null then q.explanation end
  )
  from public.grammar_attempts a
  join public.grammar_questions q on q.id = a.question_id
  where a.id = p_attempt_id
$$;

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

    -- 선택 없이 제출한 경우만 시간 초과(오답)다.
    update public.grammar_attempts
    set selected_index = p_selected_index,
        is_correct = (p_selected_index is not null and p_selected_index = v_a.correct_index),
        timed_out = (p_selected_index is null),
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

do $$
declare
  t text;
begin
  foreach t in array array['vocab_sets', 'writing_sets', 'order_sets', 'sentence_sets', 'grammar_sets']
  loop
    execute format('alter table public.%I drop constraint if exists %I', t, t || '_timer_check');
    execute format('alter table public.%I drop column if exists timer_mode', t);
    execute format(
      'alter table public.%I add constraint %I check (timer_seconds is null or timer_seconds between 1 and 7200)',
      t, t || '_timer_check');
  end loop;
end;
$$;
