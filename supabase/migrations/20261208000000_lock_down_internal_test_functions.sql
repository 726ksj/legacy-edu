-- 시험용 내부 함수 잠그기.
--
-- 아래 함수들은 다른 DB 함수(SECURITY DEFINER) 안에서만 쓰는 내부용인데, Supabase는
-- public 스키마 함수에 기본으로 anon/authenticated 실행 권한을 주기 때문에 앱에서
-- supabase.rpc("order_round_summary", { p_uid: 다른학생id, ... })처럼 직접 부를 수 있었다.
-- 그러면 다음이 가능했다.
--  - *_round_summary / *_set_summary: 다른 학생의 점수·정답 수 조회
--  - *_after_answer, vocab_record_final_result: 다른 학생 이름으로 성적표(score_reports) 기록
--  - notify_course_test_uploaded: 아무 강좌 수강생에게 가짜 알림 보내기
--  - *_attempt_payload: 다른 학생의 풀이 내용 조회
--
-- 학생 앱과 웹은 이 함수들을 직접 부르지 않는다(공개 RPC인 get_*/start_*/answer_*/forfeit_*
-- 만 부른다). 공개 RPC는 SECURITY DEFINER라 소유자 권한으로 내부 함수를 부르므로, 실행
-- 권한을 거둬도 그대로 동작한다. RLS 정책에서 쓰는 함수(is_course_member 등)는 건드리지 않는다.
--
-- 앞으로 이런 내부 함수를 새로 만들면 그 마이그레이션에서도 같은 revoke를 해야 한다.

do $$
declare
  v_fn regprocedure;
begin
  for v_fn in
    select p.oid::regprocedure
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and (
        p.proname ~ '^(grammar|order|sentence|writing|vocab)_(after_answer|attempt_payload|current_round|next_round|review_round|review_state|round_flags|round_members|round_state|round_summary|set_is_late|set_is_overdue|set_summary|record_final_result)$'
        or p.proname in (
          'week_end_date',
          'week_is_late',
          'week_is_overdue',
          'course_current_week',
          'notify_course_test_uploaded'
        )
      )
  loop
    execute format('revoke all on function %s from public, anon, authenticated', v_fn);
    execute format('grant execute on function %s to service_role', v_fn);
    raise notice 'locked down %', v_fn;
  end loop;
end;
$$;
