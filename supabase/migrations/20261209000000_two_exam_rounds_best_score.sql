-- 시험 과정 바꾸기: 1차 시험과 2차 시험만 본다.
--
--  - 1차 시험을 모두 맞히면 거기서 끝이고(2차 시험 없음), 아니면 2차 시험(전체 문제)을 본다.
--  - 재시험(1차 재시험·2차 재시험·3차 재시험, round_no 2·4·5)은 없앤다. 회차 번호는 그대로
--    1 = 1차 시험, 3 = 2차 시험, 6 이상 = 복습(점수에 반영되지 않음)을 쓴다.
--  - 최종 점수 = 1차 시험과 2차 시험 중 높은 점수. 이미 끝난 시험도 이 규칙으로 다시 계산한다
--    (배열·어법은 화면에서 그때그때 계산하고, 단어는 vocab_test_results를 고친다).
--    이미 저장된 성적 리포트(score_reports)의 점수는 그대로 둔다.
--  - 적용 시점에 풀던 재시험은 푼 데까지 마감하고(단어), 화면에는 더 이상 보이지 않는다.
--  - 1차 시험을 모두 맞혀서 이번 규칙으로 새로 "끝난" 학생은 결과와 성적 리포트를 새로 남긴다.

-- ---------------------------------------------------------------------
-- writing
-- ---------------------------------------------------------------------

-- 시험을 끝냈는지: 1차 시험을 모두 맞혔거나 2차 시험을 마쳤으면 끝이다.
create or replace function public.writing_set_done(p_uid uuid, p_set uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    ((r1 ->> 'completed')::boolean and (r1 ->> 'correct')::int = (r1 ->> 'total')::int)
    or (r3 ->> 'completed')::boolean,
    false)
  from (select public.writing_round_summary(p_uid, p_set, 1::smallint) as r1,
               public.writing_round_summary(p_uid, p_set, 3::smallint) as r3) s
$$;

-- 다음에 볼 시험: 1차 시험 → (다 맞히지 못했으면) 2차 시험. 재시험은 없다.
create or replace function public.writing_next_round(p_uid uuid, p_set uuid)
returns smallint
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if public.writing_set_done(p_uid, p_set) then
    return null;
  end if;
  if public.writing_round_state(p_uid, p_set, 1::smallint) = 'in_progress'
     or public.writing_round_state(p_uid, p_set, 3::smallint) = 'in_progress' then
    return null;
  end if;
  if public.writing_round_state(p_uid, p_set, 1::smallint) = 'none' then
    return 1;
  end if;
  if public.writing_round_state(p_uid, p_set, 3::smallint) = 'none' then
    return 3;
  end if;
  return null;
end;
$$;

create or replace function public.writing_current_round(p_uid uuid, p_set uuid)
returns smallint
language sql
stable
security definer
set search_path = public
as $$
  select case when public.writing_set_done(p_uid, p_set) then null else coalesce(
    (select r::smallint from unnest(array[1, 3]) r
     where public.writing_round_state(p_uid, p_set, r::smallint) = 'in_progress'
     limit 1),
    public.writing_next_round(p_uid, p_set)
  ) end
$$;

-- 최종 점수 = 1차 시험과 2차 시험 중 높은 점수.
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
  v_done boolean := public.writing_set_done(p_uid, p_set);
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

-- 시험을 끝낸 순간(1차 시험을 모두 맞혔을 때, 또는 2차 시험을 마쳤을 때) 성적 리포트를 남긴다.
create or replace function public.writing_after_answer(p_uid uuid, p_set uuid, p_round smallint)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_sum jsonb := public.writing_round_summary(p_uid, p_set, p_round);
  v_first_perfect boolean;
  v_all jsonb;
  v_title text;
begin
  if not (v_sum ->> 'completed')::boolean then
    return false;
  end if;

  v_first_perfect := (
    select (r ->> 'completed')::boolean and (r ->> 'correct')::int = (r ->> 'total')::int
    from (select public.writing_round_summary(p_uid, p_set, 1::smallint) as r) s);

  if (p_round = 1 and v_first_perfect) or (p_round = 3 and not v_first_perfect) then
    v_all := public.writing_set_summary(p_uid, p_set);
    select title into v_title from public.writing_sets where id = p_set;
    insert into public.score_reports
      (profile_id, report_type, title, score, exam_date, extra_data)
    values
      (p_uid, 'writing_test', coalesce(v_title, '어순 배열 테스트'), (v_all ->> 'score'), current_date,
       jsonb_build_object(
         'first_score', v_all -> 'first_score',
         'final_score', v_all -> 'final_score',
         'correct_count', v_all -> 'correct',
         'total_count', v_all -> 'total'));
  end if;
  return true;
end;
$$;

-- 복습은 시험을 끝낸 뒤에만 연다.
create or replace function public.writing_review_round(p_uid uuid, p_set uuid)
returns smallint
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_latest smallint;
begin
  if not public.writing_set_done(p_uid, p_set) then
    return null;
  end if;

  select max(a.round_no) into v_latest
  from public.writing_attempts a
  where a.profile_id = p_uid and a.writing_set_id = p_set and a.round_no >= 6 and a.attempt_no = 1;

  if v_latest is not null
     and public.writing_round_state(p_uid, p_set, v_latest) = 'in_progress' then
    return v_latest;
  end if;
  return coalesce(v_latest, 5::smallint) + 1;
end;
$$;

create or replace function public.get_writing_test_status(p_set_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_uid uuid := auth.uid();
  v_rounds jsonb := '[]'::jsonb;
  v_state text;
  v_sum jsonb;
  v_flags record;
  v_done boolean;
  v_all jsonb;
  r smallint;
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

  v_done := public.writing_set_done(v_uid, p_set_id);
  foreach r in array array[1, 3]::smallint[] loop
    v_state := public.writing_round_state(v_uid, p_set_id, r);
    continue when v_state = 'none';
    -- 시험을 이미 끝냈으면 풀다 만 회차는 보여 주지 않는다.
    continue when v_done and v_state = 'in_progress';
    v_sum := public.writing_round_summary(v_uid, p_set_id, r);
    select * into v_flags from public.writing_round_flags(v_uid, p_set_id, r);
    v_rounds := v_rounds || jsonb_build_array(jsonb_build_object(
      'round_no', r,
      'status', v_state,
      'total_count', v_sum -> 'total',
      'correct_count', v_sum -> 'correct',
      'score', v_sum -> 'score',
      'is_late', coalesce(v_flags.is_late, false),
      'is_overdue', coalesce(v_flags.is_overdue, false)
    ));
  end loop;

  v_all := public.writing_set_summary(v_uid, p_set_id);

  return jsonb_build_object(
    'rounds', v_rounds,
    'next_round', public.writing_next_round(v_uid, p_set_id),
    'review', public.writing_review_state(v_uid, p_set_id),
    'is_late', public.writing_set_is_late(p_set_id),
    'is_overdue', public.writing_set_is_overdue(p_set_id),
    'first_score', v_all -> 'first_score',
    'final_score', v_all -> 'final_score',
    'total_score', v_all -> 'score'
  );
end;
$$;

-- ---------------------------------------------------------------------
-- order
-- ---------------------------------------------------------------------

-- 시험을 끝냈는지: 1차 시험을 모두 맞혔거나 2차 시험을 마쳤으면 끝이다.
create or replace function public.order_set_done(p_uid uuid, p_set uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    ((r1 ->> 'completed')::boolean and (r1 ->> 'correct')::int = (r1 ->> 'total')::int)
    or (r3 ->> 'completed')::boolean,
    false)
  from (select public.order_round_summary(p_uid, p_set, 1::smallint) as r1,
               public.order_round_summary(p_uid, p_set, 3::smallint) as r3) s
$$;

-- 다음에 볼 시험: 1차 시험 → (다 맞히지 못했으면) 2차 시험. 재시험은 없다.
create or replace function public.order_next_round(p_uid uuid, p_set uuid)
returns smallint
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if public.order_set_done(p_uid, p_set) then
    return null;
  end if;
  if public.order_round_state(p_uid, p_set, 1::smallint) = 'in_progress'
     or public.order_round_state(p_uid, p_set, 3::smallint) = 'in_progress' then
    return null;
  end if;
  if public.order_round_state(p_uid, p_set, 1::smallint) = 'none' then
    return 1;
  end if;
  if public.order_round_state(p_uid, p_set, 3::smallint) = 'none' then
    return 3;
  end if;
  return null;
end;
$$;

create or replace function public.order_current_round(p_uid uuid, p_set uuid)
returns smallint
language sql
stable
security definer
set search_path = public
as $$
  select case when public.order_set_done(p_uid, p_set) then null else coalesce(
    (select r::smallint from unnest(array[1, 3]) r
     where public.order_round_state(p_uid, p_set, r::smallint) = 'in_progress'
     limit 1),
    public.order_next_round(p_uid, p_set)
  ) end
$$;

-- 최종 점수 = 1차 시험과 2차 시험 중 높은 점수.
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
  v_done boolean := public.order_set_done(p_uid, p_set);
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

-- 시험을 끝낸 순간(1차 시험을 모두 맞혔을 때, 또는 2차 시험을 마쳤을 때) 성적 리포트를 남긴다.
create or replace function public.order_after_answer(p_uid uuid, p_set uuid, p_round smallint)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_sum jsonb := public.order_round_summary(p_uid, p_set, p_round);
  v_first_perfect boolean;
  v_all jsonb;
  v_title text;
begin
  if not (v_sum ->> 'completed')::boolean then
    return false;
  end if;

  v_first_perfect := (
    select (r ->> 'completed')::boolean and (r ->> 'correct')::int = (r ->> 'total')::int
    from (select public.order_round_summary(p_uid, p_set, 1::smallint) as r) s);

  if (p_round = 1 and v_first_perfect) or (p_round = 3 and not v_first_perfect) then
    v_all := public.order_set_summary(p_uid, p_set);
    select title into v_title from public.order_sets where id = p_set;
    insert into public.score_reports
      (profile_id, report_type, title, score, exam_date, extra_data)
    values
      (p_uid, 'order_test', coalesce(v_title, '순서 배열 테스트'), (v_all ->> 'score'), current_date,
       jsonb_build_object(
         'first_score', v_all -> 'first_score',
         'final_score', v_all -> 'final_score',
         'correct_count', v_all -> 'correct',
         'total_count', v_all -> 'total'));
  end if;
  return true;
end;
$$;

-- 복습은 시험을 끝낸 뒤에만 연다.
create or replace function public.order_review_round(p_uid uuid, p_set uuid)
returns smallint
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_latest smallint;
begin
  if not public.order_set_done(p_uid, p_set) then
    return null;
  end if;

  select max(a.round_no) into v_latest
  from public.order_attempts a
  where a.profile_id = p_uid and a.order_set_id = p_set and a.round_no >= 6;

  if v_latest is not null
     and public.order_round_state(p_uid, p_set, v_latest) = 'in_progress' then
    return v_latest;
  end if;
  return coalesce(v_latest, 5::smallint) + 1;
end;
$$;

create or replace function public.get_order_test_status(p_set_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_uid uuid := auth.uid();
  v_rounds jsonb := '[]'::jsonb;
  v_state text;
  v_sum jsonb;
  v_flags record;
  v_done boolean;
  v_all jsonb;
  r smallint;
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

  v_done := public.order_set_done(v_uid, p_set_id);
  foreach r in array array[1, 3]::smallint[] loop
    v_state := public.order_round_state(v_uid, p_set_id, r);
    continue when v_state = 'none';
    -- 시험을 이미 끝냈으면 풀다 만 회차는 보여 주지 않는다.
    continue when v_done and v_state = 'in_progress';
    v_sum := public.order_round_summary(v_uid, p_set_id, r);
    select * into v_flags from public.order_round_flags(v_uid, p_set_id, r);
    v_rounds := v_rounds || jsonb_build_array(jsonb_build_object(
      'round_no', r,
      'status', v_state,
      'total_count', v_sum -> 'total',
      'correct_count', v_sum -> 'correct',
      'score', v_sum -> 'score',
      'is_late', coalesce(v_flags.is_late, false),
      'is_overdue', coalesce(v_flags.is_overdue, false)
    ));
  end loop;

  v_all := public.order_set_summary(v_uid, p_set_id);

  return jsonb_build_object(
    'rounds', v_rounds,
    'next_round', public.order_next_round(v_uid, p_set_id),
    'review', public.order_review_state(v_uid, p_set_id),
    'is_late', public.order_set_is_late(p_set_id),
    'is_overdue', public.order_set_is_overdue(p_set_id),
    'first_score', v_all -> 'first_score',
    'final_score', v_all -> 'final_score',
    'total_score', v_all -> 'score'
  );
end;
$$;

-- ---------------------------------------------------------------------
-- sentence
-- ---------------------------------------------------------------------

-- 시험을 끝냈는지: 1차 시험을 모두 맞혔거나 2차 시험을 마쳤으면 끝이다.
create or replace function public.sentence_set_done(p_uid uuid, p_set uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    ((r1 ->> 'completed')::boolean and (r1 ->> 'correct')::int = (r1 ->> 'total')::int)
    or (r3 ->> 'completed')::boolean,
    false)
  from (select public.sentence_round_summary(p_uid, p_set, 1::smallint) as r1,
               public.sentence_round_summary(p_uid, p_set, 3::smallint) as r3) s
$$;

-- 다음에 볼 시험: 1차 시험 → (다 맞히지 못했으면) 2차 시험. 재시험은 없다.
create or replace function public.sentence_next_round(p_uid uuid, p_set uuid)
returns smallint
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if public.sentence_set_done(p_uid, p_set) then
    return null;
  end if;
  if public.sentence_round_state(p_uid, p_set, 1::smallint) = 'in_progress'
     or public.sentence_round_state(p_uid, p_set, 3::smallint) = 'in_progress' then
    return null;
  end if;
  if public.sentence_round_state(p_uid, p_set, 1::smallint) = 'none' then
    return 1;
  end if;
  if public.sentence_round_state(p_uid, p_set, 3::smallint) = 'none' then
    return 3;
  end if;
  return null;
end;
$$;

create or replace function public.sentence_current_round(p_uid uuid, p_set uuid)
returns smallint
language sql
stable
security definer
set search_path = public
as $$
  select case when public.sentence_set_done(p_uid, p_set) then null else coalesce(
    (select r::smallint from unnest(array[1, 3]) r
     where public.sentence_round_state(p_uid, p_set, r::smallint) = 'in_progress'
     limit 1),
    public.sentence_next_round(p_uid, p_set)
  ) end
$$;

-- 최종 점수 = 1차 시험과 2차 시험 중 높은 점수.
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
  v_done boolean := public.sentence_set_done(p_uid, p_set);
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

-- 시험을 끝낸 순간(1차 시험을 모두 맞혔을 때, 또는 2차 시험을 마쳤을 때) 성적 리포트를 남긴다.
create or replace function public.sentence_after_answer(p_uid uuid, p_set uuid, p_round smallint)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_sum jsonb := public.sentence_round_summary(p_uid, p_set, p_round);
  v_first_perfect boolean;
  v_all jsonb;
  v_title text;
begin
  if not (v_sum ->> 'completed')::boolean then
    return false;
  end if;

  v_first_perfect := (
    select (r ->> 'completed')::boolean and (r ->> 'correct')::int = (r ->> 'total')::int
    from (select public.sentence_round_summary(p_uid, p_set, 1::smallint) as r) s);

  if (p_round = 1 and v_first_perfect) or (p_round = 3 and not v_first_perfect) then
    v_all := public.sentence_set_summary(p_uid, p_set);
    select title into v_title from public.sentence_sets where id = p_set;
    insert into public.score_reports
      (profile_id, report_type, title, score, exam_date, extra_data)
    values
      (p_uid, 'sentence_test', coalesce(v_title, '문장 배열 테스트'), (v_all ->> 'score'), current_date,
       jsonb_build_object(
         'first_score', v_all -> 'first_score',
         'final_score', v_all -> 'final_score',
         'correct_count', v_all -> 'correct',
         'total_count', v_all -> 'total'));
  end if;
  return true;
end;
$$;

-- 복습은 시험을 끝낸 뒤에만 연다.
create or replace function public.sentence_review_round(p_uid uuid, p_set uuid)
returns smallint
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_latest smallint;
begin
  if not public.sentence_set_done(p_uid, p_set) then
    return null;
  end if;

  select max(a.round_no) into v_latest
  from public.sentence_attempts a
  where a.profile_id = p_uid and a.sentence_set_id = p_set and a.round_no >= 6;

  if v_latest is not null
     and public.sentence_round_state(p_uid, p_set, v_latest) = 'in_progress' then
    return v_latest;
  end if;
  return coalesce(v_latest, 5::smallint) + 1;
end;
$$;

create or replace function public.get_sentence_test_status(p_set_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_uid uuid := auth.uid();
  v_rounds jsonb := '[]'::jsonb;
  v_state text;
  v_sum jsonb;
  v_flags record;
  v_done boolean;
  v_all jsonb;
  r smallint;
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

  v_done := public.sentence_set_done(v_uid, p_set_id);
  foreach r in array array[1, 3]::smallint[] loop
    v_state := public.sentence_round_state(v_uid, p_set_id, r);
    continue when v_state = 'none';
    -- 시험을 이미 끝냈으면 풀다 만 회차는 보여 주지 않는다.
    continue when v_done and v_state = 'in_progress';
    v_sum := public.sentence_round_summary(v_uid, p_set_id, r);
    select * into v_flags from public.sentence_round_flags(v_uid, p_set_id, r);
    v_rounds := v_rounds || jsonb_build_array(jsonb_build_object(
      'round_no', r,
      'status', v_state,
      'total_count', v_sum -> 'total',
      'correct_count', v_sum -> 'correct',
      'score', v_sum -> 'score',
      'is_late', coalesce(v_flags.is_late, false),
      'is_overdue', coalesce(v_flags.is_overdue, false)
    ));
  end loop;

  v_all := public.sentence_set_summary(v_uid, p_set_id);

  return jsonb_build_object(
    'rounds', v_rounds,
    'next_round', public.sentence_next_round(v_uid, p_set_id),
    'review', public.sentence_review_state(v_uid, p_set_id),
    'is_late', public.sentence_set_is_late(p_set_id),
    'is_overdue', public.sentence_set_is_overdue(p_set_id),
    'first_score', v_all -> 'first_score',
    'final_score', v_all -> 'final_score',
    'total_score', v_all -> 'score'
  );
end;
$$;

-- ---------------------------------------------------------------------
-- grammar
-- ---------------------------------------------------------------------

-- 시험을 끝냈는지: 1차 시험을 모두 맞혔거나 2차 시험을 마쳤으면 끝이다.
create or replace function public.grammar_set_done(p_uid uuid, p_set uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    ((r1 ->> 'completed')::boolean and (r1 ->> 'correct')::int = (r1 ->> 'total')::int)
    or (r3 ->> 'completed')::boolean,
    false)
  from (select public.grammar_round_summary(p_uid, p_set, 1::smallint) as r1,
               public.grammar_round_summary(p_uid, p_set, 3::smallint) as r3) s
$$;

-- 다음에 볼 시험: 1차 시험 → (다 맞히지 못했으면) 2차 시험. 재시험은 없다.
create or replace function public.grammar_next_round(p_uid uuid, p_set uuid)
returns smallint
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if public.grammar_set_done(p_uid, p_set) then
    return null;
  end if;
  if public.grammar_round_state(p_uid, p_set, 1::smallint) = 'in_progress'
     or public.grammar_round_state(p_uid, p_set, 3::smallint) = 'in_progress' then
    return null;
  end if;
  if public.grammar_round_state(p_uid, p_set, 1::smallint) = 'none' then
    return 1;
  end if;
  if public.grammar_round_state(p_uid, p_set, 3::smallint) = 'none' then
    return 3;
  end if;
  return null;
end;
$$;

create or replace function public.grammar_current_round(p_uid uuid, p_set uuid)
returns smallint
language sql
stable
security definer
set search_path = public
as $$
  select case when public.grammar_set_done(p_uid, p_set) then null else coalesce(
    (select r::smallint from unnest(array[1, 3]) r
     where public.grammar_round_state(p_uid, p_set, r::smallint) = 'in_progress'
     limit 1),
    public.grammar_next_round(p_uid, p_set)
  ) end
$$;

-- 최종 점수 = 1차 시험과 2차 시험 중 높은 점수.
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
  v_done boolean := public.grammar_set_done(p_uid, p_set);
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

-- 시험을 끝낸 순간(1차 시험을 모두 맞혔을 때, 또는 2차 시험을 마쳤을 때) 성적 리포트를 남긴다.
create or replace function public.grammar_after_answer(p_uid uuid, p_set uuid, p_round smallint)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_sum jsonb := public.grammar_round_summary(p_uid, p_set, p_round);
  v_first_perfect boolean;
  v_all jsonb;
  v_title text;
begin
  if not (v_sum ->> 'completed')::boolean then
    return false;
  end if;

  v_first_perfect := (
    select (r ->> 'completed')::boolean and (r ->> 'correct')::int = (r ->> 'total')::int
    from (select public.grammar_round_summary(p_uid, p_set, 1::smallint) as r) s);

  if (p_round = 1 and v_first_perfect) or (p_round = 3 and not v_first_perfect) then
    v_all := public.grammar_set_summary(p_uid, p_set);
    select title into v_title from public.grammar_sets where id = p_set;
    insert into public.score_reports
      (profile_id, report_type, title, score, exam_date, extra_data)
    values
      (p_uid, 'grammar_test', coalesce(v_title, '어법 선택 테스트'), (v_all ->> 'score'), current_date,
       jsonb_build_object(
         'first_score', v_all -> 'first_score',
         'final_score', v_all -> 'final_score',
         'correct_count', v_all -> 'correct',
         'total_count', v_all -> 'total'));
  end if;
  return true;
end;
$$;

-- 복습은 시험을 끝낸 뒤에만 연다.
create or replace function public.grammar_review_round(p_uid uuid, p_set uuid)
returns smallint
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_latest smallint;
begin
  if not public.grammar_set_done(p_uid, p_set) then
    return null;
  end if;

  select max(a.round_no) into v_latest
  from public.grammar_attempts a
  where a.profile_id = p_uid and a.grammar_set_id = p_set and a.round_no >= 6;

  if v_latest is not null
     and public.grammar_round_state(p_uid, p_set, v_latest) = 'in_progress' then
    return v_latest;
  end if;
  return coalesce(v_latest, 5::smallint) + 1;
end;
$$;

create or replace function public.get_grammar_test_status(p_set_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_uid uuid := auth.uid();
  v_rounds jsonb := '[]'::jsonb;
  v_state text;
  v_sum jsonb;
  v_flags record;
  v_done boolean;
  v_all jsonb;
  r smallint;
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

  v_done := public.grammar_set_done(v_uid, p_set_id);
  foreach r in array array[1, 3]::smallint[] loop
    v_state := public.grammar_round_state(v_uid, p_set_id, r);
    continue when v_state = 'none';
    -- 시험을 이미 끝냈으면 풀다 만 회차는 보여 주지 않는다.
    continue when v_done and v_state = 'in_progress';
    v_sum := public.grammar_round_summary(v_uid, p_set_id, r);
    select * into v_flags from public.grammar_round_flags(v_uid, p_set_id, r);
    v_rounds := v_rounds || jsonb_build_array(jsonb_build_object(
      'round_no', r,
      'status', v_state,
      'total_count', v_sum -> 'total',
      'correct_count', v_sum -> 'correct',
      'score', v_sum -> 'score',
      'is_late', coalesce(v_flags.is_late, false),
      'is_overdue', coalesce(v_flags.is_overdue, false)
    ));
  end loop;

  v_all := public.grammar_set_summary(v_uid, p_set_id);

  return jsonb_build_object(
    'rounds', v_rounds,
    'next_round', public.grammar_next_round(v_uid, p_set_id),
    'review', public.grammar_review_state(v_uid, p_set_id),
    'is_late', public.grammar_set_is_late(p_set_id),
    'is_overdue', public.grammar_set_is_overdue(p_set_id),
    'first_score', v_all -> 'first_score',
    'final_score', v_all -> 'final_score',
    'total_score', v_all -> 'score'
  );
end;
$$;

-- ---------------------------------------------------------------------
-- 단어(VOCA)
-- ---------------------------------------------------------------------

-- 시험을 끝냈는지: 1차 시험을 모두 맞혔거나 2차 시험을 마쳤으면 끝이다.
create or replace function public.vocab_set_done(p_uid uuid, p_set uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.vocab_test_attempts a
    where a.profile_id = p_uid and a.vocab_set_id = p_set and a.status = 'completed'
      and (a.round_no = 3 or (a.round_no = 1 and a.correct_count = a.total_count))
  )
$$;

create or replace function public.vocab_next_round(p_uid uuid, p_set uuid)
returns smallint
language plpgsql
security definer
set search_path = public
stable
as $$
begin
  if public.vocab_set_done(p_uid, p_set) then
    return null;
  end if;
  -- 진행 중인 시험이 있으면 새 회차는 없다(그 시험을 이어서 푼다).
  if exists (
    select 1 from public.vocab_test_attempts
    where profile_id = p_uid and vocab_set_id = p_set and status = 'in_progress'
      and round_no in (1, 3)
  ) then
    return null;
  end if;
  if not exists (
    select 1 from public.vocab_test_attempts
    where profile_id = p_uid and vocab_set_id = p_set and round_no = 1 and status = 'completed'
  ) then
    return 1;
  end if;
  if not exists (
    select 1 from public.vocab_test_attempts
    where profile_id = p_uid and vocab_set_id = p_set and round_no = 3
  ) then
    return 3;
  end if;
  return null;
end;
$$;

-- 최종 결과 기록. 최종 점수 = 1차 시험과 2차 시험 중 높은 점수(반올림).
-- 시험을 끝낸 순간 한 번만 기록한다(이미 결과가 있으면 다시 쓰지 않는다).
create or replace function public.vocab_record_final_result(p_attempt_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_attempt public.vocab_test_attempts%rowtype;
  v_first public.vocab_test_attempts%rowtype;
  v_final public.vocab_test_attempts%rowtype;
  v_best public.vocab_test_attempts%rowtype;
  v_total numeric;
  v_title text;
  v_wrong jsonb;
begin
  select * into v_attempt from public.vocab_test_attempts where id = p_attempt_id;
  if exists (
    select 1 from public.vocab_test_results
    where profile_id = v_attempt.profile_id and vocab_set_id = v_attempt.vocab_set_id
  ) then
    return;
  end if;

  select * into v_first from public.vocab_test_attempts
  where profile_id = v_attempt.profile_id and vocab_set_id = v_attempt.vocab_set_id
    and round_no = 1 and status = 'completed';
  select * into v_final from public.vocab_test_attempts
  where profile_id = v_attempt.profile_id and vocab_set_id = v_attempt.vocab_set_id
    and round_no = 3 and status = 'completed';

  v_best := case when v_final.id is not null and v_final.score > coalesce(v_first.score, -1)
    then v_final else v_first end;
  v_total := round(greatest(v_first.score, v_final.score));

  select title into v_title from public.vocab_sets where id = v_attempt.vocab_set_id;

  select coalesce(jsonb_agg(
    jsonb_build_object('word', w.word, 'meaning', w.meaning)
    order by q.position
  ), '[]'::jsonb) into v_wrong
  from public.vocab_test_questions q
  join public.vocab_words w on w.id = q.word_id
  where q.attempt_id = v_best.id and q.is_correct = false;

  insert into public.vocab_test_results
    (profile_id, vocab_set_id, score, total_count, correct_count, wrong_words)
  values
    (v_attempt.profile_id, v_attempt.vocab_set_id, v_total,
     v_best.total_count, v_best.correct_count, v_wrong);

  insert into public.score_reports
    (profile_id, report_type, title, score, exam_date, extra_data)
  values
    (v_attempt.profile_id, 'vocab_test', coalesce(v_title, '단어 테스트'),
     v_total::text, current_date,
     jsonb_build_object(
       'first_try', v_first.score,
       'final', v_final.score,
       'total', v_total,
       'total_count', v_best.total_count,
       'correct_count', v_best.correct_count
     ));
end;
$$;

-- 1차 시험을 모두 맞히면 그때 시험이 끝나므로 결과를 기록한다(2차 시험을 마칠 때는
-- answer_vocab_question / forfeit_vocab_attempt가 기록한다).
create or replace function public.vocab_record_perfect_first()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.round_no = 1 and new.status = 'completed'
     and old.status is distinct from 'completed'
     and new.correct_count = new.total_count then
    perform public.vocab_record_final_result(new.id);
  end if;
  return new;
end;
$$;

drop trigger if exists vocab_record_perfect_first on public.vocab_test_attempts;
create trigger vocab_record_perfect_first
after update of status on public.vocab_test_attempts
for each row execute function public.vocab_record_perfect_first();

create or replace function public.vocab_review_state(p_uid uuid, p_set uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_open uuid;
  v_last numeric;
begin
  select id into v_open from public.vocab_test_attempts
  where profile_id = p_uid and vocab_set_id = p_set
    and round_no >= 6 and status = 'in_progress'
  limit 1;

  select score into v_last from public.vocab_test_attempts
  where profile_id = p_uid and vocab_set_id = p_set
    and round_no >= 6 and status = 'completed'
  order by round_no desc
  limit 1;

  return jsonb_build_object(
    'available', public.vocab_set_done(p_uid, p_set),
    'attempt_id', v_open,
    'in_progress', v_open is not null,
    'count', (select count(*) from public.vocab_test_attempts
              where profile_id = p_uid and vocab_set_id = p_set
                and round_no >= 6 and status = 'completed'),
    'last_score', v_last
  );
end;
$$;

create or replace function public.get_vocab_test_status(p_vocab_set_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_uid uuid := auth.uid();
  v_first numeric;
  v_final numeric;
  v_done boolean;
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;
  if not public.is_vocab_set_assigned(p_vocab_set_id) then
    raise exception 'vocab set % is not assigned to current user', p_vocab_set_id;
  end if;

  select score into v_first from public.vocab_test_attempts
  where profile_id = v_uid and vocab_set_id = p_vocab_set_id
    and round_no = 1 and status = 'completed';
  select score into v_final from public.vocab_test_attempts
  where profile_id = v_uid and vocab_set_id = p_vocab_set_id
    and round_no = 3 and status = 'completed';
  v_done := public.vocab_set_done(v_uid, p_vocab_set_id);

  return jsonb_build_object(
    'rounds', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'attempt_id', a.id,
          'round_no', a.round_no,
          'status', a.status,
          'total_count', a.total_count,
          'correct_count', a.correct_count,
          'score', a.score,
          'is_late', a.is_late,
          'is_overdue', a.is_overdue
        )
        order by a.round_no
      )
      from public.vocab_test_attempts a
      where a.profile_id = v_uid and a.vocab_set_id = p_vocab_set_id
        and a.round_no in (1, 3)
        and not (v_done and a.status = 'in_progress')
    ), '[]'::jsonb),
    'next_round', public.vocab_next_round(v_uid, p_vocab_set_id),
    'review', public.vocab_review_state(v_uid, p_vocab_set_id),
    'is_late', public.vocab_set_is_late(p_vocab_set_id),
    'is_overdue', public.vocab_set_is_overdue(p_vocab_set_id),
    'first_score', v_first,
    'final_score', v_final,
    'total_score', case when v_done then round(greatest(v_first, v_final)) end
  );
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
    -- 1·3회: 단어장에서 랜덤 30개
    select array_agg(id) into v_word_ids
    from (
      select id from public.vocab_words
      where vocab_set_id = p_vocab_set_id
      order by random()
      limit 30
    ) t;
  end if;

  if v_word_ids is null or array_length(v_word_ids, 1) is null then
    raise exception 'no words to test';
  end if;

  -- 오답 보기를 가져올 단어 범위. 1·3회는 그 회차의 30개, 재시험은 원래
  -- 전체 단어에서 가져온다(2회 = 1회의 30개, 4·5회 = 3회의 30개). 틀린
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

-- ===== 이번 주 할 일: 끝냄 판단을 새 규칙으로 =====

create or replace function public.get_weekly_tasks()
returns jsonb
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;

  return coalesce((
    select jsonb_agg(
      jsonb_build_object(
        'course_id', c.id,
        'title', c.title,
        'subject', c.subject,
        'start_date', c.start_date,
        'total_weeks', c.total_weeks,
        'current_week', public.course_current_week(c.id),
        'tasks', coalesce((
          select jsonb_agg(
            jsonb_build_object(
              'kind', t.kind, 'id', t.id, 'title', t.title, 'week', t.week,
              'status', t.status,
              'is_late', public.week_is_late(c.id, t.week),
              'is_overdue', public.week_is_overdue(c.id, t.week)
            )
            order by t.week nulls first, t.title
          )
          from (
            select 'vocab'::text as kind, vs.id, vs.title, vs.week,
              case
                when public.vocab_set_done(v_uid, vs.id) then 'completed'
                when exists (select 1 from public.vocab_test_attempts a
                  where a.profile_id = v_uid and a.vocab_set_id = vs.id) then 'in_progress'
                else 'not_started'
              end as status
            from public.vocab_sets vs
            join public.vocab_assignments va on va.vocab_set_id = vs.id and va.course_id = c.id
            where public.is_vocab_set_assigned(vs.id)
            union all
            select 'writing'::text, ws.id, ws.title, ws.week,
              case
                when public.writing_set_done(v_uid, ws.id) then 'completed'
                when exists (select 1 from public.writing_attempts a
                  where a.profile_id = v_uid and a.writing_set_id = ws.id) then 'in_progress'
                else 'not_started'
              end
            from public.writing_sets ws
            where ws.course_id = c.id and not ws.is_hidden
            union all
            select 'order'::text, os.id, os.title, os.week,
              case
                when public.order_set_done(v_uid, os.id) then 'completed'
                when exists (select 1 from public.order_attempts a
                  where a.profile_id = v_uid and a.order_set_id = os.id) then 'in_progress'
                else 'not_started'
              end
            from public.order_sets os
            where os.course_id = c.id and not os.is_hidden
            union all
            select 'sentence'::text, ss.id, ss.title, ss.week,
              case
                when public.sentence_set_done(v_uid, ss.id) then 'completed'
                when exists (select 1 from public.sentence_attempts a
                  where a.profile_id = v_uid and a.sentence_set_id = ss.id) then 'in_progress'
                else 'not_started'
              end
            from public.sentence_sets ss
            where ss.course_id = c.id and not ss.is_hidden
            union all
            select 'grammar'::text, gs.id, gs.title, gs.week,
              case
                when public.grammar_set_done(v_uid, gs.id) then 'completed'
                when exists (select 1 from public.grammar_attempts a
                  where a.profile_id = v_uid and a.grammar_set_id = gs.id) then 'in_progress'
                else 'not_started'
              end
            from public.grammar_sets gs
            where gs.course_id = c.id and not gs.is_hidden
          ) t
          where public.course_current_week(c.id) is null
             or (public.course_current_week(c.id) >= 1
                 and (t.week is null
                      or t.week = public.course_current_week(c.id)
                      or (t.week < public.course_current_week(c.id) and t.status <> 'completed')))
        ), '[]'::jsonb)
      )
      order by c.title
    )
    from public.courses c
    where exists (
      select 1 from public.enrollments e
      where e.course_id = c.id and e.profile_id = v_uid
    )
  ), '[]'::jsonb);
end;
$$;

-- ===== 강사용 회차별 점수: 1차·2차 시험만 =====

create or replace function public.staff_round_scores(
  p_kind text,
  p_set_ids uuid[],
  p_profile_ids uuid[]
)
returns table (profile_id uuid, set_id uuid, round_no smallint, score numeric, is_late boolean)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_set uuid;
  v_uid uuid;
  r smallint;
  v_sum jsonb;
  v_late boolean;
begin
  if p_kind not in ('writing', 'order', 'sentence', 'grammar') then
    raise exception 'invalid kind';
  end if;

  foreach v_set in array coalesce(p_set_ids, '{}') loop
    foreach v_uid in array coalesce(p_profile_ids, '{}') loop
      foreach r in array array[1, 3]::smallint[] loop
        execute format('select public.%I(%L::uuid, %L::uuid, %s::smallint)',
          p_kind || '_round_summary', v_uid, v_set, r)
        into v_sum;
        continue when not coalesce((v_sum ->> 'completed')::boolean, false);
        execute format('select f.is_late or f.is_overdue from public.%I(%L::uuid, %L::uuid, %s::smallint) f',
          p_kind || '_round_flags', v_uid, v_set, r)
        into v_late;
        profile_id := v_uid;
        set_id := v_set;
        round_no := r;
        score := (v_sum ->> 'score')::numeric;
        is_late := coalesce(v_late, false);
        return next;
      end loop;
    end loop;
  end loop;
end;
$$;

-- ===== 내부 함수 잠그기(앱에서 직접 부르지 못하게) =====

do $$
declare
  v_fn regprocedure;
begin
  for v_fn in
    select p.oid::regprocedure
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname in (
        'vocab_set_done', 'writing_set_done', 'order_set_done', 'sentence_set_done', 'grammar_set_done',
        'vocab_record_perfect_first',
        'vocab_next_round', 'vocab_review_state', 'vocab_record_final_result',
        'writing_next_round', 'order_next_round', 'sentence_next_round', 'grammar_next_round',
        'writing_current_round', 'order_current_round', 'sentence_current_round', 'grammar_current_round',
        'writing_set_summary', 'order_set_summary', 'sentence_set_summary', 'grammar_set_summary',
        'writing_after_answer', 'order_after_answer', 'sentence_after_answer', 'grammar_after_answer',
        'writing_review_round', 'order_review_round', 'sentence_review_round', 'grammar_review_round'
      )
  loop
    execute format('revoke all on function %s from public, anon, authenticated', v_fn);
    execute format('grant execute on function %s to service_role', v_fn);
  end loop;
end;
$$;

-- ===== 기존 데이터 정리 =====

-- 1) 단어: 풀던 재시험(2·4·5회)은 푼 데까지 마감한다(풀지 않은 문제는 오답, 점수에는 반영되지 않는다).
update public.vocab_test_questions q
set is_correct = false, answered_at = now()
from public.vocab_test_attempts a
where a.id = q.attempt_id and a.status = 'in_progress' and a.round_no in (2, 4, 5)
  and q.selected_index is null;

update public.vocab_test_attempts a
set status = 'completed',
    completed_at = now(),
    correct_count = (select count(*) from public.vocab_test_questions q
                     where q.attempt_id = a.id and q.is_correct),
    score = round((select count(*) from public.vocab_test_questions q
                   where q.attempt_id = a.id and q.is_correct) * 100.0 / a.total_count, 1)
where a.status = 'in_progress' and a.round_no in (2, 4, 5);

-- 2) 단어: 이미 기록된 최종 결과를 "1차·2차 중 높은 점수"로 다시 계산한다.
--    맞힌 수·틀린 단어도 점수가 높은 쪽 시험의 것으로 맞춘다.
update public.vocab_test_results r
set score = x.best_score,
    total_count = b.total_count,
    correct_count = b.correct_count,
    wrong_words = coalesce((
      select jsonb_agg(jsonb_build_object('word', w.word, 'meaning', w.meaning) order by q.position)
      from public.vocab_test_questions q
      join public.vocab_words w on w.id = q.word_id
      where q.attempt_id = b.id and q.is_correct = false), '[]'::jsonb)
from (
  select f.profile_id, f.vocab_set_id,
         round(greatest(f.score, l.score)) as best_score,
         case when l.id is not null and l.score > f.score then l.id else f.id end as best_id
  from public.vocab_test_attempts f
  left join public.vocab_test_attempts l
    on l.profile_id = f.profile_id and l.vocab_set_id = f.vocab_set_id
   and l.round_no = 3 and l.status = 'completed'
  where f.round_no = 1 and f.status = 'completed'
) x
join public.vocab_test_attempts b on b.id = x.best_id
where x.profile_id = r.profile_id and x.vocab_set_id = r.vocab_set_id;

-- 3) 단어: 1차 시험을 모두 맞혔는데 결과가 없는 학생(이번 규칙으로 끝난 학생)은 결과를 남긴다.
do $$
declare
  v_id uuid;
begin
  for v_id in
    select a.id from public.vocab_test_attempts a
    where a.round_no = 1 and a.status = 'completed' and a.correct_count = a.total_count
      and not exists (select 1 from public.vocab_test_results r
                      where r.profile_id = a.profile_id and r.vocab_set_id = a.vocab_set_id)
  loop
    perform public.vocab_record_final_result(v_id);
  end loop;
end;
$$;

-- 4) 배열·어법: 1차 시험을 모두 맞혔고 2차 시험을 시작하지 않은 학생은 성적 리포트를 남긴다
--    (예전 규칙에서는 2차 시험을 마칠 때 남겼다).
do $$
declare
  v_kind text;
  v_row record;
  v_ok boolean;
begin
  foreach v_kind in array array['writing', 'order', 'sentence', 'grammar'] loop
    for v_row in execute format(
      'select distinct a.profile_id, a.%I as set_id from public.%I a where a.round_no = 1',
      v_kind || '_set_id', v_kind || '_attempts')
    loop
      execute format('select public.%I($1, $2, 3::smallint) = ''none'' and public.%I($1, $2)',
        v_kind || '_round_state', v_kind || '_set_done')
      into v_ok
      using v_row.profile_id, v_row.set_id;
      if v_ok then
        execute format('select public.%I($1, $2, 1::smallint)', v_kind || '_after_answer')
        using v_row.profile_id, v_row.set_id;
      end if;
    end loop;
  end loop;
end;
$$;
