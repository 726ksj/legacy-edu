-- 어순·순서·문장 배열, 어법 선택의 암기: 나만의 암기 저장과 암기 연습.
--   1) my_memorize_items: 학생이 "나만의 암기"에 저장한 문장·문제
--   2) 암기 함수가 문제 id(어법은 오답 보기도)를 함께 돌려준다. 그 밖의 동작은 이전과 같다.

create table public.my_memorize_items (
  profile_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null check (kind in ('writing', 'order', 'sentence', 'grammar')),
  set_id uuid not null,
  -- 어순 배열은 writing_sentences.id, 나머지는 {kind}_questions.id
  item_id uuid not null,
  created_at timestamptz not null default now(),
  primary key (profile_id, item_id)
);

create index my_memorize_items_profile_set_idx
  on public.my_memorize_items (profile_id, set_id);

alter table public.my_memorize_items enable row level security;

create policy "my_memorize_items_select_own" on public.my_memorize_items
  for select using (profile_id = auth.uid());

create policy "my_memorize_items_insert_own" on public.my_memorize_items
  for insert with check (profile_id = auth.uid());

create policy "my_memorize_items_delete_own" on public.my_memorize_items
  for delete using (profile_id = auth.uid());

-- 로그인한 사용자만, 읽기·담기·빼기만 할 수 있다(수정은 없다).
revoke all on table public.my_memorize_items from anon, authenticated;
grant select, insert, delete on table public.my_memorize_items to authenticated;

create or replace function public.get_order_memorize(p_set_id uuid)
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
          'id', q.id,
          'order_no', q.order_no,
          'intro', q.intro,
          'parts', jsonb_build_array(q.part1, q.part2, q.part3)
        )
        order by q.order_no
      )
      from public.order_questions q
      where q.order_set_id = s.id
    ), '[]'::jsonb)
  ) into v_result
  from public.order_sets s
  where s.id = p_set_id
    and (s.created_by = v_uid
         or (not s.is_hidden and public.is_course_member(s.course_id)));

  if v_result is null then
    raise exception 'order set not found';
  end if;
  return v_result;
end;
$$;

create or replace function public.get_sentence_memorize(p_set_id uuid)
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
          'id', q.id,
          'order_no', q.order_no,
          'intro', q.intro,
          'sentences', q.sentences
        )
        order by q.order_no
      )
      from public.sentence_questions q
      where q.sentence_set_id = s.id
    ), '[]'::jsonb)
  ) into v_result
  from public.sentence_sets s
  where s.id = p_set_id
    and (s.created_by = v_uid
         or (not s.is_hidden and public.is_course_member(s.course_id)));

  if v_result is null then
    raise exception 'sentence set not found';
  end if;
  return v_result;
end;
$$;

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
          'id', q.id,
          'order_no', q.order_no,
          'before', substr(q.sentence, 1, q.blank_start),
          'answer', substr(q.sentence, q.blank_start + 1, q.blank_end - q.blank_start),
          'after', substr(q.sentence, q.blank_end + 1),
          'explanation', q.explanation,
          -- 암기 연습의 오답 보기
          'distractor', q.distractor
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
