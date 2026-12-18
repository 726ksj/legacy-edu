-- get_weekly_tasks 속도 개선 (결과는 이전과 같다).
--
-- 이전: 강좌의 모든 세트(전 주차)에 대해 완료 여부(*_set_done, 안에서 회차 요약 2번씩)를 먼저
--       계산한 뒤 보여 줄 주차만 걸렀고, course_current_week도 행마다 다시 불렀다.
--       앱은 홈에 들어올 때마다, 앱을 켤 때마다 이 함수를 부른다.
-- 이후: 강좌의 현재 주차를 한 번만 구하고, 보여 줄 주차(현재 주차·이전 주차·주차 없음)의
--       세트만 골라서 그 세트에 대해서만 완료 여부를 계산한다.
--
-- 보여 주는 규칙(이전과 동일):
--   - 시작일이 없는 강좌(현재 주차 null): 모든 세트
--   - 시작 전(현재 주차 < 1): 없음
--   - 그 외: 주차 없는 세트, 이번 주 세트, 지난 주 세트 중 아직 끝내지 못한 것
--   - 단어 세트는 숨김이 아니어야 한다(수강생이므로 is_vocab_set_assigned와 같은 조건).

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
        'current_week', c.cw,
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
            select s.kind, s.id, s.title, s.week, st.status
            from (
              -- 보여 줄 주차의 세트만 남긴다(offset 0: 이 거름이 상태 계산보다 먼저 일어나게 한다).
              select * from (
                select 'vocab'::text as kind, vs.id, vs.title, vs.week
                from public.vocab_sets vs
                join public.vocab_assignments va on va.vocab_set_id = vs.id and va.course_id = c.id
                where not vs.is_hidden
                union all
                select 'writing'::text, ws.id, ws.title, ws.week
                from public.writing_sets ws
                where ws.course_id = c.id and not ws.is_hidden
                union all
                select 'order'::text, os.id, os.title, os.week
                from public.order_sets os
                where os.course_id = c.id and not os.is_hidden
                union all
                select 'sentence'::text, ss.id, ss.title, ss.week
                from public.sentence_sets ss
                where ss.course_id = c.id and not ss.is_hidden
                union all
                select 'grammar'::text, gs.id, gs.title, gs.week
                from public.grammar_sets gs
                where gs.course_id = c.id and not gs.is_hidden
              ) u
              where c.cw is null or (c.cw >= 1 and (u.week is null or u.week <= c.cw))
              offset 0
            ) s
            cross join lateral (
              select case
                when s.kind = 'vocab' then
                  case
                    when public.vocab_set_done(v_uid, s.id) then 'completed'
                    when exists (select 1 from public.vocab_test_attempts a
                      where a.profile_id = v_uid and a.vocab_set_id = s.id) then 'in_progress'
                    else 'not_started'
                  end
                when s.kind = 'writing' then
                  case
                    when public.writing_set_done(v_uid, s.id) then 'completed'
                    when exists (select 1 from public.writing_attempts a
                      where a.profile_id = v_uid and a.writing_set_id = s.id) then 'in_progress'
                    else 'not_started'
                  end
                when s.kind = 'order' then
                  case
                    when public.order_set_done(v_uid, s.id) then 'completed'
                    when exists (select 1 from public.order_attempts a
                      where a.profile_id = v_uid and a.order_set_id = s.id) then 'in_progress'
                    else 'not_started'
                  end
                when s.kind = 'sentence' then
                  case
                    when public.sentence_set_done(v_uid, s.id) then 'completed'
                    when exists (select 1 from public.sentence_attempts a
                      where a.profile_id = v_uid and a.sentence_set_id = s.id) then 'in_progress'
                    else 'not_started'
                  end
                else
                  case
                    when public.grammar_set_done(v_uid, s.id) then 'completed'
                    when exists (select 1 from public.grammar_attempts a
                      where a.profile_id = v_uid and a.grammar_set_id = s.id) then 'in_progress'
                    else 'not_started'
                  end
              end as status
            ) st
          ) t
          -- 지난 주 세트는 아직 끝내지 못한 것만.
          where c.cw is null or t.week is null or t.week = c.cw or t.status <> 'completed'
        ), '[]'::jsonb)
      )
      order by c.title
    )
    from (
      select c0.id, c0.title, c0.subject, c0.start_date, c0.total_weeks,
             public.course_current_week(c0.id) as cw
      from public.courses c0
      where exists (
        select 1 from public.enrollments e
        where e.course_id = c0.id and e.profile_id = v_uid
      )
    ) c
  ), '[]'::jsonb);
end;
$$;
