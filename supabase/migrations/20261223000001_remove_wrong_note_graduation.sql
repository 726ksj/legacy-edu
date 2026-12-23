-- 오답노트의 "졸업"(마스터) 개념을 없앤다.
--
-- 지금까지는 오답노트 풀이에서 서로 다른 이틀에 걸쳐 맞히면 단어가 "졸업"해 목록에서 빠졌다.
-- 이제 졸업은 없다: 한 번 틀린 단어는 오답노트에 그대로 남고(틀린 횟수만 올라간다),
-- 풀이에서 맞혀도 빠지지 않는다.
--   - vocab_wrong_notes: status, graduated_at, streak, last_correct_date, return_count 열 삭제
--   - vocab_review_questions: graduated, streak_after 열 삭제
--   - 아래 함수에서 졸업·연속 정답·복귀 처리를 모두 뺐다(그 밖의 동작은 이전과 같다).
--     list_wrong_notes는 이제 status·streak·return_count·graduated_at을 돌려주지 않는다.

-- 열을 쓰는 함수를 먼저 바꾼다.
CREATE OR REPLACE FUNCTION public.answer_vocab_question(p_attempt_id uuid, p_position integer, p_selected_index integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
  -- 올린다.
  -- 복습(6회 이상)에서 틀린 단어는 오답노트에 쌓지 않는다.
  if p_selected_index <> v_q.correct_index and v_attempt.round_no <= 5 then
    insert into public.vocab_wrong_notes
      (profile_id, word_id, vocab_set_id)
    values
      (v_uid, v_q.word_id, v_attempt.vocab_set_id)
    on conflict (profile_id, word_id) do update
    set wrong_count = public.vocab_wrong_notes.wrong_count + 1,
        last_wrong_at = now();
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
$function$
;

CREATE OR REPLACE FUNCTION public.answer_wrong_note_question(p_session_id uuid, p_position integer, p_selected_index integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_uid uuid := auth.uid();
  v_session public.vocab_review_sessions%rowtype;
  v_q public.vocab_review_questions%rowtype;
  v_note public.vocab_wrong_notes%rowtype;
  v_correct boolean;
  v_finished boolean := false;
  v_correct_count integer;
  v_remaining integer;
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;

  select * into v_session
  from public.vocab_review_sessions
  where id = p_session_id and profile_id = v_uid
  for update;
  if not found then
    raise exception 'session not found';
  end if;

  select * into v_q
  from public.vocab_review_questions
  where session_id = p_session_id and position = p_position
  for update;
  if not found then
    raise exception 'question not found';
  end if;

  if v_q.selected_index is not null then
    return jsonb_build_object(
      'is_correct', v_q.is_correct,
      'correct_index', v_q.correct_index,
      'finished', v_session.status = 'completed'
    );
  end if;

  if v_session.status <> 'in_progress' then
    raise exception 'session already completed';
  end if;
  -- -1은 제한 시간(10초) 안에 답하지 못한 시간 초과로, 자동 오답이다.
  if p_selected_index is null
     or p_selected_index < -1
     or p_selected_index >= jsonb_array_length(v_q.choices) then
    raise exception 'invalid choice';
  end if;

  v_correct := (p_selected_index = v_q.correct_index);

  select * into v_note
  from public.vocab_wrong_notes
  where profile_id = v_uid and word_id = v_q.word_id
  for update;
  if not found then
    raise exception 'wrong note not found';
  end if;

  -- 틀리면 틀린 횟수만 올린다. 맞혀도 오답노트에서 빠지지 않는다.
  if not v_correct then
    update public.vocab_wrong_notes
    set wrong_count = wrong_count + 1,
        last_wrong_at = now()
    where profile_id = v_uid and word_id = v_q.word_id;
  end if;

  update public.vocab_review_questions
  set selected_index = p_selected_index,
      is_correct = v_correct,
      answered_at = now()
  where session_id = p_session_id and position = p_position;

  if not exists (
    select 1 from public.vocab_review_questions
    where session_id = p_session_id and selected_index is null
  ) then
    select count(*) into v_correct_count
    from public.vocab_review_questions
    where session_id = p_session_id and is_correct;

    select count(*) into v_remaining
    from public.vocab_wrong_notes n
    where n.profile_id = v_uid
      and public.is_vocab_set_assigned(n.vocab_set_id);

    update public.vocab_review_sessions
    set status = 'completed',
        completed_at = now(),
        correct_count = v_correct_count,
        remaining_after = v_remaining
    where id = p_session_id;
    v_finished := true;
  end if;

  return jsonb_build_object(
    'is_correct', v_correct,
    'correct_index', v_q.correct_index,
    'finished', v_finished
  );
end;
$function$
;

CREATE OR REPLACE FUNCTION public.get_wrong_note_session(p_session_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_uid uuid := auth.uid();
  v_result jsonb;
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;

  select jsonb_build_object(
    'id', s.id,
    'status', s.status,
    'week', s.week,
    'total_count', s.total_count,
    'correct_count', s.correct_count,
    'remaining_before', s.remaining_before,
    'remaining_after', s.remaining_after,
    'questions', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'position', q.position,
          'word', w.word,
          'choices', q.choices,
          'selected_index', q.selected_index,
          'is_correct', q.is_correct,
          'correct_index', case when q.selected_index is not null then q.correct_index end,
          'example', case when q.selected_index is not null then w.example end,
          'wrong_count', coalesce(n.wrong_count, 0)
        )
        order by q.position
      )
      from public.vocab_review_questions q
      join public.vocab_words w on w.id = q.word_id
      left join public.vocab_wrong_notes n
        on n.profile_id = s.profile_id and n.word_id = q.word_id
      where q.session_id = s.id
    ), '[]'::jsonb)
  ) into v_result
  from public.vocab_review_sessions s
  where s.id = p_session_id and s.profile_id = v_uid;

  if v_result is null then
    raise exception 'session not found';
  end if;
  return v_result;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.list_wrong_notes()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;

  return coalesce((
    select jsonb_agg(
      jsonb_build_object(
        'word_id', n.word_id,
        'word', w.word,
        'meaning', w.meaning,
        'example', w.example,
        'vocab_set_id', n.vocab_set_id,
        'set_title', s.title,
        'week', s.week,
        'wrong_count', n.wrong_count,
        'last_wrong_at', n.last_wrong_at
      )
      order by n.last_wrong_at desc
    )
    from public.vocab_wrong_notes n
    join public.vocab_words w on w.id = n.word_id
    join public.vocab_sets s on s.id = n.vocab_set_id
    where n.profile_id = v_uid
      and public.is_vocab_set_assigned(n.vocab_set_id)
  ), '[]'::jsonb);
end;
$function$
;

CREATE OR REPLACE FUNCTION public.start_wrong_note_session(p_week smallint DEFAULT NULL::smallint)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_uid uuid := auth.uid();
  v_session_id uuid;
  v_word_ids uuid[];
  v_remaining integer;
  v_word_id uuid;
  v_set_id uuid;
  v_position integer;
  v_correct text;
  v_choices text[];
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;

  select id into v_session_id
  from public.vocab_review_sessions
  where profile_id = v_uid and status = 'in_progress'
  order by started_at desc
  limit 1;
  if found then
    return v_session_id;
  end if;

  select count(*) into v_remaining
  from public.vocab_wrong_notes n
  where n.profile_id = v_uid
    and public.is_vocab_set_assigned(n.vocab_set_id);

  select array_agg(word_id order by random()) into v_word_ids
  from (
    select n.word_id
    from public.vocab_wrong_notes n
    join public.vocab_sets s on s.id = n.vocab_set_id
    where n.profile_id = v_uid
      and public.is_vocab_set_assigned(n.vocab_set_id)
      and (p_week is null or s.week = p_week)
    order by n.wrong_count desc, n.last_wrong_at desc
    limit 30
  ) picked;

  if v_word_ids is null or array_length(v_word_ids, 1) is null then
    raise exception 'no wrong notes';
  end if;

  insert into public.vocab_review_sessions
    (profile_id, week, total_count, remaining_before)
  values
    (v_uid, p_week, array_length(v_word_ids, 1), v_remaining)
  returning id into v_session_id;

  v_position := 0;
  foreach v_word_id in array v_word_ids loop
    select btrim(w.meaning), w.vocab_set_id into v_correct, v_set_id
    from public.vocab_words w where w.id = v_word_id;

    select array_agg(c order by random()) into v_choices
    from (
      select v_correct as c
      union all
      (
        select m from (
          select distinct on (key) m, key, pri
          from (
            select btrim(w2.meaning) as m,
                   lower(btrim(w2.meaning)) as key,
                   case when w2.vocab_set_id = v_set_id then 0 else 1 end as pri
            from public.vocab_words w2
            where w2.id <> v_word_id
              and lower(btrim(w2.meaning)) <> lower(v_correct)
              and public.is_vocab_set_assigned(w2.vocab_set_id)
          ) x
          order by key, pri
        ) d
        order by pri, random()
        limit 3
      )
    ) all_choices;

    if array_length(v_choices, 1) < 2 then
      raise exception 'not enough words for choices';
    end if;

    v_position := v_position + 1;
    insert into public.vocab_review_questions
      (session_id, position, word_id, choices, correct_index)
    values
      (v_session_id, v_position, v_word_id, to_jsonb(v_choices),
       array_position(v_choices, v_correct) - 1);
  end loop;

  return v_session_id;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.list_wrong_note_answers()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;

  return coalesce((
    select jsonb_agg(
      jsonb_build_object(
        'word_id', n.word_id,
        'selected_choice',
          case when l.selected_index is not null and l.selected_index >= 0
               then l.choices ->> l.selected_index end,
        'correct_choice', l.choices ->> l.correct_index,
        'timed_out', l.selected_index is null or l.selected_index < 0
      )
    )
    from public.vocab_wrong_notes n
    join lateral (
      select q.choices, q.correct_index, q.selected_index
      from public.vocab_test_questions q
      join public.vocab_test_attempts a on a.id = q.attempt_id
      where a.profile_id = v_uid
        and a.round_no between 1 and 5
        and q.word_id = n.word_id
        and q.answered_at is not null
        and q.is_correct = false
      order by q.answered_at desc
      limit 1
    ) l on true
    where n.profile_id = v_uid
  ), '[]'::jsonb);
end;
$function$
;

drop index if exists public.vocab_wrong_notes_profile_status_idx;
alter table public.vocab_wrong_notes
  drop constraint if exists vocab_wrong_notes_status_check,
  drop constraint if exists vocab_wrong_notes_streak_check,
  drop column if exists status,
  drop column if exists graduated_at,
  drop column if exists streak,
  drop column if exists last_correct_date,
  drop column if exists return_count;
alter table public.vocab_review_questions
  drop column if exists graduated,
  drop column if exists streak_after;
