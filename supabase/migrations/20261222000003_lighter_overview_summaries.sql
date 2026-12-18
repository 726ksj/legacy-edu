-- 개요 RPC(get_*_overview)가 세트마다 부르는 요약 함수를 더 가볍게 한다 (결과는 이전과 같다).
--
-- 1) *_round_summary: 1차·2차 시험(round_no 1, 3)과 복습(6 이상)은 문제 전체가 대상이라, 대상 문제를
--    따로 계산(*_round_members, 시도 기록을 다시 훑는 서브쿼리 포함)하지 않고 문제 수를 바로 센다.
--    시도 기록은 문제에 딸려 있어서(문제를 지우면 같이 지워진다) 대상 문제로 다시 거를 필요가 없다.
--    재시험 회차(2, 4, 5)는 예전 계산 그대로다.
-- 2) *_set_summary: 같은 세트의 시도 기록을 4번 훑던 것을 1번으로 줄인다.

create or replace function public.writing_round_summary(p_uid uuid, p_set uuid, p_round smallint)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_total integer;
  v_answered integer;
  v_correct integer;
begin
  if p_round in (1, 3) or p_round >= 6 then
    select count(*) into v_total from public.writing_sentences q where q.writing_set_id = p_set;

    select count(*) filter (where a.submitted_at is not null), count(*) filter (where a.is_correct)
    into v_answered, v_correct
    from public.writing_attempts a
    where a.profile_id = p_uid and a.writing_set_id = p_set and a.round_no = p_round and a.attempt_no = 1;
  else
    select count(*) into v_total from public.writing_round_members(p_uid, p_set, p_round);

    select count(*) filter (where a.submitted_at is not null), count(*) filter (where a.is_correct)
    into v_answered, v_correct
    from public.writing_attempts a
    where a.profile_id = p_uid and a.writing_set_id = p_set and a.round_no = p_round and a.attempt_no = 1
      and a.sentence_id in (select public.writing_round_members(p_uid, p_set, p_round));
  end if;

  return jsonb_build_object(
    'total', v_total,
    'answered', v_answered,
    'correct', v_correct,
    'completed', v_total > 0 and v_answered >= v_total,
    'score', case when v_total > 0 and v_answered >= v_total
      then round(v_correct * 100.0 / v_total) end
  );
end;
$$;

create or replace function public.writing_set_summary(p_uid uuid, p_set uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_r1 jsonb := public.writing_round_summary(p_uid, p_set, 1::smallint);
  v_r3 jsonb := public.writing_round_summary(p_uid, p_set, 3::smallint);
  v_first numeric := (v_r1 ->> 'score')::numeric;
  v_final numeric := (v_r3 ->> 'score')::numeric;
  v_done boolean := coalesce(
    ((v_r1 ->> 'completed')::boolean and (v_r1 ->> 'correct')::int = (v_r1 ->> 'total')::int)
    or (v_r3 ->> 'completed')::boolean,
    false);
  v_best jsonb;
  v_answered bigint;
  v_last timestamptz;
  v_late boolean;
  v_overdue boolean;
begin
  v_best := case when v_final is not null and v_final > coalesce(v_first, -1) then v_r3 else v_r1 end;

  select count(*) filter (where a.submitted_at is not null),
         max(a.submitted_at) filter (where a.round_no in (1, 3)),
         bool_or(a.is_late) filter (where a.round_no in (1, 3)),
         bool_or(a.is_overdue) filter (where a.round_no in (1, 3))
  into v_answered, v_last, v_late, v_overdue
  from public.writing_attempts a
  where a.profile_id = p_uid and a.writing_set_id = p_set and a.attempt_no = 1;

  return jsonb_build_object(
    'completed', v_done,
    'first_score', v_first,
    'final_score', v_final,
    'score', case when v_done then greatest(v_first, v_final) end,
    'correct', case when v_done then (v_best ->> 'correct')::int end,
    'total', (v_r1 ->> 'total')::int,
    'answered', v_answered,
    'completed_at', case when v_done then v_last end,
    'is_late', coalesce(v_late, false),
    'is_overdue', coalesce(v_overdue, false)
  );
end;
$$;

create or replace function public.order_round_summary(p_uid uuid, p_set uuid, p_round smallint)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_total integer;
  v_answered integer;
  v_correct integer;
begin
  if p_round in (1, 3) or p_round >= 6 then
    select count(*) into v_total from public.order_questions q where q.order_set_id = p_set;

    select count(*) filter (where a.answered_at is not null), count(*) filter (where a.is_correct)
    into v_answered, v_correct
    from public.order_attempts a
    where a.profile_id = p_uid and a.order_set_id = p_set and a.round_no = p_round;
  else
    select count(*) into v_total from public.order_round_members(p_uid, p_set, p_round);

    select count(*) filter (where a.answered_at is not null), count(*) filter (where a.is_correct)
    into v_answered, v_correct
    from public.order_attempts a
    where a.profile_id = p_uid and a.order_set_id = p_set and a.round_no = p_round
      and a.question_id in (select public.order_round_members(p_uid, p_set, p_round));
  end if;

  return jsonb_build_object(
    'total', v_total,
    'answered', v_answered,
    'correct', v_correct,
    'completed', v_total > 0 and v_answered >= v_total,
    'score', case when v_total > 0 and v_answered >= v_total
      then round(v_correct * 100.0 / v_total) end
  );
end;
$$;

create or replace function public.order_set_summary(p_uid uuid, p_set uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_r1 jsonb := public.order_round_summary(p_uid, p_set, 1::smallint);
  v_r3 jsonb := public.order_round_summary(p_uid, p_set, 3::smallint);
  v_first numeric := (v_r1 ->> 'score')::numeric;
  v_final numeric := (v_r3 ->> 'score')::numeric;
  v_done boolean := coalesce(
    ((v_r1 ->> 'completed')::boolean and (v_r1 ->> 'correct')::int = (v_r1 ->> 'total')::int)
    or (v_r3 ->> 'completed')::boolean,
    false);
  v_best jsonb;
  v_answered bigint;
  v_last timestamptz;
  v_late boolean;
  v_overdue boolean;
begin
  v_best := case when v_final is not null and v_final > coalesce(v_first, -1) then v_r3 else v_r1 end;

  select count(*) filter (where a.answered_at is not null),
         max(a.answered_at) filter (where a.round_no in (1, 3)),
         bool_or(a.is_late) filter (where a.round_no in (1, 3)),
         bool_or(a.is_overdue) filter (where a.round_no in (1, 3))
  into v_answered, v_last, v_late, v_overdue
  from public.order_attempts a
  where a.profile_id = p_uid and a.order_set_id = p_set;

  return jsonb_build_object(
    'completed', v_done,
    'first_score', v_first,
    'final_score', v_final,
    'score', case when v_done then greatest(v_first, v_final) end,
    'correct', case when v_done then (v_best ->> 'correct')::int end,
    'total', (v_r1 ->> 'total')::int,
    'answered', v_answered,
    'completed_at', case when v_done then v_last end,
    'is_late', coalesce(v_late, false),
    'is_overdue', coalesce(v_overdue, false)
  );
end;
$$;

create or replace function public.sentence_round_summary(p_uid uuid, p_set uuid, p_round smallint)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_total integer;
  v_answered integer;
  v_correct integer;
begin
  if p_round in (1, 3) or p_round >= 6 then
    select count(*) into v_total from public.sentence_questions q where q.sentence_set_id = p_set;

    select count(*) filter (where a.answered_at is not null), count(*) filter (where a.is_correct)
    into v_answered, v_correct
    from public.sentence_attempts a
    where a.profile_id = p_uid and a.sentence_set_id = p_set and a.round_no = p_round;
  else
    select count(*) into v_total from public.sentence_round_members(p_uid, p_set, p_round);

    select count(*) filter (where a.answered_at is not null), count(*) filter (where a.is_correct)
    into v_answered, v_correct
    from public.sentence_attempts a
    where a.profile_id = p_uid and a.sentence_set_id = p_set and a.round_no = p_round
      and a.question_id in (select public.sentence_round_members(p_uid, p_set, p_round));
  end if;

  return jsonb_build_object(
    'total', v_total,
    'answered', v_answered,
    'correct', v_correct,
    'completed', v_total > 0 and v_answered >= v_total,
    'score', case when v_total > 0 and v_answered >= v_total
      then round(v_correct * 100.0 / v_total) end
  );
end;
$$;

create or replace function public.sentence_set_summary(p_uid uuid, p_set uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_r1 jsonb := public.sentence_round_summary(p_uid, p_set, 1::smallint);
  v_r3 jsonb := public.sentence_round_summary(p_uid, p_set, 3::smallint);
  v_first numeric := (v_r1 ->> 'score')::numeric;
  v_final numeric := (v_r3 ->> 'score')::numeric;
  v_done boolean := coalesce(
    ((v_r1 ->> 'completed')::boolean and (v_r1 ->> 'correct')::int = (v_r1 ->> 'total')::int)
    or (v_r3 ->> 'completed')::boolean,
    false);
  v_best jsonb;
  v_answered bigint;
  v_last timestamptz;
  v_late boolean;
  v_overdue boolean;
begin
  v_best := case when v_final is not null and v_final > coalesce(v_first, -1) then v_r3 else v_r1 end;

  select count(*) filter (where a.answered_at is not null),
         max(a.answered_at) filter (where a.round_no in (1, 3)),
         bool_or(a.is_late) filter (where a.round_no in (1, 3)),
         bool_or(a.is_overdue) filter (where a.round_no in (1, 3))
  into v_answered, v_last, v_late, v_overdue
  from public.sentence_attempts a
  where a.profile_id = p_uid and a.sentence_set_id = p_set;

  return jsonb_build_object(
    'completed', v_done,
    'first_score', v_first,
    'final_score', v_final,
    'score', case when v_done then greatest(v_first, v_final) end,
    'correct', case when v_done then (v_best ->> 'correct')::int end,
    'total', (v_r1 ->> 'total')::int,
    'answered', v_answered,
    'completed_at', case when v_done then v_last end,
    'is_late', coalesce(v_late, false),
    'is_overdue', coalesce(v_overdue, false)
  );
end;
$$;

create or replace function public.grammar_round_summary(p_uid uuid, p_set uuid, p_round smallint)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_total integer;
  v_answered integer;
  v_correct integer;
begin
  if p_round in (1, 3) or p_round >= 6 then
    select count(*) into v_total from public.grammar_questions q where q.grammar_set_id = p_set;

    select count(*) filter (where a.answered_at is not null), count(*) filter (where a.is_correct)
    into v_answered, v_correct
    from public.grammar_attempts a
    where a.profile_id = p_uid and a.grammar_set_id = p_set and a.round_no = p_round;
  else
    select count(*) into v_total from public.grammar_round_members(p_uid, p_set, p_round);

    select count(*) filter (where a.answered_at is not null), count(*) filter (where a.is_correct)
    into v_answered, v_correct
    from public.grammar_attempts a
    where a.profile_id = p_uid and a.grammar_set_id = p_set and a.round_no = p_round
      and a.question_id in (select public.grammar_round_members(p_uid, p_set, p_round));
  end if;

  return jsonb_build_object(
    'total', v_total,
    'answered', v_answered,
    'correct', v_correct,
    'completed', v_total > 0 and v_answered >= v_total,
    'score', case when v_total > 0 and v_answered >= v_total
      then round(v_correct * 100.0 / v_total) end
  );
end;
$$;

create or replace function public.grammar_set_summary(p_uid uuid, p_set uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_r1 jsonb := public.grammar_round_summary(p_uid, p_set, 1::smallint);
  v_r3 jsonb := public.grammar_round_summary(p_uid, p_set, 3::smallint);
  v_first numeric := (v_r1 ->> 'score')::numeric;
  v_final numeric := (v_r3 ->> 'score')::numeric;
  v_done boolean := coalesce(
    ((v_r1 ->> 'completed')::boolean and (v_r1 ->> 'correct')::int = (v_r1 ->> 'total')::int)
    or (v_r3 ->> 'completed')::boolean,
    false);
  v_best jsonb;
  v_answered bigint;
  v_last timestamptz;
  v_late boolean;
  v_overdue boolean;
begin
  v_best := case when v_final is not null and v_final > coalesce(v_first, -1) then v_r3 else v_r1 end;

  select count(*) filter (where a.answered_at is not null),
         max(a.answered_at) filter (where a.round_no in (1, 3)),
         bool_or(a.is_late) filter (where a.round_no in (1, 3)),
         bool_or(a.is_overdue) filter (where a.round_no in (1, 3))
  into v_answered, v_last, v_late, v_overdue
  from public.grammar_attempts a
  where a.profile_id = p_uid and a.grammar_set_id = p_set;

  return jsonb_build_object(
    'completed', v_done,
    'first_score', v_first,
    'final_score', v_final,
    'score', case when v_done then greatest(v_first, v_final) end,
    'correct', case when v_done then (v_best ->> 'correct')::int end,
    'total', (v_r1 ->> 'total')::int,
    'answered', v_answered,
    'completed_at', case when v_done then v_last end,
    'is_late', coalesce(v_late, false),
    'is_overdue', coalesce(v_overdue, false)
  );
end;
$$;
