-- 단어 오답노트: 단어마다 "내가 가장 최근에 고른 오답"과 정답을 알려 주는 조회 함수.
--   - 오답노트에 남은(active) 단어 각각에 대해, 시험·재시험(회차 1~5)에서 그 단어를 가장 최근에
--     틀린 문제의 보기 중 내가 고른 것과 정답을 돌려준다. 복습 회차(6 이상)는 오답노트에 반영되지 않으므로 제외한다.
--   - 시간 초과(선택 번호 -1 또는 선택 없음)로 틀렸으면 selected_choice는 null이고 timed_out이 true다.
--   - 학생 본인의 기록만 읽는다. 반환: [{ word_id, selected_choice, correct_choice, timed_out }]

create or replace function public.list_wrong_note_answers()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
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
      and n.status = 'active'
  ), '[]'::jsonb);
end;
$$;

revoke all on function public.list_wrong_note_answers() from public;
grant execute on function public.list_wrong_note_answers() to authenticated;
