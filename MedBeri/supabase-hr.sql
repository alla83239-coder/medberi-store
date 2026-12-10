-- МёдБери: кадровый контур и персональные карточки работников.
-- Отдельная подсистема: не использует warehouse_users и не расширяет складские права.
-- ВАЖНО: перед внесением реальных ПДн проверьте размещение БД, требования 152-ФЗ,
-- договор обработки данных, резервное копирование, сроки хранения и доступы.
begin;

create table if not exists public.hr_users (
  user_id uuid primary key references auth.users(id) on delete cascade,
  role text not null check (role in ('owner','hr_admin','hr_manager','payroll','hr_viewer')),
  active boolean not null default true,
  created_at timestamptz not null default now()
);

create or replace function public.hr_can_access()
returns boolean language sql stable
set search_path = pg_catalog, public, pg_temp
as $$
  select exists(select 1 from public.hr_users u where u.user_id=auth.uid() and u.active);
$$;

create or replace function public.hr_can_manage()
returns boolean language sql stable
set search_path = pg_catalog, public, pg_temp
as $$
  select exists(select 1 from public.hr_users u where u.user_id=auth.uid()
    and u.active and u.role in ('owner','hr_admin','hr_manager'));
$$;

create or replace function public.hr_can_view_sensitive()
returns boolean language sql stable
set search_path = pg_catalog, public, pg_temp
as $$
  select exists(select 1 from public.hr_users u where u.user_id=auth.uid()
    and u.active and u.role in ('owner','hr_admin'));
$$;

create or replace function public.hr_can_payroll()
returns boolean language sql stable
set search_path = pg_catalog, public, pg_temp
as $$
  select exists(select 1 from public.hr_users u where u.user_id=auth.uid()
    and u.active and u.role in ('owner','hr_admin','payroll'));
$$;

revoke all on function public.hr_can_access() from public;
revoke all on function public.hr_can_manage() from public;
revoke all on function public.hr_can_view_sensitive() from public;
revoke all on function public.hr_can_payroll() from public;
grant execute on function public.hr_can_access(), public.hr_can_manage(),
  public.hr_can_view_sensitive(), public.hr_can_payroll() to authenticated;

create table if not exists public.hr_employees (
  id uuid primary key default gen_random_uuid(),
  personnel_no text unique,
  last_name text not null,
  first_name text not null,
  middle_name text,
  birth_date date,
  gender text check (gender in ('female','male','not_specified')),
  phone text,
  email text,
  department text,
  position text,
  employment_status text not null default 'active'
    check (employment_status in ('candidate','active','leave','terminated')),
  hire_date date,
  termination_date date,
  employment_type text check (employment_type in ('main','part_time','external_part_time','civil_contract')),
  work_location text,
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid references auth.users(id) on delete set null
);

create index if not exists hr_employees_name_idx
  on public.hr_employees(last_name,first_name,middle_name);
create index if not exists hr_employees_status_idx
  on public.hr_employees(employment_status);

-- Идентификационные и налоговые сведения вынесены из основной карточки.
-- Только owner/hr_admin могут читать и менять эту таблицу.
create table if not exists public.hr_employee_private (
  employee_id uuid primary key references public.hr_employees(id) on delete cascade,
  citizenship text,
  birth_place text,
  marital_status text check (marital_status in
    ('single','married','divorced','widowed','not_specified')),
  snils text,
  inn text,
  passport_series text,
  passport_number text,
  passport_issued_by text,
  passport_issue_date date,
  passport_department_code text,
  registration_address text,
  residence_address text,
  emergency_contact_name text,
  emergency_contact_relation text,
  emergency_contact_phone text,
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id) on delete set null
);

-- Дополнительные удостоверяющие/разрешительные документы: паспорт, загранпаспорт,
-- водительское удостоверение, миграционные документы, образование, медкнижка и др.
-- Сами сканы не хранятся в таблице: только метаданные и закрытый storage object key.
create table if not exists public.hr_employee_documents (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.hr_employees(id) on delete cascade,
  document_type text not null,
  document_name text not null,
  document_series text,
  document_number text,
  issued_by text,
  issue_date date,
  valid_until date,
  storage_object_key text,
  note text,
  created_at timestamptz not null default now(),
  created_by uuid references auth.users(id) on delete set null
);
create index if not exists hr_employee_documents_employee_idx
  on public.hr_employee_documents(employee_id);

create table if not exists public.hr_family_members (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.hr_employees(id) on delete cascade,
  relation text not null,
  full_name text not null,
  birth_date date,
  dependent boolean not null default false,
  note text,
  created_at timestamptz not null default now()
);
create index if not exists hr_family_members_employee_idx
  on public.hr_family_members(employee_id);

create table if not exists public.hr_employment_terms (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.hr_employees(id) on delete cascade,
  effective_from date not null,
  effective_to date,
  position text,
  department text,
  employment_type text,
  schedule text,
  pay_type text check (pay_type in ('salary','hourly','piecework','mixed')),
  salary_amount numeric(14,2) check (salary_amount is null or salary_amount >= 0),
  hourly_rate numeric(14,4) check (hourly_rate is null or hourly_rate >= 0),
  currency char(3) not null default 'RUB',
  basis_document text,
  created_at timestamptz not null default now(),
  created_by uuid references auth.users(id) on delete set null,
  check (effective_to is null or effective_to >= effective_from)
);
create index if not exists hr_employment_terms_employee_dates_idx
  on public.hr_employment_terms(employee_id,effective_from desc);

create table if not exists public.hr_audit_log (
  id bigint generated always as identity primary key,
  actor_id uuid references auth.users(id) on delete set null,
  employee_id uuid references public.hr_employees(id) on delete set null,
  action text not null,
  entity_type text not null,
  entity_id uuid,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

alter table public.hr_users enable row level security;
alter table public.hr_employees enable row level security;
alter table public.hr_employee_private enable row level security;
alter table public.hr_employee_documents enable row level security;
alter table public.hr_family_members enable row level security;
alter table public.hr_employment_terms enable row level security;
alter table public.hr_audit_log enable row level security;

drop policy if exists hr_users_self_read on public.hr_users;
create policy hr_users_self_read on public.hr_users
for select to authenticated using (user_id=auth.uid() and active);

drop policy if exists hr_employees_read on public.hr_employees;
create policy hr_employees_read on public.hr_employees
for select to authenticated using (public.hr_can_access());
drop policy if exists hr_employees_insert on public.hr_employees;
create policy hr_employees_insert on public.hr_employees
for insert to authenticated with check (public.hr_can_manage());
drop policy if exists hr_employees_update on public.hr_employees;
create policy hr_employees_update on public.hr_employees
for update to authenticated using (public.hr_can_manage()) with check (public.hr_can_manage());
drop policy if exists hr_employees_delete on public.hr_employees;
create policy hr_employees_delete on public.hr_employees
for delete to authenticated using (exists(select 1 from public.hr_users u
  where u.user_id=auth.uid() and u.active and u.role='owner'));

-- Sensitive identity fields and document/family registries are restricted.
drop policy if exists hr_private_read on public.hr_employee_private;
create policy hr_private_read on public.hr_employee_private
for select to authenticated using (public.hr_can_view_sensitive());
drop policy if exists hr_private_write on public.hr_employee_private;
create policy hr_private_write on public.hr_employee_private
for all to authenticated using (public.hr_can_view_sensitive())
with check (public.hr_can_view_sensitive());

drop policy if exists hr_documents_read on public.hr_employee_documents;
create policy hr_documents_read on public.hr_employee_documents
for select to authenticated using (public.hr_can_view_sensitive());
drop policy if exists hr_documents_write on public.hr_employee_documents;
create policy hr_documents_write on public.hr_employee_documents
for all to authenticated using (public.hr_can_view_sensitive())
with check (public.hr_can_view_sensitive());

drop policy if exists hr_family_read on public.hr_family_members;
create policy hr_family_read on public.hr_family_members
for select to authenticated using (public.hr_can_view_sensitive());
drop policy if exists hr_family_write on public.hr_family_members;
create policy hr_family_write on public.hr_family_members
for all to authenticated using (public.hr_can_view_sensitive())
with check (public.hr_can_view_sensitive());

drop policy if exists hr_terms_read on public.hr_employment_terms;
create policy hr_terms_read on public.hr_employment_terms
for select to authenticated using (public.hr_can_manage() or public.hr_can_payroll());
drop policy if exists hr_terms_write on public.hr_employment_terms;
create policy hr_terms_write on public.hr_employment_terms
for all to authenticated using (public.hr_can_manage())
with check (public.hr_can_manage());

drop policy if exists hr_audit_read on public.hr_audit_log;
create policy hr_audit_read on public.hr_audit_log
for select to authenticated using (public.hr_can_view_sensitive());

grant select on public.hr_users to authenticated;
grant select,insert,update,delete on public.hr_employees,
  public.hr_employment_terms to authenticated;
grant select,insert,update,delete on public.hr_employee_private,
  public.hr_employee_documents,public.hr_family_members to authenticated;
grant select on public.hr_audit_log to authenticated;
revoke insert,update,delete on public.hr_audit_log from authenticated;
revoke all on sequence public.hr_audit_log_id_seq from authenticated;

-- Append-only audit log.
create or replace function public.hr_reject_audit_mutation()
returns trigger language plpgsql
set search_path = pg_catalog, public, pg_temp
as $$
begin
  raise exception 'HR audit log is immutable';
end;
$$;
drop trigger if exists hr_audit_immutable on public.hr_audit_log;
create trigger hr_audit_immutable before update or delete on public.hr_audit_log
for each row execute function public.hr_reject_audit_mutation();


-- Автоматический аудит без копирования паспортных/налоговых значений в журнал.
-- В details сохраняются только имена изменённых полей, не сами персональные данные.
create or replace function public.hr_write_change_audit()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
declare
  v_old jsonb;
  v_new jsonb;
  v_employee_id uuid;
  v_entity_id uuid;
  v_changed text[] := array[]::text[];
  v_key text;
begin
  if TG_OP <> 'INSERT' then v_old := to_jsonb(OLD); end if;
  if TG_OP <> 'DELETE' then v_new := to_jsonb(NEW); end if;

  v_entity_id := coalesce((v_new->>'id')::uuid,(v_old->>'id')::uuid);
  v_employee_id := coalesce(
    (v_new->>'employee_id')::uuid,
    (v_old->>'employee_id')::uuid,
    v_entity_id
  );

  if TG_OP = 'INSERT' then
    select array_agg(key order by key) into v_changed from jsonb_object_keys(v_new) as t(key);
  elsif TG_OP = 'DELETE' then
    select array_agg(key order by key) into v_changed from jsonb_object_keys(v_old) as t(key);
  else
    for v_key in select t.key from jsonb_object_keys(v_new) as t(key) loop
      if v_new->v_key is distinct from v_old->v_key then
        v_changed := array_append(v_changed,v_key);
      end if;
    end loop;
  end if;

  insert into public.hr_audit_log(actor_id,employee_id,action,entity_type,entity_id,details)
  values(
    auth.uid(),v_employee_id,lower(TG_OP),TG_TABLE_NAME,v_entity_id,
    jsonb_build_object('changed_fields',coalesce(v_changed,array[]::text[]))
  );

  if TG_OP = 'DELETE' then return OLD; end if;
  return NEW;
end;
$function$;

drop trigger if exists hr_employees_audit on public.hr_employees;
create trigger hr_employees_audit after insert or update or delete on public.hr_employees
for each row execute function public.hr_write_change_audit();

drop trigger if exists hr_employee_private_audit on public.hr_employee_private;
create trigger hr_employee_private_audit after insert or update or delete on public.hr_employee_private
for each row execute function public.hr_write_change_audit();

drop trigger if exists hr_employee_documents_audit on public.hr_employee_documents;
create trigger hr_employee_documents_audit after insert or update or delete on public.hr_employee_documents
for each row execute function public.hr_write_change_audit();

drop trigger if exists hr_family_members_audit on public.hr_family_members;
create trigger hr_family_members_audit after insert or update or delete on public.hr_family_members
for each row execute function public.hr_write_change_audit();

drop trigger if exists hr_employment_terms_audit on public.hr_employment_terms;
create trigger hr_employment_terms_audit after insert or update or delete on public.hr_employment_terms
for each row execute function public.hr_write_change_audit();

revoke all on function public.hr_reject_audit_mutation() from public, anon, authenticated;
revoke all on function public.hr_write_change_audit() from public, anon, authenticated;

commit;
