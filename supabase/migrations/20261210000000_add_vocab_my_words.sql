-- 나만의 암기(단어). 학생이 단어장 보기에서 모르는 단어, 잘 안 외워질 것 같은 단어를
-- 골라 담아 두면, 그 단어들만 따로 모아 외울 수 있다.
--
--  - 학생 한 명이 단어 하나를 한 번만 담는다(profile_id + word_id가 기본 키).
--  - 단어장이나 단어가 지워지면 담아 둔 기록도 같이 지워진다.
--  - 담기·빼기는 본인 것만 앱에서 바로 한다. 점수나 오답노트와는 관계가 없다.
--  - 담을 수 있는 단어는 로그인한 학생이 볼 수 있는 단어장의 단어뿐이다(vocab_words의
--    읽기 권한을 그대로 따른다).

create table public.vocab_my_words (
  profile_id uuid not null references public.profiles(id) on delete cascade,
  word_id uuid not null references public.vocab_words(id) on delete cascade,
  vocab_set_id uuid not null references public.vocab_sets(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (profile_id, word_id)
);

-- 단어장 하나에서 담아 둔 단어를 한꺼번에 읽을 때 쓴다.
create index vocab_my_words_profile_set_idx
  on public.vocab_my_words (profile_id, vocab_set_id);

alter table public.vocab_my_words enable row level security;

create policy "vocab_my_words_select_own" on public.vocab_my_words
  for select using (profile_id = auth.uid());

-- 담을 때는 본인 행이어야 하고, 단어가 그 단어장의 단어여야 한다.
create policy "vocab_my_words_insert_own" on public.vocab_my_words
  for insert with check (
    profile_id = auth.uid()
    and exists (
      select 1 from public.vocab_words w
      where w.id = vocab_my_words.word_id and w.vocab_set_id = vocab_my_words.vocab_set_id
    )
  );

create policy "vocab_my_words_delete_own" on public.vocab_my_words
  for delete using (profile_id = auth.uid());

-- 로그인한 사용자만, 읽기·담기·빼기만 할 수 있다(수정은 없다).
revoke all on table public.vocab_my_words from anon, authenticated;
grant select, insert, delete on table public.vocab_my_words to authenticated;
