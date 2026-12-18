-- *_set_summary 속도 개선 (결과는 이전과 같다).
--
-- 이전에는 1차·2차 회차 요약(v_r1, v_r3)을 구한 뒤 완료 여부를 위해 *_set_done을 또 불러서
-- (그 안에서 같은 회차 요약을 다시 2번) 세트 하나에 회차 요약을 4번 계산했다. 홈·학습·결과
-- 화면의 개요 함수가 모든 세트에 대해 이 함수를 부르므로, 이미 구한 v_r1·v_r3로 완료 여부를
-- 바로 계산해 회차 요약을 2번으로 줄인다. 완료 규칙은 *_set_done과 같다:
--   1차 시험을 모두 맞혔거나 2차 시험을 마쳤으면 끝.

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
begin
  v_best := case when v_final is not null and v_final > coalesce(v_first, -1) then v_r3 else v_r1 end;
  return jsonb_build_object(
    'completed', v_done,
    'first_score', v_first,
    'final_score', v_final,
    'score', case when v_done then greatest(v_first, v_final) end,
    'correct', case when v_done then (v_best ->> 'correct')::int end,
    'total', (v_r1 ->> 'total')::int,
    'answered', (
      select count(*) from public.writing_attempts a
      where a.profile_id = p_uid and a.writing_set_id = p_set and a.submitted_at is not null and a.attempt_no = 1),
    'completed_at', case when v_done then (
      select max(a.submitted_at) from public.writing_attempts a
      where a.profile_id = p_uid and a.writing_set_id = p_set and a.round_no in (1, 3) and a.attempt_no = 1) end,
    'is_late', coalesce((
      select bool_or(a.is_late) from public.writing_attempts a
      where a.profile_id = p_uid and a.writing_set_id = p_set and a.round_no in (1, 3) and a.attempt_no = 1), false),
    'is_overdue', coalesce((
      select bool_or(a.is_overdue) from public.writing_attempts a
      where a.profile_id = p_uid and a.writing_set_id = p_set and a.round_no in (1, 3) and a.attempt_no = 1), false)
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
begin
  v_best := case when v_final is not null and v_final > coalesce(v_first, -1) then v_r3 else v_r1 end;
  return jsonb_build_object(
    'completed', v_done,
    'first_score', v_first,
    'final_score', v_final,
    'score', case when v_done then greatest(v_first, v_final) end,
    'correct', case when v_done then (v_best ->> 'correct')::int end,
    'total', (v_r1 ->> 'total')::int,
    'answered', (
      select count(*) from public.order_attempts a
      where a.profile_id = p_uid and a.order_set_id = p_set and a.answered_at is not null),
    'completed_at', case when v_done then (
      select max(a.answered_at) from public.order_attempts a
      where a.profile_id = p_uid and a.order_set_id = p_set and a.round_no in (1, 3)) end,
    'is_late', coalesce((
      select bool_or(a.is_late) from public.order_attempts a
      where a.profile_id = p_uid and a.order_set_id = p_set and a.round_no in (1, 3)), false),
    'is_overdue', coalesce((
      select bool_or(a.is_overdue) from public.order_attempts a
      where a.profile_id = p_uid and a.order_set_id = p_set and a.round_no in (1, 3)), false)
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
begin
  v_best := case when v_final is not null and v_final > coalesce(v_first, -1) then v_r3 else v_r1 end;
  return jsonb_build_object(
    'completed', v_done,
    'first_score', v_first,
    'final_score', v_final,
    'score', case when v_done then greatest(v_first, v_final) end,
    'correct', case when v_done then (v_best ->> 'correct')::int end,
    'total', (v_r1 ->> 'total')::int,
    'answered', (
      select count(*) from public.sentence_attempts a
      where a.profile_id = p_uid and a.sentence_set_id = p_set and a.answered_at is not null),
    'completed_at', case when v_done then (
      select max(a.answered_at) from public.sentence_attempts a
      where a.profile_id = p_uid and a.sentence_set_id = p_set and a.round_no in (1, 3)) end,
    'is_late', coalesce((
      select bool_or(a.is_late) from public.sentence_attempts a
      where a.profile_id = p_uid and a.sentence_set_id = p_set and a.round_no in (1, 3)), false),
    'is_overdue', coalesce((
      select bool_or(a.is_overdue) from public.sentence_attempts a
      where a.profile_id = p_uid and a.sentence_set_id = p_set and a.round_no in (1, 3)), false)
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
begin
  v_best := case when v_final is not null and v_final > coalesce(v_first, -1) then v_r3 else v_r1 end;
  return jsonb_build_object(
    'completed', v_done,
    'first_score', v_first,
    'final_score', v_final,
    'score', case when v_done then greatest(v_first, v_final) end,
    'correct', case when v_done then (v_best ->> 'correct')::int end,
    'total', (v_r1 ->> 'total')::int,
    'answered', (
      select count(*) from public.grammar_attempts a
      where a.profile_id = p_uid and a.grammar_set_id = p_set and a.answered_at is not null),
    'completed_at', case when v_done then (
      select max(a.answered_at) from public.grammar_attempts a
      where a.profile_id = p_uid and a.grammar_set_id = p_set and a.round_no in (1, 3)) end,
    'is_late', coalesce((
      select bool_or(a.is_late) from public.grammar_attempts a
      where a.profile_id = p_uid and a.grammar_set_id = p_set and a.round_no in (1, 3)), false),
    'is_overdue', coalesce((
      select bool_or(a.is_overdue) from public.grammar_attempts a
      where a.profile_id = p_uid and a.grammar_set_id = p_set and a.round_no in (1, 3)), false)
  );
end;
$$;
