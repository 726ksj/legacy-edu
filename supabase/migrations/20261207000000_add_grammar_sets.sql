-- 어법 선택(G) 학습 세트와 풀이. 강좌의 한 주차에 속하고, 문제(영어 문장 1개 +
-- 빈칸에 들어갈 정답 표현 + 다른 보기 1개 + 해설) 여러 개로 이루어진다.
--
--  - grammar_questions: sentence(원문) 안에서 정답 표현이 놓인 자리(blank_start, blank_end,
--    0부터 센 글자 위치, blank_end는 포함하지 않음)를 저장한다. 학생에게는 그 자리를
--    빈칸으로 바꿔 보여 준다. 정답이 들어 있어서 학생은 직접 읽을 수 없고(RLS), 아래
--    서버 함수로만 문제를 받는다.
--  - 출제: 보기 2개(정답, 다른 보기)의 좌우 위치를 서버가 섞어 시도에 저장한다. 문제 순서도
--    학생·회차마다 다르게 섞는다(get_grammar_set_progress).
--  - 한 문제 응답 시간은 10초다. 서버는 문제를 연 시점(started_at)부터 13초(전송 지연 여유
--    3초)가 지난 응답과 시간 초과(보기 없이 제출)를 오답으로 처리한다.
--  - 회차 구조, 점수, 복습, 이탈 시 제출, 성적 리포트는 순서 배열과 같다.
--      1 = 1차 시험, 2 = 1차 재시험, 3 = 2차 시험, 4 = 2차 재시험, 5 = 3차 재시험, 6~ = 복습
--      종합 점수 = 1차 시험 × 40% + 2차 시험 × 60%
-- 다른 시험과 마찬가지로 학생에게 개별 배정은 없고 강좌 수강생 전체에게 열린다
-- (숨김 스위치로 임시로 닫을 수 있다).

create table public.grammar_sets (
  id uuid primary key default gen_random_uuid(),
  course_id uuid not null references public.courses(id) on delete cascade,
  week smallint check (week between 1 and 52),
  title text not null,
  is_hidden boolean not null default false,
  created_by uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now()
);

create index grammar_sets_course_idx on public.grammar_sets (course_id);

create table public.grammar_questions (
  id uuid primary key default gen_random_uuid(),
  grammar_set_id uuid not null references public.grammar_sets(id) on delete cascade,
  order_no integer not null,
  sentence text not null,
  answer text not null,
  distractor text not null,
  explanation text,
  blank_start integer not null,
  blank_end integer not null,
  check (blank_start >= 0 and blank_end > blank_start and blank_end <= char_length(sentence)),
  check (answer <> distractor),
  unique (grammar_set_id, order_no)
);

create table public.grammar_attempts (
  id uuid primary key default gen_random_uuid(),
  profile_id uuid not null references public.profiles(id) on delete cascade,
  question_id uuid not null references public.grammar_questions(id) on delete cascade,
  grammar_set_id uuid not null references public.grammar_sets(id) on delete cascade,
  round_no smallint not null default 1 check (round_no >= 1),
  -- 학생에게 보이는 순서의 보기 2개(문자열).
  options jsonb not null,
  correct_index smallint not null,
  selected_index smallint,
  is_correct boolean,
  -- 10초 안에 답하지 못해 오답 처리된 문제.
  timed_out boolean not null default false,
  is_late boolean not null default false,
  is_overdue boolean not null default false,
  started_at timestamptz not null default now(),
  answered_at timestamptz,
  constraint grammar_attempts_round_uniq unique (profile_id, question_id, round_no)
);

create index grammar_attempts_profile_set_idx
  on public.grammar_attempts (profile_id, grammar_set_id);

alter table public.grammar_sets enable row level security;
alter table public.grammar_questions enable row level security;
alter table public.grammar_attempts enable row level security;

-- 학생(수강생)은 숨기지 않은 세트만 본다. 만든 강사 본인은 숨긴 것도 본다.
-- 등록/수정/삭제는 서버 액션(서비스롤)에서만 하므로 쓰기 정책은 없다.
create policy "grammar_sets_select_visible" on public.grammar_sets
  for select using (
    created_by = auth.uid()
    or (not is_hidden and public.is_course_member(course_id))
  );

-- 문제 본문에는 정답이 들어 있으므로 학생에게는 직접 조회를 열지 않는다(만든 강사만).
create policy "grammar_questions_select_creator" on public.grammar_questions
  for select using (
    exists (
      select 1 from public.grammar_sets gs
      where gs.id = grammar_questions.grammar_set_id and gs.created_by = auth.uid()
    )
  );

-- grammar_attempts는 정답 위치가 들어 있어 학생 조회 정책을 만들지 않는다.

-- 마이페이지 > 성적 리포트에 "어법 선택 테스트" 카테고리가 뜨도록 고정 slug로 시딩.
insert into public.score_report_categories
  (slug, label, description, sort_order, max_score, extra_field_labels)
values
  (
    'grammar_test',
    '어법 선택 테스트',
    '어법 선택 풀이 결과입니다. 1차 시험 40%와 2차 시험 60%를 합한 점수입니다.',
    (select coalesce(max(sort_order), 0) + 1 from public.score_report_categories),
    100,
    '{}'
  )
on conflict (slug) do nothing;

-- 알림: 어법 선택 세트가 올라오면 수강생에게 알린다.
alter table public.notifications drop constraint if exists notifications_kind_check;
alter table public.notifications
  add constraint notifications_kind_check
  check (kind in ('vocab', 'writing', 'order', 'sentence', 'grammar'));

create or replace function public.notify_course_test_uploaded(
  p_course_id uuid,
  p_kind text,
  p_set_id uuid,
  p_set_title text,
  p_week smallint,
  p_created_by uuid
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_label text := case p_kind
    when 'vocab' then '단어(VOCA)'
    when 'writing' then '어순 배열'
    when 'order' then '순서 배열'
    when 'grammar' then '어법 선택'
    else '문장 배열'
  end;
begin
  insert into public.notifications (profile_id, kind, title, body, course_id, set_id)
  select e.profile_id,
         p_kind,
         '테스트가 업로드되었습니다',
         v_label || ' · ' || coalesce(p_week::text || '주차 · ', '') || p_set_title,
         p_course_id,
         p_set_id
  from public.enrollments e
  where e.course_id = p_course_id
    and e.profile_id is distinct from p_created_by;
end;
$$;

create trigger grammar_sets_notify
  after insert on public.grammar_sets
  for each row execute function public.notify_on_set_insert('grammar');


-- ===== 회차 구조(순서 배열과 같은 규칙) =====

create or replace function public.grammar_set_is_late(p_set uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(public.week_is_late(os.course_id, os.week), false)
  from public.grammar_sets os where os.id = p_set
$$;

create or replace function public.grammar_set_is_overdue(p_set uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(public.week_is_overdue(os.course_id, os.week), false)
  from public.grammar_sets os where os.id = p_set
$$;

create or replace function public.grammar_round_members(p_uid uuid, p_set uuid, p_round smallint)
returns setof uuid
language sql
stable
security definer
set search_path = public
as $$
  select q.id
  from public.grammar_questions q
  where q.grammar_set_id = p_set
    and (
      (p_round in (1, 3) or p_round >= 6)
      or (p_round = 2 and exists (
        select 1 from public.grammar_attempts a
        where a.profile_id = p_uid and a.question_id = q.id and a.round_no = 1
          and a.is_correct = false))
      or (p_round = 4 and exists (
        select 1 from public.grammar_attempts a
        where a.profile_id = p_uid and a.question_id = q.id and a.round_no = 3
          and a.is_correct = false))
      or (p_round = 5
        and exists (
          select 1 from public.grammar_attempts a
          where a.profile_id = p_uid and a.question_id = q.id and a.round_no = 1
            and a.is_correct = false)
        and exists (
          select 1 from public.grammar_attempts a
          where a.profile_id = p_uid and a.question_id = q.id and a.round_no = 3
            and a.is_correct = false))
    )
$$;

create or replace function public.grammar_round_state(p_uid uuid, p_set uuid, p_round smallint)
returns text
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_total integer;
  v_started integer;
  v_answered integer;
begin
  select count(*) into v_total from public.grammar_round_members(p_uid, p_set, p_round);

  select count(*), count(*) filter (where a.answered_at is not null)
  into v_started, v_answered
  from public.grammar_attempts a
  where a.profile_id = p_uid and a.grammar_set_id = p_set and a.round_no = p_round
    and a.question_id in (select public.grammar_round_members(p_uid, p_set, p_round));

  if v_started = 0 then
    return 'none';
  end if;
  if v_total > 0 and v_answered >= v_total then
    return 'completed';
  end if;
  return 'in_progress';
end;
$$;

create or replace function public.grammar_next_round(p_uid uuid, p_set uuid)
returns smallint
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  r smallint;
begin
  for r in 1..5 loop
    if public.grammar_round_state(p_uid, p_set, r::smallint) = 'in_progress' then
      return null;
    end if;
  end loop;

  if public.grammar_round_state(p_uid, p_set, 1::smallint) = 'none' then
    return 1;
  end if;
  if public.grammar_round_state(p_uid, p_set, 2::smallint) = 'none'
     and exists (select 1 from public.grammar_round_members(p_uid, p_set, 2::smallint)) then
    return 2;
  end if;
  if public.grammar_round_state(p_uid, p_set, 3::smallint) = 'none' then
    return 3;
  end if;
  if public.grammar_round_state(p_uid, p_set, 4::smallint) = 'none'
     and exists (select 1 from public.grammar_round_members(p_uid, p_set, 4::smallint)) then
    return 4;
  end if;
  if public.grammar_round_state(p_uid, p_set, 5::smallint) = 'none'
     and exists (select 1 from public.grammar_round_members(p_uid, p_set, 5::smallint)) then
    return 5;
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
  select coalesce(
    (select r::smallint from generate_series(1, 5) r
     where public.grammar_round_state(p_uid, p_set, r::smallint) = 'in_progress'
     limit 1),
    public.grammar_next_round(p_uid, p_set)
  )
$$;

create or replace function public.grammar_round_flags(p_uid uuid, p_set uuid, p_round smallint)
returns table (is_late boolean, is_overdue boolean)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_parent smallint := case when p_round in (1, 2) then 1 else 3 end;
  v_late boolean;
  v_overdue boolean;
begin
  -- 복습은 지각/기한 초과로 표시하지 않는다.
  if p_round >= 6 then
    return query select false, false;
    return;
  end if;

  select a.is_late, a.is_overdue into v_late, v_overdue
  from public.grammar_attempts a
  where a.profile_id = p_uid and a.grammar_set_id = p_set and a.round_no = v_parent
  order by a.started_at
  limit 1;
  if not found then
    v_late := public.grammar_set_is_late(p_set);
    v_overdue := public.grammar_set_is_overdue(p_set);
  end if;
  return query select coalesce(v_late, false), coalesce(v_overdue, false);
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
  select count(*) into v_total from public.grammar_round_members(p_uid, p_set, p_round);

  select count(*) filter (where a.answered_at is not null), count(*) filter (where a.is_correct)
  into v_answered, v_correct
  from public.grammar_attempts a
  where a.profile_id = p_uid and a.grammar_set_id = p_set and a.round_no = p_round
    and a.question_id in (select public.grammar_round_members(p_uid, p_set, p_round));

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
  v_done boolean := (v_r3 ->> 'completed')::boolean;
begin
  return jsonb_build_object(
    'completed', v_done,
    'first_score', v_first,
    'final_score', v_final,
    'score', case when v_done then round(coalesce(v_first, 0) * 0.4 + v_final * 0.6) end,
    'correct', case when v_done then (v_r3 ->> 'correct')::int end,
    'total', (v_r3 ->> 'total')::int,
    'answered', (
      select count(*) from public.grammar_attempts a
      where a.profile_id = p_uid and a.grammar_set_id = p_set and a.answered_at is not null),
    'completed_at', case when v_done then (
      select max(a.answered_at) from public.grammar_attempts a
      where a.profile_id = p_uid and a.grammar_set_id = p_set and a.round_no = 3) end,
    'is_late', coalesce((
      select bool_or(a.is_late) from public.grammar_attempts a
      where a.profile_id = p_uid and a.grammar_set_id = p_set and a.round_no in (1, 3)), false),
    'is_overdue', coalesce((
      select bool_or(a.is_overdue) from public.grammar_attempts a
      where a.profile_id = p_uid and a.grammar_set_id = p_set and a.round_no in (1, 3)), false)
  );
end;
$$;

create or replace function public.grammar_after_answer(p_uid uuid, p_set uuid, p_round smallint)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_sum jsonb := public.grammar_round_summary(p_uid, p_set, p_round);
  v_all jsonb;
  v_title text;
begin
  if not (v_sum ->> 'completed')::boolean then
    return false;
  end if;

  if p_round = 3 then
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

create or replace function public.grammar_review_round(p_uid uuid, p_set uuid)
returns smallint
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_latest smallint;
  r smallint;
begin
  if public.grammar_round_state(p_uid, p_set, 3::smallint) <> 'completed'
     or public.grammar_next_round(p_uid, p_set) is not null then
    return null;
  end if;
  for r in 1..5 loop
    if public.grammar_round_state(p_uid, p_set, r::smallint) = 'in_progress' then
      return null;
    end if;
  end loop;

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

create or replace function public.grammar_review_state(p_uid uuid, p_set uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_round smallint := public.grammar_review_round(p_uid, p_set);
  v_count integer := 0;
  v_last smallint;
  rn smallint;
begin
  for rn in
    select distinct a.round_no from public.grammar_attempts a
    where a.profile_id = p_uid and a.grammar_set_id = p_set and a.round_no >= 6
    order by 1
  loop
    if public.grammar_round_state(p_uid, p_set, rn) = 'completed' then
      v_count := v_count + 1;
      v_last := rn;
    end if;
  end loop;

  return jsonb_build_object(
    'available', v_round is not null,
    'round_no', v_round,
    'in_progress', v_round is not null
      and public.grammar_round_state(p_uid, p_set, v_round) = 'in_progress',
    'count', v_count,
    'last_score', case when v_last is not null
      then public.grammar_round_summary(p_uid, p_set, v_last) -> 'score' end
  );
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
  r smallint;
  v_first numeric;
  v_final numeric;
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

  for r in 1..5 loop
    v_state := public.grammar_round_state(v_uid, p_set_id, r::smallint);
    continue when v_state = 'none';
    v_sum := public.grammar_round_summary(v_uid, p_set_id, r::smallint);
    select * into v_flags from public.grammar_round_flags(v_uid, p_set_id, r::smallint);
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

  v_first := (public.grammar_round_summary(v_uid, p_set_id, 1::smallint) ->> 'score')::numeric;
  v_final := (public.grammar_round_summary(v_uid, p_set_id, 3::smallint) ->> 'score')::numeric;

  return jsonb_build_object(
    'rounds', v_rounds,
    'next_round', public.grammar_next_round(v_uid, p_set_id),
    'review', public.grammar_review_state(v_uid, p_set_id),
    'is_late', public.grammar_set_is_late(p_set_id),
    'is_overdue', public.grammar_set_is_overdue(p_set_id),
    'first_score', v_first,
    'final_score', v_final,
    'total_score', case when v_final is not null
      then round(coalesce(v_first, 0) * 0.4 + v_final * 0.6) end
  );
end;
$$;

create or replace function public.get_grammar_overview()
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
        'id', s.id,
        'title', s.title,
        'week', s.week,
        'course_id', s.course_id,
        'total', (select count(*) from public.grammar_questions q where q.grammar_set_id = s.id),
        'answered', (sm ->> 'answered')::int,
        'completed', (sm ->> 'completed')::boolean,
        'score', sm -> 'score',
        'correct', sm -> 'correct',
        'first_score', sm -> 'first_score',
        'final_score', sm -> 'final_score',
        'completed_at', sm -> 'completed_at',
        'is_late', (sm ->> 'is_late')::boolean,
        'is_overdue', (sm ->> 'is_overdue')::boolean
      )
      order by s.week nulls last, s.created_at
    )
    from public.grammar_sets s
    cross join lateral (select public.grammar_set_summary(v_uid, s.id) as sm) x
    where not s.is_hidden and public.is_course_member(s.course_id)
  ), '[]'::jsonb);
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

  if public.grammar_round_state(v_uid, p_set_id, p_round) <> 'in_progress' then
    return jsonb_build_object('forfeited', false);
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

-- ---------------------------------------------------------------------
-- 학생에게 내려줄 문제 모양. 정답 위치와 해설은 답한 뒤에만 포함한다. 내부용.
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
    'time_limit_seconds', 10,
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

-- ---------------------------------------------------------------------
-- 한 문제 풀이 시작(또는 이어하기). 처음이면 보기 2개의 좌우 위치를 섞어 저장한다.
-- 같은 문제를 다시 열면 저장된 보기와 시작 시각을 그대로 돌려준다.
-- ---------------------------------------------------------------------
create or replace function public.start_grammar_attempt(p_question_id uuid, p_round smallint)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_q public.grammar_questions%rowtype;
  v_attempt_id uuid;
  v_answer_first boolean;
  v_flags record;
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;

  select q.* into v_q
  from public.grammar_questions q
  join public.grammar_sets gs on gs.id = q.grammar_set_id
  where q.id = p_question_id
    and not gs.is_hidden
    and public.is_course_member(gs.course_id);
  if not found then
    raise exception 'question not available';
  end if;

  if p_round is null or p_round < 1 then
    raise exception 'invalid round';
  end if;
  if not exists (
    select 1 from public.grammar_round_members(v_uid, v_q.grammar_set_id, p_round) m
    where m = p_question_id
  ) then
    raise exception 'question not in round';
  end if;
  if public.grammar_round_state(v_uid, v_q.grammar_set_id, p_round) = 'none'
     and p_round is distinct from public.grammar_next_round(v_uid, v_q.grammar_set_id)
     and p_round is distinct from public.grammar_review_round(v_uid, v_q.grammar_set_id) then
    raise exception 'round not available';
  end if;

  select id into v_attempt_id
  from public.grammar_attempts
  where profile_id = v_uid and question_id = p_question_id and round_no = p_round;

  if v_attempt_id is null then
    v_answer_first := random() < 0.5;
    select * into v_flags from public.grammar_round_flags(v_uid, v_q.grammar_set_id, p_round);

    insert into public.grammar_attempts
      (profile_id, question_id, grammar_set_id, round_no, options, correct_index,
       is_late, is_overdue)
    values
      (v_uid, p_question_id, v_q.grammar_set_id, p_round,
       case when v_answer_first
         then jsonb_build_array(v_q.answer, v_q.distractor)
         else jsonb_build_array(v_q.distractor, v_q.answer) end,
       case when v_answer_first then 0 else 1 end,
       v_flags.is_late, v_flags.is_overdue)
    returning id into v_attempt_id;
  end if;

  return public.grammar_attempt_payload(v_attempt_id);
end;
$$;

-- ---------------------------------------------------------------------
-- 답 제출. p_selected_index가 null이면 시간 초과(오답)다. 문제를 연 뒤 13초가
-- 지나 들어온 답도 시간 초과로 본다.
-- ---------------------------------------------------------------------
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

    v_timed_out := p_selected_index is null
      or now() - v_a.started_at > interval '13 seconds';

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

-- ---------------------------------------------------------------------
-- 회차 진행 상황. 문제 순서는 학생·회차마다 다르게 섞되, 같은 회차를 다시 열면
-- 같은 순서가 나오도록 해시로 정한다.
-- ---------------------------------------------------------------------
create or replace function public.get_grammar_set_progress(p_set_id uuid, p_round smallint default null)
returns jsonb
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_uid uuid := auth.uid();
  v_set public.grammar_sets%rowtype;
  v_round smallint;
  v_questions jsonb;
  v_sum jsonb;
  v_flags record;
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;

  select * into v_set
  from public.grammar_sets s
  where s.id = p_set_id and not s.is_hidden and public.is_course_member(s.course_id);
  if not found then
    raise exception 'set not available';
  end if;

  v_round := coalesce(p_round, public.grammar_current_round(v_uid, p_set_id), 3::smallint);

  if public.grammar_round_state(v_uid, p_set_id, v_round) = 'none'
     and v_round is distinct from public.grammar_next_round(v_uid, p_set_id)
     and v_round is distinct from public.grammar_review_round(v_uid, p_set_id) then
    raise exception 'round not available';
  end if;

  select coalesce(jsonb_agg(
    jsonb_build_object(
      'question_id', q.id,
      'order_no', q.order_no,
      'attempt_id', a.id,
      'answered', a.answered_at is not null,
      'is_correct', a.is_correct
    ) order by md5(q.id::text || v_round::text || v_uid::text)
  ), '[]'::jsonb)
  into v_questions
  from public.grammar_questions q
  left join public.grammar_attempts a
    on a.question_id = q.id and a.profile_id = v_uid and a.round_no = v_round
  where q.grammar_set_id = p_set_id
    and q.id in (select public.grammar_round_members(v_uid, p_set_id, v_round));

  v_sum := public.grammar_round_summary(v_uid, p_set_id, v_round);
  select * into v_flags from public.grammar_round_flags(v_uid, p_set_id, v_round);

  return jsonb_build_object(
    'title', v_set.title,
    'week', v_set.week,
    'round_no', v_round,
    'questions', v_questions,
    'total', (v_sum ->> 'total')::int,
    'answered', (v_sum ->> 'answered')::int,
    'correct', (v_sum ->> 'correct')::int,
    'completed', (v_sum ->> 'completed')::boolean,
    'score', v_sum -> 'score',
    'is_late', coalesce(v_flags.is_late, false),
    'is_overdue', coalesce(v_flags.is_overdue, false)
  );
end;
$$;

-- ---------------------------------------------------------------------
-- 암기(어법 원문) 화면용: 정답 표현을 강조할 수 있게 앞/정답/뒤로 나눠 준다.
-- ---------------------------------------------------------------------
create or replace function public.get_grammar_memorize(p_set_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_uid uuid := auth.uid();
  v_result jsonb;
begin
  if v_uid is null then
    raise exception 'authentication required';
  end if;

  select jsonb_build_object(
    'title', s.title,
    'questions', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'order_no', q.order_no,
          'before', substr(q.sentence, 1, q.blank_start),
          'answer', substr(q.sentence, q.blank_start + 1, q.blank_end - q.blank_start),
          'after', substr(q.sentence, q.blank_end + 1),
          'explanation', q.explanation
        )
        order by q.order_no
      )
      from public.grammar_questions q
      where q.grammar_set_id = s.id
    ), '[]'::jsonb)
  ) into v_result
  from public.grammar_sets s
  where s.id = p_set_id
    and (s.created_by = v_uid
         or (not s.is_hidden and public.is_course_member(s.course_id)));

  if v_result is null then
    raise exception 'grammar set not found';
  end if;
  return v_result;
end;
$$;

-- ===== 이번 주 할 일에 어법 선택 추가 =====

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
                when exists (select 1 from public.vocab_test_attempts a
                  where a.profile_id = v_uid and a.vocab_set_id = vs.id
                    and a.round_no = 3 and a.status = 'completed') then 'completed'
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
                when public.writing_round_state(v_uid, ws.id, 3::smallint) = 'completed' then 'completed'
                when exists (select 1 from public.writing_attempts a
                  where a.profile_id = v_uid and a.writing_set_id = ws.id) then 'in_progress'
                else 'not_started'
              end
            from public.writing_sets ws
            where ws.course_id = c.id and not ws.is_hidden
            union all
            select 'order'::text, os.id, os.title, os.week,
              case
                when public.order_round_state(v_uid, os.id, 3::smallint) = 'completed' then 'completed'
                when exists (select 1 from public.order_attempts a
                  where a.profile_id = v_uid and a.order_set_id = os.id) then 'in_progress'
                else 'not_started'
              end
            from public.order_sets os
            where os.course_id = c.id and not os.is_hidden
            union all
            select 'sentence'::text, ss.id, ss.title, ss.week,
              case
                when public.sentence_round_state(v_uid, ss.id, 3::smallint) = 'completed' then 'completed'
                when exists (select 1 from public.sentence_attempts a
                  where a.profile_id = v_uid and a.sentence_set_id = ss.id) then 'in_progress'
                else 'not_started'
              end
            from public.sentence_sets ss
            where ss.course_id = c.id and not ss.is_hidden
            union all
            select 'grammar'::text, gs.id, gs.title, gs.week,
              case
                when public.grammar_round_state(v_uid, gs.id, 3::smallint) = 'completed' then 'completed'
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

-- ===== 강사용 학습 결과: 어순/순서/문장 배열·어법 선택의 회차별 점수 =====
-- 웹 서버(서비스 롤)에서만 부른다. 회차별 점수는 학생용 함수와 같은 규칙
-- ({kind}_round_summary)으로 계산하고, 끝낸 회차만 돌려준다.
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
      for r in 1..5 loop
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

revoke all on function public.staff_round_scores(text, uuid[], uuid[]) from public, anon, authenticated;
grant execute on function public.staff_round_scores(text, uuid[], uuid[]) to service_role;
