-- Salesman-created customers: shared Office customer catalogue
-- Run once in the Supabase SQL Editor after the customers table exists.
alter table public.customers add column if not exists customer_type text not null default 'Retail';

do $$
begin
  if not exists (select 1 from pg_constraint where conname='customers_customer_type_check') then
    alter table public.customers add constraint customers_customer_type_check check (customer_type in ('Retail','Wholesale'));
  end if;
end $$;


drop policy if exists "customers_salesman_insert" on public.customers;
create policy "customers_salesman_insert" on public.customers
for insert to authenticated
with check (exists (select 1 from public.profiles p where p.id=auth.uid() and p.active=true and p.role='salesman'));

create or replace function public.create_salesman_customer(
  p_name text,
  p_phone text default '',
  p_address text default '',
  p_customer_type text default 'Retail'
)
returns public.customers
language plpgsql
security invoker
set search_path = public
as $$
declare
  actor_role text;
  actor_active boolean;
  created_customer public.customers;
  normalized_phone text;
begin
  select role, active into actor_role, actor_active
  from public.profiles where id=auth.uid();
  if actor_role is distinct from 'salesman' or actor_active is distinct from true then
    raise exception 'not_allowed';
  end if;
  if nullif(trim(coalesce(p_name,'')),'') is null then raise exception 'customer_required'; end if;
  if coalesce(p_customer_type,'Retail') not in ('Retail','Wholesale') then raise exception 'invalid_customer_type'; end if;
  normalized_phone := regexp_replace(coalesce(p_phone,''),'[^0-9]','','g');
  if normalized_phone <> '' and exists (
    select 1 from public.customers c
    where c.active=true and regexp_replace(coalesce(c.phone,''),'[^0-9]','','g')=normalized_phone
  ) then raise exception 'duplicate_customer_phone'; end if;
  insert into public.customers(name,phone,address,active,customer_type)
  values(trim(p_name),trim(coalesce(p_phone,'')),trim(coalesce(p_address,'')),true,coalesce(p_customer_type,'Retail'))
  returning * into created_customer;
  return created_customer;
end;
$$;

revoke all on function public.create_salesman_customer(text,text,text,text) from public, anon;
grant execute on function public.create_salesman_customer(text,text,text,text) to authenticated;
