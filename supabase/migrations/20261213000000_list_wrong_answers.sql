-- 오답노트: 테스트별로 틀린 문제를 모아 보여 주는 조회 함수.
--   - 단어(VOCA)는 기존 list_wrong_notes를 그대로 쓴다. 이 함수는 나머지 네 유형을 다룬다:
--       order(순서 배열) / sentence(문장 배열) / writing(어순 배열) / grammar(어법 선택)
--   - 1차·2차 시험(회차 1, 3)에서 틀린 문제만 모은다. 재시험·복습 회차는 포함하지 않는다.
--   - 같은 문제를 두 시험에서 모두 틀렸으면 가장 최근에 틀린 기록 하나만 준다.
--   - 시간 초과로 오답 처리된 문제도 포함한다.
--   - 학생 본인의 기록만 읽는다. 문제 내용과 정답은 이미 답한 문제에 한해서만 내려준다.
--   - 반환: [{ attempt_id, set_id, set_title, week, round_no, answered_at, ...유형별 내용 }]
--       주차(오름차순, 주차 미지정은 마지막) → 세트 제목 → 문제 번호 순.
--       order    : intro, parts[{label,text}], options, selected_index, correct_index
--       sentence : intro, sentences[{label,text,correct_no}], selected_order, correct_order
--       grammar  : before, after, options, selected_index, correct_index, answer, explanation, timed_out
--       writing  : korean, english, chunks, submitted_chunks(시간 초과면 빈 배열)

create or replace function public.list_wrong_answers(p_kind text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_result jsonb;
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;

  if p_kind = 'order' then
    select coalesce(jsonb_agg(item order by wk, title, ono), '[]'::jsonb) into v_result
    from (
      select
        public.order_attempt_payload(w.id) || jsonb_build_object(
          'set_id', s.id, 'set_title', s.title, 'week', s.week,
          'round_no', w.round_no, 'answered_at', w.answered_at
        ) as item,
        coalesce(s.week, 2147483647) as wk, s.title as title, q.order_no as ono
      from (
        select distinct on (a.question_id) a.*
        from public.order_attempts a
        where a.profile_id = v_uid
          and a.round_no in (1, 3)
          and a.answered_at is not null
          and a.is_correct = false
        order by a.question_id, a.answered_at desc
      ) w
      join public.order_questions q on q.id = w.question_id
      join public.order_sets s on s.id = w.order_set_id
    ) t;

  elsif p_kind = 'sentence' then
    select coalesce(jsonb_agg(item order by wk, title, ono), '[]'::jsonb) into v_result
    from (
      select
        public.sentence_attempt_payload(w.id) || jsonb_build_object(
          'set_id', s.id, 'set_title', s.title, 'week', s.week,
          'round_no', w.round_no, 'answered_at', w.answered_at
        ) as item,
        coalesce(s.week, 2147483647) as wk, s.title as title, q.order_no as ono
      from (
        select distinct on (a.question_id) a.*
        from public.sentence_attempts a
        where a.profile_id = v_uid
          and a.round_no in (1, 3)
          and a.answered_at is not null
          and a.is_correct = false
        order by a.question_id, a.answered_at desc
      ) w
      join public.sentence_questions q on q.id = w.question_id
      join public.sentence_sets s on s.id = w.sentence_set_id
    ) t;

  elsif p_kind = 'grammar' then
    select coalesce(jsonb_agg(item order by wk, title, ono), '[]'::jsonb) into v_result
    from (
      select
        public.grammar_attempt_payload(w.id) || jsonb_build_object(
          'set_id', s.id, 'set_title', s.title, 'week', s.week,
          'round_no', w.round_no, 'answered_at', w.answered_at
        ) as item,
        coalesce(s.week, 2147483647) as wk, s.title as title, q.order_no as ono
      from (
        select distinct on (a.question_id) a.*
        from public.grammar_attempts a
        where a.profile_id = v_uid
          and a.round_no in (1, 3)
          and a.answered_at is not null
          and a.is_correct = false
        order by a.question_id, a.answered_at desc
      ) w
      join public.grammar_questions q on q.id = w.question_id
      join public.grammar_sets s on s.id = w.grammar_set_id
    ) t;

  elsif p_kind = 'writing' then
    select coalesce(jsonb_agg(item order by wk, title, ono), '[]'::jsonb) into v_result
    from (
      select
        jsonb_build_object(
          'attempt_id', w.id,
          'question_id', q.id,
          'order_no', q.order_no,
          'korean', q.korean,
          'english', q.english,
          'chunks', q.chunks,
          -- 학생이 만든 배열(고른 조각 번호 순서대로의 문장 조각). 시간 초과는 빈 배열이다.
          'submitted_chunks', coalesce((
            select jsonb_agg(m.p ->> 'text' order by sid.ord)
            from jsonb_array_elements(coalesce(w.submitted_ids, '[]'::jsonb)) with ordinality as sid(id, ord)
            join lateral (
              select pc.value as p
              from jsonb_array_elements(w.pieces) pc
              where (pc.value ->> 'id')::int = (sid.id #>> '{}')::int
            ) m on true
          ), '[]'::jsonb),
          'set_id', s.id, 'set_title', s.title, 'week', s.week,
          'round_no', w.round_no, 'answered_at', w.submitted_at
        ) as item,
        coalesce(s.week, 2147483647) as wk, s.title as title, q.order_no as ono
      from (
        select distinct on (a.sentence_id) a.*
        from public.writing_attempts a
        where a.profile_id = v_uid
          and a.round_no in (1, 3)
          and a.submitted_at is not null
          and a.is_correct = false
        order by a.sentence_id, a.submitted_at desc
      ) w
      join public.writing_sentences q on q.id = w.sentence_id
      join public.writing_sets s on s.id = w.writing_set_id
    ) t;

  else
    raise exception 'unknown kind';
  end if;

  return v_result;
end;
$$;

revoke all on function public.list_wrong_answers(text) from public;
grant execute on function public.list_wrong_answers(text) to authenticated;
