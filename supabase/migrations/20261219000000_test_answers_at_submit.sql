-- 시험 방식 변경
--   1) 푸는 동안에는 답만 저장하고(고칠 수 있다), 채점은 제출할 때 한 번에 한다. 정답/오답은 제출 뒤
--      결과에서만 보여 준다. 저장한 답은 test_saved_answers에 둔다.
--   2) 제출 = 기존 forfeit 함수(직접 제출·시간 초과·앱 이탈 모두 같다): 저장한 답을 채점하고
--      답이 없는 문제는 오답 처리한다.
--   3) get_round_results: 끝낸 회차의 문제별 내 답과 정답.
--   4) 단어 시험과 복습은 30개 제한 없이 단어장의 모든 단어를 출제한다.

create table public.test_saved_answers (
  profile_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null check (kind in ('vocab', 'writing', 'order', 'sentence', 'grammar')),
  -- 단어는 vocab_test_attempts.id(문제는 position), 나머지는 문제별 {kind}_attempts.id(position 0).
  attempt_id uuid not null,
  position integer not null default 0,
  answer jsonb not null,
  saved_at timestamptz not null default now(),
  primary key (profile_id, kind, attempt_id, position)
);

-- 정책 없이 RLS만 켠다(아래 함수로만 읽고 쓴다).
alter table public.test_saved_answers enable row level security;
revoke all on public.test_saved_answers from anon, authenticated;

-- 답을 저장한다(p_answer가 null이면 지운다). 아직 채점하지 않은 문제에만 저장할 수 있다.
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

-- 저장해 둔 내 답(이어서 풀 때).
create or replace function public.get_saved_answers(p_kind text, p_attempt_ids uuid[])
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'attempt_id', s.attempt_id, 'position', s.position, 'answer', s.answer)), '[]'::jsonb)
  from public.test_saved_answers s
  where s.profile_id = auth.uid() and s.kind = p_kind and s.attempt_id = any(p_attempt_ids)
$$;

revoke all on function public.get_saved_answers(text, uuid[]) from public;
grant execute on function public.get_saved_answers(text, uuid[]) to authenticated;

-- 저장한 답을 기존 채점 함수로 채점한다. 형식이 잘못된 답은 건너뛴다(오답 처리된다).
-- forfeit 함수 안에서만 부른다.
create or replace function public.apply_saved_answers(p_kind text, p_set_id uuid, p_round smallint)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  r record;
begin
  for r in execute format(
    'select s.attempt_id, s.answer from public.test_saved_answers s
     join public.%I a on a.id = s.attempt_id
     where s.profile_id = $1 and s.kind = $2 and a.profile_id = $1
       and a.%I = $3 and a.round_no = $4',
    p_kind || '_attempts', p_kind || '_set_id')
    using v_uid, p_kind, p_set_id, p_round
  loop
    begin
      if p_kind = 'order' then
        perform public.answer_order_question(r.attempt_id, (r.answer #>> '{}')::integer);
      elsif p_kind = 'grammar' then
        perform public.answer_grammar_question(r.attempt_id, (r.answer #>> '{}')::integer);
      elsif p_kind = 'sentence' then
        perform public.answer_sentence_question(r.attempt_id, array(
          select e.v::integer from jsonb_array_elements_text(r.answer)
            with ordinality as e(v, ord) order by e.ord));
      else
        perform public.submit_writing_attempt(r.attempt_id, array(
          select e.v::integer from jsonb_array_elements_text(r.answer)
            with ordinality as e(v, ord) order by e.ord));
      end if;
    exception when others then
      raise warning 'saved answer skipped: %', sqlerrm;
    end;
    delete from public.test_saved_answers
    where profile_id = v_uid and kind = p_kind and attempt_id = r.attempt_id;
  end loop;
end;
$$;

revoke all on function public.apply_saved_answers(text, uuid, smallint) from public, anon, authenticated;

create or replace function public.forfeit_writing_round(p_set_id uuid, p_round smallint)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_q uuid;
  v_done boolean;
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;
  if not exists (
    select 1 from public.writing_sets s
    where s.id = p_set_id and not s.is_hidden and public.is_course_member(s.course_id)
  ) then
    raise exception 'set not available';
  end if;

  -- 같은 회차를 두 번 동시에 제출하지 않게 한다.
  perform pg_advisory_xact_lock(hashtext('writing:' || v_uid::text || ':' || p_set_id::text || ':' || p_round::text));

  if public.writing_round_state(v_uid, p_set_id, p_round) <> 'in_progress' then
    return jsonb_build_object('forfeited', false);
  end if;

  -- 저장한 답을 채점한다. 모두 답했으면 여기서 회차가 끝난다.
  perform public.apply_saved_answers('writing', p_set_id, p_round);
  if public.writing_round_state(v_uid, p_set_id, p_round) <> 'in_progress' then
    return jsonb_build_object('forfeited', true, 'round_completed', true);
  end if;

  for v_q in select public.writing_round_members(v_uid, p_set_id, p_round) loop
    if not exists (
      select 1 from public.writing_attempts a
      where a.profile_id = v_uid and a.sentence_id = v_q and a.round_no = p_round and a.attempt_no = 1
        and a.submitted_at is not null
    ) then
      perform public.start_writing_attempt(v_q, p_round);
      update public.writing_attempts a
      set is_correct = false, submitted_at = now()
      where a.profile_id = v_uid and a.sentence_id = v_q and a.round_no = p_round and a.attempt_no = 1;
    end if;
  end loop;

  v_done := public.writing_after_answer(v_uid, p_set_id, p_round);
  return jsonb_build_object('forfeited', true, 'round_completed', v_done);
end;
$$;

create or replace function public.forfeit_order_round(p_set_id uuid, p_round smallint)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_q uuid;
  v_done boolean;
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;
  if not exists (
    select 1 from public.order_sets s
    where s.id = p_set_id and not s.is_hidden and public.is_course_member(s.course_id)
  ) then
    raise exception 'set not available';
  end if;

  -- 같은 회차를 두 번 동시에 제출하지 않게 한다.
  perform pg_advisory_xact_lock(hashtext('order:' || v_uid::text || ':' || p_set_id::text || ':' || p_round::text));

  if public.order_round_state(v_uid, p_set_id, p_round) <> 'in_progress' then
    return jsonb_build_object('forfeited', false);
  end if;

  -- 저장한 답을 채점한다. 모두 답했으면 여기서 회차가 끝난다.
  perform public.apply_saved_answers('order', p_set_id, p_round);
  if public.order_round_state(v_uid, p_set_id, p_round) <> 'in_progress' then
    return jsonb_build_object('forfeited', true, 'round_completed', true);
  end if;

  for v_q in select public.order_round_members(v_uid, p_set_id, p_round) loop
    if not exists (
      select 1 from public.order_attempts a
      where a.profile_id = v_uid and a.question_id = v_q and a.round_no = p_round
        and a.answered_at is not null
    ) then
      perform public.start_order_attempt(v_q, p_round);
      update public.order_attempts a
      set is_correct = false, answered_at = now()
      where a.profile_id = v_uid and a.question_id = v_q and a.round_no = p_round;
    end if;
  end loop;

  v_done := public.order_after_answer(v_uid, p_set_id, p_round);
  return jsonb_build_object('forfeited', true, 'round_completed', v_done);
end;
$$;

create or replace function public.forfeit_sentence_round(p_set_id uuid, p_round smallint)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_q uuid;
  v_done boolean;
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;
  if not exists (
    select 1 from public.sentence_sets s
    where s.id = p_set_id and not s.is_hidden and public.is_course_member(s.course_id)
  ) then
    raise exception 'set not available';
  end if;

  -- 같은 회차를 두 번 동시에 제출하지 않게 한다.
  perform pg_advisory_xact_lock(hashtext('sentence:' || v_uid::text || ':' || p_set_id::text || ':' || p_round::text));

  if public.sentence_round_state(v_uid, p_set_id, p_round) <> 'in_progress' then
    return jsonb_build_object('forfeited', false);
  end if;

  -- 저장한 답을 채점한다. 모두 답했으면 여기서 회차가 끝난다.
  perform public.apply_saved_answers('sentence', p_set_id, p_round);
  if public.sentence_round_state(v_uid, p_set_id, p_round) <> 'in_progress' then
    return jsonb_build_object('forfeited', true, 'round_completed', true);
  end if;

  for v_q in select public.sentence_round_members(v_uid, p_set_id, p_round) loop
    if not exists (
      select 1 from public.sentence_attempts a
      where a.profile_id = v_uid and a.question_id = v_q and a.round_no = p_round
        and a.answered_at is not null
    ) then
      perform public.start_sentence_attempt(v_q, p_round);
      update public.sentence_attempts a
      set is_correct = false, answered_at = now()
      where a.profile_id = v_uid and a.question_id = v_q and a.round_no = p_round;
    end if;
  end loop;

  v_done := public.sentence_after_answer(v_uid, p_set_id, p_round);
  return jsonb_build_object('forfeited', true, 'round_completed', v_done);
end;
$$;

create or replace function public.forfeit_grammar_round(p_set_id uuid, p_round smallint)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_q uuid;
  v_done boolean;
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;
  if not exists (
    select 1 from public.grammar_sets s
    where s.id = p_set_id and not s.is_hidden and public.is_course_member(s.course_id)
  ) then
    raise exception 'set not available';
  end if;

  -- 같은 회차를 두 번 동시에 제출하지 않게 한다.
  perform pg_advisory_xact_lock(hashtext('grammar:' || v_uid::text || ':' || p_set_id::text || ':' || p_round::text));

  if public.grammar_round_state(v_uid, p_set_id, p_round) <> 'in_progress' then
    return jsonb_build_object('forfeited', false);
  end if;

  -- 저장한 답을 채점한다. 모두 답했으면 여기서 회차가 끝난다.
  perform public.apply_saved_answers('grammar', p_set_id, p_round);
  if public.grammar_round_state(v_uid, p_set_id, p_round) <> 'in_progress' then
    return jsonb_build_object('forfeited', true, 'round_completed', true);
  end if;

  for v_q in select public.grammar_round_members(v_uid, p_set_id, p_round) loop
    if not exists (
      select 1 from public.grammar_attempts a
      where a.profile_id = v_uid and a.question_id = v_q and a.round_no = p_round
        and a.answered_at is not null
    ) then
      perform public.start_grammar_attempt(v_q, p_round);
      update public.grammar_attempts a
      set is_correct = false, answered_at = now()
      where a.profile_id = v_uid and a.question_id = v_q and a.round_no = p_round;
    end if;
  end loop;

  v_done := public.grammar_after_answer(v_uid, p_set_id, p_round);
  return jsonb_build_object('forfeited', true, 'round_completed', v_done);
end;
$$;

-- 단어 시험 제출: 저장한 답을 채점하고, 답이 없는 문제는 선택 번호 -1(오답, 오답노트에도 쌓인다).
create or replace function public.forfeit_vocab_attempt(p_attempt_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_attempt public.vocab_test_attempts%rowtype;
  r record;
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

  if v_attempt.status <> 'in_progress' then
    return jsonb_build_object('forfeited', false);
  end if;

  for r in
    select q.position, s.answer
    from public.vocab_test_questions q
    left join public.test_saved_answers s
      on s.profile_id = v_uid and s.kind = 'vocab' and s.attempt_id = q.attempt_id
        and s.position = q.position
    where q.attempt_id = p_attempt_id and q.selected_index is null
    order by q.position
  loop
    begin
      perform public.answer_vocab_question(
        p_attempt_id, r.position, coalesce((r.answer #>> '{}')::integer, -1));
    exception when invalid_text_representation or raise_exception then
      perform public.answer_vocab_question(p_attempt_id, r.position, -1);
    end;
  end loop;

  delete from public.test_saved_answers
  where profile_id = v_uid and kind = 'vocab' and attempt_id = p_attempt_id;

  return jsonb_build_object('forfeited', true);
end;
$$;

-- 끝낸 회차의 문제별 결과(내 답·정답). 회차가 끝나기 전에는 주지 않는다.
create or replace function public.get_round_results(p_kind text, p_set_id uuid, p_round smallint)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_sum jsonb;
  v_result jsonb;
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;
  if p_kind not in ('writing', 'order', 'sentence', 'grammar') then
    raise exception 'unknown kind';
  end if;

  execute format('select public.%I($1, $2, $3)', p_kind || '_round_summary')
    into v_sum using v_uid, p_set_id, p_round;
  if not coalesce((v_sum ->> 'completed')::boolean, false) then
    raise exception 'round not finished';
  end if;

  if p_kind = 'writing' then
    select coalesce(jsonb_agg(jsonb_build_object(
      'attempt_id', w.id,
      'question_id', q.id,
      'order_no', q.order_no,
      'is_correct', w.is_correct,
      'korean', q.korean,
      'english', q.english,
      'chunks', q.chunks,
      'submitted_chunks', coalesce((
        select jsonb_agg(m.p ->> 'text' order by sid.ord)
        from jsonb_array_elements(
          case when jsonb_typeof(w.submitted_ids) = 'array' then w.submitted_ids else '[]'::jsonb end
        ) with ordinality as sid(id, ord)
        join lateral (
          select pc.value as p
          from jsonb_array_elements(w.pieces) pc
          where (pc.value ->> 'id')::int = (sid.id #>> '{}')::int
        ) m on true
      ), '[]'::jsonb)
    ) order by q.order_no), '[]'::jsonb)
    into v_result
    from public.writing_attempts w
    join public.writing_sentences q on q.id = w.sentence_id
    where w.profile_id = v_uid and w.writing_set_id = p_set_id and w.round_no = p_round
      and w.submitted_at is not null;
  else
    execute format(
      'select coalesce(jsonb_agg(public.%I(a.id)), ''[]''::jsonb)
       from public.%I a
       where a.profile_id = $1 and a.%I = $2 and a.round_no = $3 and a.answered_at is not null',
      p_kind || '_attempt_payload', p_kind || '_attempts', p_kind || '_set_id')
      into v_result using v_uid, p_set_id, p_round;
  end if;

  return v_result;
end;
$$;

revoke all on function public.get_round_results(text, uuid, smallint) from public;
grant execute on function public.get_round_results(text, uuid, smallint) to authenticated;

-- 이 아래: 단어 시험·복습의 30개 제한을 없앤 것 말고는 기존 함수와 같다.

create or replace function public.start_vocab_attempt(p_vocab_set_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_attempt_id uuid;
  v_round smallint;
  v_word_ids uuid[];
  v_pool uuid[];
  v_source_round smallint;
  v_pool_round smallint;
  v_late boolean;
  v_word_id uuid;
  v_position integer;
  v_correct text;
  v_choices text[];
  v_correct_index integer;
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;
  if not public.is_vocab_set_assigned(p_vocab_set_id) then
    raise exception 'vocab set % is not assigned to current user', p_vocab_set_id;
  end if;

  -- 진행 중인 응시가 있으면 새로 만들지 않고 이어서 푼다(같은 문항/보기).
  select id into v_attempt_id
  from public.vocab_test_attempts
  where profile_id = v_uid and vocab_set_id = p_vocab_set_id
    and status = 'in_progress';
  if found then
    return v_attempt_id;
  end if;

  if (
    select count(distinct lower(btrim(meaning)))
    from public.vocab_words where vocab_set_id = p_vocab_set_id
  ) < 4 then
    raise exception 'vocab set needs at least 4 distinct meanings';
  end if;

  v_round := public.vocab_next_round(v_uid, p_vocab_set_id);
  if v_round is null then
    raise exception 'no further round';
  end if;

  -- 재시험 회차(2·4·5)는 직전 회차의 틀린 단어만 출제한다:
  --   2(1차 재시험) = 1차 시험 오답, 4(2차 재시험) = 2차 시험 오답,
  --   5(3차 재시험) = 1차 시험과 2차 시험에서 모두 틀린 단어
  v_source_round := case v_round when 2 then 1 when 4 then 3 else null end;

  if v_round = 5 then
    select array_agg(word_id) into v_word_ids
    from (
      select q.word_id
      from public.vocab_test_questions q
      join public.vocab_test_attempts a on a.id = q.attempt_id
      where a.profile_id = v_uid and a.vocab_set_id = p_vocab_set_id
        and a.round_no in (1, 3) and a.status = 'completed'
        and q.is_correct = false
      group by q.word_id
      having count(distinct a.round_no) = 2
      order by random()
    ) t;
  elsif v_source_round is not null then
    select array_agg(word_id) into v_word_ids
    from (
      select q.word_id
      from public.vocab_test_questions q
      join public.vocab_test_attempts a on a.id = q.attempt_id
      where a.profile_id = v_uid and a.vocab_set_id = p_vocab_set_id
        and a.round_no = v_source_round and q.is_correct = false
      order by random()
    ) t;
  else
    -- 1·3회: 단어장에서 모든 단어(순서는 무작위)
    select array_agg(id) into v_word_ids
    from (
      select id from public.vocab_words
      where vocab_set_id = p_vocab_set_id
      order by random()
    ) t;
  end if;

  if v_word_ids is null or array_length(v_word_ids, 1) is null then
    raise exception 'no words to test';
  end if;

  -- 오답 보기를 가져올 단어 범위. 1·3회는 그 회차의 단어, 재시험은 원래
  -- 전체 단어에서 가져온다(2회 = 1회의 단어, 4·5회 = 3회의 단어). 틀린
  -- 단어가 4개 미만이어도 보기가 모자라지 않게 하기 위해서다.
  v_pool_round := case v_round when 2 then 1 when 4 then 3 else null end;

  if v_round = 5 then
    -- 3차 재시험: 1차·2차 시험에 나온 단어 전체에서 보기를 만든다.
    select array_agg(q.word_id) into v_pool
    from public.vocab_test_questions q
    join public.vocab_test_attempts a on a.id = q.attempt_id
    where a.profile_id = v_uid and a.vocab_set_id = p_vocab_set_id
      and a.round_no in (1, 3);
  elsif v_pool_round is not null then
    select array_agg(q.word_id) into v_pool
    from public.vocab_test_questions q
    join public.vocab_test_attempts a on a.id = q.attempt_id
    where a.profile_id = v_uid and a.vocab_set_id = p_vocab_set_id
      and a.round_no = v_pool_round;
  else
    v_pool := v_word_ids;
  end if;

  -- 지각 응시 여부는 첫 시험을 시작한 시점으로 정해 같은 단어장의 이후 응시에
  -- 그대로 이어진다.
  v_late := coalesce(
    (select a.is_late from public.vocab_test_attempts a
     where a.profile_id = v_uid and a.vocab_set_id = p_vocab_set_id and a.round_no = 1),
    public.vocab_set_is_late(p_vocab_set_id)
  );

  insert into public.vocab_test_attempts
    (profile_id, vocab_set_id, round_no, total_count, is_late)
  values
    (v_uid, p_vocab_set_id, v_round, array_length(v_word_ids, 1), v_late)
  returning id into v_attempt_id;

  v_position := 0;
  foreach v_word_id in array v_word_ids loop
    select btrim(meaning) into v_correct
    from public.vocab_words where id = v_word_id;

    -- 오답 보기: 위 단어 범위(v_pool)의 다른 단어들의 뜻 중 서로 다르고
    -- 정답과도 다른 것 3개를 우선 쓰고, 범위 안에서 모자라면 같은
    -- 단어장의 나머지 단어에서 채운다. 정답과 섞어 순서를 무작위로 만든다.
    select array_agg(c order by random()) into v_choices
    from (
      select v_correct as c
      union all
      (
        select m from (
          select distinct on (key) m, key, in_pool
          from (
            select btrim(meaning) as m,
                   lower(btrim(meaning)) as key,
                   (id = any(v_pool)) as in_pool
            from public.vocab_words
            where vocab_set_id = p_vocab_set_id and id <> v_word_id
              and lower(btrim(meaning)) <> lower(v_correct)
          ) x
          order by key, in_pool desc
        ) d
        order by in_pool desc, random()
        limit 3
      )
    ) all_choices;

    v_correct_index := array_position(v_choices, v_correct) - 1;
    v_position := v_position + 1;

    insert into public.vocab_test_questions
      (attempt_id, position, word_id, choices, correct_index)
    values
      (v_attempt_id, v_position, v_word_id, to_jsonb(v_choices), v_correct_index);
  end loop;

  return v_attempt_id;
end;
$$;

create or replace function public.start_vocab_review(p_vocab_set_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_attempt_id uuid;
  v_round smallint;
  v_word_ids uuid[];
  v_pool uuid[];
  v_source_round smallint;
  v_pool_round smallint;
  v_late boolean;
  v_word_id uuid;
  v_position integer;
  v_correct text;
  v_choices text[];
  v_correct_index integer;
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;
  if not public.is_vocab_set_assigned(p_vocab_set_id) then
    raise exception 'vocab set % is not assigned to current user', p_vocab_set_id;
  end if;

  -- 풀던 복습이 있으면 새로 만들지 않고 이어서 푼다(같은 문항/보기).
  select id into v_attempt_id
  from public.vocab_test_attempts
  where profile_id = v_uid and vocab_set_id = p_vocab_set_id
    and status = 'in_progress';
  if found then
    return v_attempt_id;
  end if;

  if (
    select count(distinct lower(btrim(meaning)))
    from public.vocab_words where vocab_set_id = p_vocab_set_id
  ) < 4 then
    raise exception 'vocab set needs at least 4 distinct meanings';
  end if;

  -- 시험(1차 시험, 필요하면 2차 시험)을 끝낸 뒤에만 복습을 시작할 수 있다.
  if not public.vocab_set_done(v_uid, p_vocab_set_id) then
    raise exception 'tests not finished';
  end if;

  select greatest(5, coalesce(max(round_no), 5)) + 1 into v_round
  from public.vocab_test_attempts
  where profile_id = v_uid and vocab_set_id = p_vocab_set_id;

  -- 재시험 회차(2·4·5)는 직전 회차의 틀린 단어만 출제한다:
  --   2(1차 재시험) = 1차 시험 오답, 4(2차 재시험) = 2차 시험 오답,
  --   5(3차 재시험) = 1차 시험과 2차 시험에서 모두 틀린 단어
  v_source_round := case v_round when 2 then 1 when 4 then 3 else null end;

  if v_round = 5 then
    select array_agg(word_id) into v_word_ids
    from (
      select q.word_id
      from public.vocab_test_questions q
      join public.vocab_test_attempts a on a.id = q.attempt_id
      where a.profile_id = v_uid and a.vocab_set_id = p_vocab_set_id
        and a.round_no in (1, 3) and a.status = 'completed'
        and q.is_correct = false
      group by q.word_id
      having count(distinct a.round_no) = 2
      order by random()
    ) t;
  elsif v_source_round is not null then
    select array_agg(word_id) into v_word_ids
    from (
      select q.word_id
      from public.vocab_test_questions q
      join public.vocab_test_attempts a on a.id = q.attempt_id
      where a.profile_id = v_uid and a.vocab_set_id = p_vocab_set_id
        and a.round_no = v_source_round and q.is_correct = false
      order by random()
    ) t;
  else
    -- 1·3회: 단어장에서 모든 단어(순서는 무작위)
    select array_agg(id) into v_word_ids
    from (
      select id from public.vocab_words
      where vocab_set_id = p_vocab_set_id
      order by random()
    ) t;
  end if;

  if v_word_ids is null or array_length(v_word_ids, 1) is null then
    raise exception 'no words to test';
  end if;

  -- 오답 보기를 가져올 단어 범위. 1·3회는 그 회차의 단어, 재시험은 원래
  -- 전체 단어에서 가져온다(2회 = 1회의 단어, 4·5회 = 3회의 단어). 틀린
  -- 단어가 4개 미만이어도 보기가 모자라지 않게 하기 위해서다.
  v_pool_round := case v_round when 2 then 1 when 4 then 3 else null end;

  if v_round = 5 then
    -- 3차 재시험: 1차·2차 시험에 나온 단어 전체에서 보기를 만든다.
    select array_agg(q.word_id) into v_pool
    from public.vocab_test_questions q
    join public.vocab_test_attempts a on a.id = q.attempt_id
    where a.profile_id = v_uid and a.vocab_set_id = p_vocab_set_id
      and a.round_no in (1, 3);
  elsif v_pool_round is not null then
    select array_agg(q.word_id) into v_pool
    from public.vocab_test_questions q
    join public.vocab_test_attempts a on a.id = q.attempt_id
    where a.profile_id = v_uid and a.vocab_set_id = p_vocab_set_id
      and a.round_no = v_pool_round;
  else
    v_pool := v_word_ids;
  end if;

  -- 지각 응시 여부는 첫 시험을 시작한 시점으로 정해 같은 단어장의 이후 응시에
  -- 그대로 이어진다.
  -- 복습은 지각으로 표시하지 않는다.
  v_late := false;

  insert into public.vocab_test_attempts
    (profile_id, vocab_set_id, round_no, total_count, is_late)
  values
    (v_uid, p_vocab_set_id, v_round, array_length(v_word_ids, 1), v_late)
  returning id into v_attempt_id;

  v_position := 0;
  foreach v_word_id in array v_word_ids loop
    select btrim(meaning) into v_correct
    from public.vocab_words where id = v_word_id;

    -- 오답 보기: 위 단어 범위(v_pool)의 다른 단어들의 뜻 중 서로 다르고
    -- 정답과도 다른 것 3개를 우선 쓰고, 범위 안에서 모자라면 같은
    -- 단어장의 나머지 단어에서 채운다. 정답과 섞어 순서를 무작위로 만든다.
    select array_agg(c order by random()) into v_choices
    from (
      select v_correct as c
      union all
      (
        select m from (
          select distinct on (key) m, key, in_pool
          from (
            select btrim(meaning) as m,
                   lower(btrim(meaning)) as key,
                   (id = any(v_pool)) as in_pool
            from public.vocab_words
            where vocab_set_id = p_vocab_set_id and id <> v_word_id
              and lower(btrim(meaning)) <> lower(v_correct)
          ) x
          order by key, in_pool desc
        ) d
        order by in_pool desc, random()
        limit 3
      )
    ) all_choices;

    v_correct_index := array_position(v_choices, v_correct) - 1;
    v_position := v_position + 1;

    insert into public.vocab_test_questions
      (attempt_id, position, word_id, choices, correct_index)
    values
      (v_attempt_id, v_position, v_word_id, to_jsonb(v_choices), v_correct_index);
  end loop;

  return v_attempt_id;
end;
$$;
