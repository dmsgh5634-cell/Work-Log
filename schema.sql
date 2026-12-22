-- ============================================================
-- 4조 2교대 근무시간·대근·64시간 한도 관리 웹앱 · Supabase 스키마
-- 프로젝트: ywtspnwrppcvnrqmiowo
-- 사용법: Supabase Dashboard → SQL Editor → New query → 전체 붙여넣고 Run (1회)
-- 이 스크립트는 여러 번 실행해도 안전합니다 (idempotent).
-- ============================================================

-- 1) 앱 설정 (공용 입장 비밀번호 해시 등)
--    * 비밀번호는 평문이 아니라 SHA-256 해시값만 저장합니다.
--    * share_password_hash 기본값은 초기 공용 입장 코드의 SHA-256 해시입니다.
create table if not exists public.app_config (
  key text primary key,
  value text not null default '',
  updated_at timestamptz not null default now(),
  updated_by text not null default ''
);

--    * 이미 app_config 행이 있는 기존 프로젝트에서는 do nothing 으로 기존 값을 덮어쓰지 않습니다
--      (앱 설정 탭에서 바꾼 비밀번호 보존). 초기 해시는 빈 프로젝트에서 최초 실행할 때 들어갑니다.
insert into public.app_config (key, value) values
  ('share_password_hash', '0930901f3ec11b7af160614b25ab3412b29f3f6ca44332e82a29ba23e2b67fe3')
on conflict (key) do nothing;

-- 2) 인원 (조별 명단)
create table if not exists public.shift_members (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(trim(name)) between 1 and 30),
  team int not null check (team between 1 and 4),
  sort_order int not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists idx_shift_members_team on public.shift_members(team, sort_order);

-- 초기 명단 24명 (엑셀 참고 이미지 그대로)
insert into public.shift_members (id, name, team, sort_order) values
  ('00000000-0000-0000-0000-000000000101', '이호준', 1, 1),
  ('00000000-0000-0000-0000-000000000102', '박준우', 1, 2),
  ('00000000-0000-0000-0000-000000000103', '박선호', 1, 3),
  ('00000000-0000-0000-0000-000000000104', '이은호', 1, 4),
  ('00000000-0000-0000-0000-000000000105', '이종칠', 1, 5),
  ('00000000-0000-0000-0000-000000000106', '신성욱', 1, 6),
  ('00000000-0000-0000-0000-000000000201', '송준호', 2, 1),
  ('00000000-0000-0000-0000-000000000202', '이수현', 2, 2),
  ('00000000-0000-0000-0000-000000000203', '배진현', 2, 3),
  ('00000000-0000-0000-0000-000000000204', '배영대', 2, 4),
  ('00000000-0000-0000-0000-000000000205', '이경호', 2, 5),
  ('00000000-0000-0000-0000-000000000206', '이상목', 2, 6),
  ('00000000-0000-0000-0000-000000000301', '한이삭', 3, 1),
  ('00000000-0000-0000-0000-000000000302', '최인규', 3, 2),
  ('00000000-0000-0000-0000-000000000303', '최재영', 3, 3),
  ('00000000-0000-0000-0000-000000000304', '최규석', 3, 4),
  ('00000000-0000-0000-0000-000000000305', '김재업', 3, 5),
  ('00000000-0000-0000-0000-000000000306', '김현필', 3, 6),
  ('00000000-0000-0000-0000-000000000401', '김기동', 4, 1),
  ('00000000-0000-0000-0000-000000000402', '이도열', 4, 2),
  ('00000000-0000-0000-0000-000000000403', '김흥준', 4, 3),
  ('00000000-0000-0000-0000-000000000404', '이제혁', 4, 4),
  ('00000000-0000-0000-0000-000000000405', '김성민', 4, 5),
  ('00000000-0000-0000-0000-000000000406', '박종원', 4, 6)
on conflict (id) do nothing;

-- 3) 날짜별 예외 근무시간 (기본 8일 사이클 위에 덮어쓰는 값 · 대근/조퇴/연차/메모)
--    기본값과 같은 값은 저장하지 않으며, 행이 있으면 그 날짜만 기본 사이클 대신 이 값을 씁니다.
--    전월 이월(예: 2026-11-29, 2026-11-30)도 같은 테이블에 날짜로 저장합니다.
create table if not exists public.shift_overrides (
  id uuid primary key default gen_random_uuid(),
  member_id uuid not null references public.shift_members(id) on delete cascade,
  work_date date not null,
  hours numeric(4,1) not null check (hours >= 0 and hours <= 24),
  kind text not null default '' check (kind in ('', '대근', '조퇴', '연차', '기타')),
  memo text not null default '',
  updated_at timestamptz not null default now(),
  updated_by text not null default '',
  unique (member_id, work_date)
);

create index if not exists idx_shift_overrides_date on public.shift_overrides(work_date);

-- 4) 수정 이력 (누가 언제 누구의 몇 일 시간을 몇 h → 몇 h로 바꿨는지)
create table if not exists public.shift_audit_logs (
  id bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  actor text not null default '',
  action text not null default '',
  member_name text not null default '',
  work_date date,
  old_value text not null default '',
  new_value text not null default '',
  note text not null default ''
);

create index if not exists idx_shift_audit_logs_created on public.shift_audit_logs(created_at desc);

-- 5) 권한 & RLS (현장 공용 비밀번호 게이트 방식 — Safelist / List_safeteam 과 동일)
grant usage on schema public to anon, authenticated;
grant select, insert, update, delete on public.app_config to anon, authenticated;
grant select, insert, update, delete on public.shift_members to anon, authenticated;
grant select, insert, update, delete on public.shift_overrides to anon, authenticated;
grant select, insert, update, delete on public.shift_audit_logs to anon, authenticated;
grant usage, select on all sequences in schema public to anon, authenticated;

alter table public.app_config enable row level security;
alter table public.shift_members enable row level security;
alter table public.shift_overrides enable row level security;
alter table public.shift_audit_logs enable row level security;

drop policy if exists shift_app_config_all on public.app_config;
create policy shift_app_config_all on public.app_config
  for all using (true) with check (true);

drop policy if exists shift_members_all on public.shift_members;
create policy shift_members_all on public.shift_members
  for all using (true) with check (true);

drop policy if exists shift_overrides_all on public.shift_overrides;
create policy shift_overrides_all on public.shift_overrides
  for all using (true) with check (true);

drop policy if exists shift_audit_logs_all on public.shift_audit_logs;
create policy shift_audit_logs_all on public.shift_audit_logs
  for all using (true) with check (true);

-- 6) Realtime 게시 (실시간 동기화 보조 — 앱은 10초 폴링도 함께 사용)
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'shift_members') then
      alter publication supabase_realtime add table public.shift_members;
    end if;
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'shift_overrides') then
      alter publication supabase_realtime add table public.shift_overrides;
    end if;
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'shift_audit_logs') then
      alter publication supabase_realtime add table public.shift_audit_logs;
    end if;
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'app_config') then
      alter publication supabase_realtime add table public.app_config;
    end if;
  end if;
end $$;
