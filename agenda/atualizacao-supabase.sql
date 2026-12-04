-- ============================================================
-- Atualização do Supabase · Emi Santos
-- Cole TUDO no Supabase: SQL Editor > New query > Run
-- Pode rodar mais de uma vez sem problema.
-- ============================================================

-- 1) Brow lamination: apaga as cópias repetidas (fica só uma)
delete from public.servicos s
using public.servicos o
where lower(trim(s.nome)) = 'brow lamination'
  and lower(trim(o.nome)) = 'brow lamination'
  and s.id > o.id;

-- 2) Brow lamination: cadastra (1h20 · R$ 110,00) se ainda não existir
insert into public.servicos (nome, duracao, valor, ordem)
select 'Brow lamination', 80, 110.00, coalesce(max(ordem), 0) + 1 from public.servicos
where not exists (select 1 from public.servicos where lower(trim(nome)) = 'brow lamination');

-- 3) Vários serviços no mesmo horário (ex.: cílios + sobrancelha)
create or replace function public.agendar_varios(p_servicos bigint[], p_inicio timestamptz)
returns bigint
language plpgsql security definer set search_path = public as $$
declare
  v_p public.perfis;
  v_c public.config;
  v_h public.horarios;
  v_nome text;
  v_dur int;
  v_valor numeric(10,2);
  v_n int;
  v_fim timestamptz;
  v_dia date;
  v_hi time;
  v_hf time;
  v_id bigint;
begin
  if auth.uid() is null then raise exception 'login'; end if;
  select * into v_p from public.perfis where id = auth.uid();
  if v_p.id is null or length(v_p.nome) < 2 or length(v_p.whatsapp) < 10 then raise exception 'perfil'; end if;
  if p_servicos is null or cardinality(p_servicos) = 0 or cardinality(p_servicos) > 4 then raise exception 'servico'; end if;
  select string_agg(s.nome, ' + ' order by array_position(p_servicos, s.id)), sum(s.duracao), sum(s.valor), count(*)
    into v_nome, v_dur, v_valor, v_n
    from public.servicos s where s.id = any(p_servicos) and s.ativo;
  if v_n is null or v_n = 0 or v_n <> (select count(distinct x) from unnest(p_servicos) x) then raise exception 'servico'; end if;
  select * into v_c from public.config where id = 1;

  v_fim := p_inicio + make_interval(mins => v_dur);
  v_dia := (p_inicio at time zone 'America/Sao_Paulo')::date;
  v_hi := (p_inicio at time zone 'America/Sao_Paulo')::time;
  v_hf := (v_fim at time zone 'America/Sao_Paulo')::time;

  if p_inicio < now() + make_interval(hours => v_c.antecedencia_horas)
     or v_dia > (now() at time zone 'America/Sao_Paulo')::date + v_c.dias_frente then
    raise exception 'prazo';
  end if;

  select * into v_h from public.horarios where dia = extract(dow from v_dia)::int;
  if v_h.abre is null or v_h.fecha is null or v_hi < v_h.abre or v_hf > v_h.fecha
     or (v_fim at time zone 'America/Sao_Paulo')::date <> v_dia
     or (v_h.pausa_inicio is not null and v_h.pausa_fim is not null and v_hi < v_h.pausa_fim and v_hf > v_h.pausa_inicio) then
    raise exception 'fora';
  end if;

  if exists (select 1 from public.bloqueios b where b.inicio < v_fim and b.fim > p_inicio) then
    raise exception 'ocupado';
  end if;

  if (select count(*) from public.agendamentos a
       where a.cliente = auth.uid() and a.status <> 'cancelado' and a.fim > now()) >= v_c.limite_por_cliente then
    raise exception 'limite';
  end if;

  insert into public.agendamentos (cliente, nome, whatsapp, servico, valor, inicio, fim)
  values (auth.uid(), v_p.nome, v_p.whatsapp, v_nome, v_valor, p_inicio, v_fim)
  returning id into v_id;
  return v_id;
exception when exclusion_violation then
  raise exception 'ocupado';
end $$;

grant execute on function public.agendar_varios(bigint[], timestamptz) to authenticated;
