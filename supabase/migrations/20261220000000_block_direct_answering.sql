-- 시험 중에 정답을 알아낼 수 없게 한다.
-- 아래 함수들은 답을 채점하고 정답을 바로 돌려준다. 이제 앱은 답을 저장만 하고
-- (save_test_answer) 제출할 때 forfeit 함수가 채점하므로, 로그인한 사용자가 직접 부르지 못하게 한다.
-- forfeit 함수는 security definer라서 계속 부를 수 있다.

revoke execute on function public.answer_vocab_question(uuid, integer, integer)
  from public, anon, authenticated;
revoke execute on function public.answer_order_question(uuid, integer)
  from public, anon, authenticated;
revoke execute on function public.answer_sentence_question(uuid, integer[])
  from public, anon, authenticated;
revoke execute on function public.answer_grammar_question(uuid, integer)
  from public, anon, authenticated;
revoke execute on function public.submit_writing_attempt(uuid, integer[])
  from public, anon, authenticated;
