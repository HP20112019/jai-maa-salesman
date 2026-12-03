create or replace function public.submit_order(
  p_client_id uuid,
  p_customer_name text,
  p_customer_phone text,
  p_customer_place text,
  p_items jsonb,
  p_discount numeric,
  p_notes text,
  p_delivery_date date,
  p_payment_method text
)
returns public.orders
language plpgsql
security definer
set search_path = public
as $function$
declare
  me public.profiles;
  o public.orders;
  it jsonb;
  sub numeric := 0;
  disc numeric;
  cnt int := 0;
  q numeric;
  r numeric;
  clean jsonb := '[]'::jsonb;
  pay_status text;
begin
  select * into me
  from public.profiles
  where id = auth.uid() and role = 'salesman' and active;

  if not found then
    raise exception 'not_allowed' using errcode = '42501';
  end if;

  if p_client_id is not null then
    select * into o
    from public.orders
    where client_id = p_client_id and salesman_id = me.id;
    if found then return o; end if;
  end if;

  if coalesce(trim(p_customer_name), '') = '' then
    raise exception 'customer_required';
  end if;
  if p_delivery_date is null then
    raise exception 'delivery_date_required';
  end if;
  if p_payment_method is null or p_payment_method not in ('cod','qr','pay_later') then
    raise exception 'invalid_payment_method';
  end if;
  if jsonb_typeof(coalesce(p_items, '[]'::jsonb)) <> 'array' then
    raise exception 'bad_item';
  end if;

  for it in select * from jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) loop
    q := (it->>'qty')::numeric;
    r := (it->>'rate')::numeric;
    if coalesce(trim(it->>'name'), '') = '' or q is null or q <= 0 or r is null or r < 0 then
      raise exception 'bad_item';
    end if;
    sub := sub + q * r;
    cnt := cnt + 1;
    clean := clean || jsonb_build_array(jsonb_build_object(
      'name', trim(it->>'name'), 'qty', q, 'unit', coalesce(it->>'unit', ''), 'rate', r
    ));
  end loop;

  if cnt = 0 then raise exception 'no_items'; end if;

  disc := least(greatest(coalesce(p_discount, 0), 0), sub);
  pay_status := case p_payment_method
    when 'cod' then 'cod_due'
    when 'qr' then 'qr_pending'
    when 'pay_later' then 'pay_later_pending_approval'
  end;

  insert into public.orders (
    client_id, order_no, salesman_id, salesman_name, customer_name,
    customer_phone, customer_place, items, subtotal, discount, total, notes,
    status, delivery_date, payment_method, payment_status
  )
  values (
    p_client_id,
    'ORD-' || to_char(now() at time zone 'Asia/Kolkata', 'YYMMDD') || '-' ||
      lpad(nextval('public.order_no_seq')::text, 4, '0'),
    me.id, me.name, trim(p_customer_name),
    nullif(trim(coalesce(p_customer_phone,'')), ''),
    nullif(trim(coalesce(p_customer_place,'')), ''),
    clean, sub, disc, sub - disc,
    nullif(trim(coalesce(p_notes,'')), ''),
    'sent', p_delivery_date, p_payment_method, pay_status
  )
  returning * into o;

  insert into public.order_events (order_id, type, by_role, by_name, text, amount)
  values (
    o.id, 'sent', 'salesman', me.name,
    'Order sent to office · payment: ' || p_payment_method, o.total
  );

  return o;
end;
$function$;

revoke all on function public.submit_order(uuid,text,text,text,jsonb,numeric,text,date,text) from public, anon;
grant execute on function public.submit_order(uuid,text,text,text,jsonb,numeric,text,date,text) to authenticated;
