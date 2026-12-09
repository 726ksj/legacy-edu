-- 모든 테스트(순서 배열·문장·어순 배열 쓰기·오답노트 복습)에 문제당 10초 제한 시간을 둔다.
-- 시간 안에 답하지 못하면 앱이 아래 값으로 제출하고, 서버는 이를 오답(시간 초과)으로 기록한다.
--   순서 배열·오답노트 복습: 선택 번호 -1
--   문장 배열·어순 배열 쓰기: 빈 배열
-- 단어 테스트(-1)와 문법(null)은 이미 처리돼 있다. 그 밖의 동작은 이전 함수와 같다.

create or replace function public.answer_order_question(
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
  v_a public.order_attempts%rowtype;
  v_done boolean := false;
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;

  select * into v_a
  from public.order_attempts
  where id = p_attempt_id and profile_id = v_uid
  for update;
  if not found then
    raise exception 'attempt not found';
  end if;

  if v_a.answered_at is null then
    -- -1은 제한 시간(10초) 안에 답하지 못한 시간 초과로, 자동 오답이다.
    if p_selected_index is null or p_selected_index < -1
       or p_selected_index >= jsonb_array_length(v_a.options) then
      raise exception 'invalid choice';
    end if;

    update public.order_attempts
    set selected_index = p_selected_index,
        is_correct = (p_selected_index = v_a.correct_index),
        answered_at = now()
    where id = p_attempt_id
    returning * into v_a;

    v_done := public.order_after_answer(v_uid, v_a.order_set_id, v_a.round_no);
  end if;

  return public.order_attempt_payload(p_attempt_id)
    || jsonb_build_object(
         'correct_option', v_a.options ->> v_a.correct_index,
         'round_no', v_a.round_no,
         'round_completed', v_done,
         'set_completed', v_done
       );
end;
$$;

create or replace function public.answer_sentence_question(
  p_attempt_id uuid,
  p_order integer[]
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_a public.sentence_attempts%rowtype;
  v_n integer;
  v_match integer;
  v_done boolean := false;
  -- 빈 배열은 제한 시간(10초) 안에 답하지 못한 시간 초과로, 자동 오답이다.
  v_timed_out boolean := p_order is not null and coalesce(array_length(p_order, 1), 0) = 0;
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;

  select * into v_a
  from public.sentence_attempts
  where id = p_attempt_id and profile_id = v_uid
  for update;
  if not found then
    raise exception 'attempt not found';
  end if;

  if v_a.answered_at is null then
    v_n := array_length(v_a.shown_order, 1);
    if not v_timed_out and (
       p_order is null or coalesce(array_length(p_order, 1), 0) <> v_n
       or (select count(distinct x) from unnest(p_order) x) <> v_n
       or exists (select 1 from unnest(p_order) x where x < 1 or x > v_n)) then
      raise exception 'invalid order';
    end if;

    if v_timed_out then
      v_match := 0;
    else
      select count(*) into v_match
      from generate_series(1, v_n) j
      where v_a.shown_order[p_order[j]] = j;
    end if;

    update public.sentence_attempts
    set selected_order = p_order::smallint[],
        correct_positions = v_match,
        is_correct = (v_match = v_n),
        answered_at = now()
    where id = p_attempt_id
    returning * into v_a;

    v_done := public.sentence_after_answer(v_uid, v_a.sentence_set_id, v_a.round_no);
  end if;

  return public.sentence_attempt_payload(p_attempt_id)
    || jsonb_build_object(
         'round_no', v_a.round_no,
         'round_completed', v_done,
         'set_completed', v_done
       );
end;
$$;

create or replace function public.submit_writing_attempt(
  p_attempt_id uuid,
  p_piece_ids integer[]
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_attempt public.writing_attempts%rowtype;
  v_sentence public.writing_sentences%rowtype;
  v_chunks text[];
  v_piece_texts text[];
  v_arrangement text[];
  v_n integer;
  v_correct boolean;
  v_accuracy numeric;
  v_done boolean := false;
  -- 빈 배열은 제한 시간(10초) 안에 제출하지 못한 시간 초과로, 자동 오답이다.
  v_timed_out boolean := p_piece_ids is not null and coalesce(array_length(p_piece_ids, 1), 0) = 0;
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;

  select * into v_attempt
  from public.writing_attempts
  where id = p_attempt_id and profile_id = v_uid
  for update;
  if not found then
    raise exception 'attempt not found';
  end if;

  select * into v_sentence from public.writing_sentences where id = v_attempt.sentence_id;
  select array(select jsonb_array_elements_text(v_sentence.chunks)) into v_chunks;
  v_n := array_length(v_chunks, 1);

  if v_attempt.submitted_at is not null then
    return jsonb_build_object(
      'is_correct', v_attempt.is_correct,
      'attempt_no', v_attempt.attempt_no,
      'english', v_sentence.english,
      'korean', v_sentence.korean,
      'chunks', v_sentence.chunks,
      'key_phrases', v_sentence.key_phrases,
      'round_no', v_attempt.round_no,
      'round_completed', false,
      'set_completed', false,
      'already_submitted', true
    );
  end if;

  if not v_timed_out and (
     p_piece_ids is null or coalesce(array_length(p_piece_ids, 1), 0) <> v_n
     or (select count(distinct x) from unnest(p_piece_ids) x) <> v_n
     or exists (select 1 from unnest(p_piece_ids) x where x < 1 or x > v_n)) then
    raise exception 'invalid arrangement';
  end if;

  if v_timed_out then
    v_arrangement := '{}'::text[];
    v_correct := false;
    v_accuracy := 0;
  else
    select array_agg(p ->> 'text' order by (p ->> 'id')::int) into v_piece_texts
    from jsonb_array_elements(v_attempt.pieces) p;
    select array_agg(v_piece_texts[x] order by ord) into v_arrangement
    from unnest(p_piece_ids) with ordinality as t(x, ord);

    v_correct := v_arrangement = v_chunks;
    v_accuracy := round(public.writing_lcs_length(v_chunks, v_arrangement)::numeric / v_n, 3);
  end if;

  update public.writing_attempts
  set submitted_ids = to_jsonb(p_piece_ids),
      is_correct = v_correct,
      order_accuracy = v_accuracy,
      is_official = true,
      submitted_at = now()
  where id = p_attempt_id;

  v_done := public.writing_after_answer(v_uid, v_attempt.writing_set_id, v_attempt.round_no);

  return jsonb_build_object(
    'is_correct', v_correct,
    'attempt_no', v_attempt.attempt_no,
    'english', v_sentence.english,
    'korean', v_sentence.korean,
    'chunks', v_sentence.chunks,
    'key_phrases', v_sentence.key_phrases,
    'submitted_chunks', to_jsonb(v_arrangement),
    'order_accuracy', v_accuracy,
    'round_no', v_attempt.round_no,
    'round_completed', v_done,
    'set_completed', v_done
  );
end;
$$;

create or replace function public.answer_wrong_note_question(
  p_session_id uuid,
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
  v_session public.vocab_review_sessions%rowtype;
  v_q public.vocab_review_questions%rowtype;
  v_note public.vocab_wrong_notes%rowtype;
  v_today date := (now() at time zone 'Asia/Seoul')::date;
  v_correct boolean;
  v_streak smallint;
  v_graduated boolean := false;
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
      'graduated', v_q.graduated,
      'streak', v_q.streak_after,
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

  if v_correct then
    v_streak := v_note.streak;
    if v_note.last_correct_date is distinct from v_today then
      v_streak := least(v_note.streak + 1, 2);
    end if;
    v_graduated := v_streak >= 2;
    update public.vocab_wrong_notes
    set streak = v_streak,
        last_correct_date = v_today,
        status = case when v_graduated then 'graduated' else status end,
        graduated_at = case when v_graduated then now() else graduated_at end
    where profile_id = v_uid and word_id = v_q.word_id;
  else
    v_streak := 0;
    update public.vocab_wrong_notes
    set wrong_count = wrong_count + 1,
        last_wrong_at = now(),
        streak = 0,
        last_correct_date = null
    where profile_id = v_uid and word_id = v_q.word_id;
  end if;

  update public.vocab_review_questions
  set selected_index = p_selected_index,
      is_correct = v_correct,
      answered_at = now(),
      graduated = v_graduated,
      streak_after = v_streak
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
    where n.profile_id = v_uid and n.status = 'active'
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
    'graduated', v_graduated,
    'streak', v_streak,
    'finished', v_finished
  );
end;
$$;
