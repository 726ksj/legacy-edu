-- 시험 타이머를 세트(업로드)마다 정한다.
--   timer_mode    : 'question' = 문제당 제한 시간, 'total' = 시험(한 회차) 전체 제한 시간
--   timer_seconds : 초. null이면 앱의 유형별 기본값(문제당)을 쓴다. 'total'에는 반드시 있어야 한다.
--   - 기존 세트는 'question' + null이라 지금과 똑같이 동작한다.
--   - 전체 시간은 그 회차의 첫 문제를 연 시각부터 잰다. 시간이 다 되면 앱이 회차를 그대로 제출한다
--     (풀지 않은 문제는 오답).
--   - 복습(회차 6 이상)과 암기 연습에는 적용하지 않는다.

do $$
declare
  t text;
begin
  foreach t in array array['vocab_sets', 'writing_sets', 'order_sets', 'sentence_sets', 'grammar_sets']
  loop
    execute format('alter table public.%I add column if not exists timer_mode text not null default ''question''', t);
    execute format('alter table public.%I add column if not exists timer_seconds integer', t);
    execute format('alter table public.%I drop constraint if exists %I', t, t || '_timer_check');
    execute format(
      'alter table public.%I add constraint %I check (
         timer_mode in (''question'', ''total'')
         and (timer_seconds is null or timer_seconds between 1 and 7200)
         and (timer_mode <> ''total'' or timer_seconds is not null)
       )', t, t || '_timer_check');
  end loop;
end;
$$;

-- ---------------------------------------------------------------------
-- 학생 앱이 시험을 열 때 읽는 타이머 설정. elapsed_seconds는 이 학생이 그 회차를
-- 시작한 뒤 지난 시간(기기 시계와 상관없이 서버 기준)이고, 시작 전이면 0이다.
-- ---------------------------------------------------------------------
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
  v_mode text;
  v_seconds integer;
  v_started timestamptz;
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;

  if p_kind = 'vocab' then
    select timer_mode, timer_seconds into v_mode, v_seconds
    from public.vocab_sets where id = p_set_id;
    select min(started_at) into v_started
    from public.vocab_test_attempts
    where profile_id = v_uid and vocab_set_id = p_set_id and round_no = p_round;
  elsif p_kind = 'writing' then
    select timer_mode, timer_seconds into v_mode, v_seconds
    from public.writing_sets where id = p_set_id;
    select min(started_at) into v_started
    from public.writing_attempts
    where profile_id = v_uid and writing_set_id = p_set_id and round_no = p_round;
  elsif p_kind = 'order' then
    select timer_mode, timer_seconds into v_mode, v_seconds
    from public.order_sets where id = p_set_id;
    select min(started_at) into v_started
    from public.order_attempts
    where profile_id = v_uid and order_set_id = p_set_id and round_no = p_round;
  elsif p_kind = 'sentence' then
    select timer_mode, timer_seconds into v_mode, v_seconds
    from public.sentence_sets where id = p_set_id;
    select min(started_at) into v_started
    from public.sentence_attempts
    where profile_id = v_uid and sentence_set_id = p_set_id and round_no = p_round;
  elsif p_kind = 'grammar' then
    select timer_mode, timer_seconds into v_mode, v_seconds
    from public.grammar_sets where id = p_set_id;
    select min(started_at) into v_started
    from public.grammar_attempts
    where profile_id = v_uid and grammar_set_id = p_set_id and round_no = p_round;
  else
    raise exception 'unknown kind';
  end if;

  if v_mode is null then
    raise exception 'set not found';
  end if;

  return jsonb_build_object(
    'mode', v_mode,
    'seconds', v_seconds,
    'elapsed_seconds', coalesce(greatest(0, extract(epoch from now() - v_started)), 0)
  );
end;
$$;

revoke all on function public.get_test_timer(text, uuid, smallint) from public;
grant execute on function public.get_test_timer(text, uuid, smallint) to authenticated;

-- ---------------------------------------------------------------------
-- 어법 선택은 서버도 시간 초과를 확인하므로, 세트에 정한 시간을 따르게 한다.
-- ---------------------------------------------------------------------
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
    -- 기기 시계와 서버 시계가 달라도 남은 시간을 맞게 보이도록 서버 기준 경과 시간을 준다.
    'elapsed_seconds', extract(epoch from now() - a.started_at),
    'time_limit_seconds',
      coalesce(case when s.timer_mode = 'question' then s.timer_seconds end, 10),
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
  join public.grammar_sets s on s.id = a.grammar_set_id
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
  v_timed_out boolean;
  v_mode text;
  v_seconds integer;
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

    select timer_mode, timer_seconds into v_mode, v_seconds
    from public.grammar_sets where id = v_a.grammar_set_id;

    -- 문제당 시간은 1차·2차 시험에만 적용한다(전송 지연 여유 3초). 전체 시간 세트는
    -- 문제별로는 제한하지 않는다. 선택 없이 제출하면 언제나 시간 초과다.
    v_timed_out := p_selected_index is null
      or (
        v_a.round_no < 6
        and v_mode = 'question'
        and now() - v_a.started_at > make_interval(secs => coalesce(v_seconds, 10) + 3)
      );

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
