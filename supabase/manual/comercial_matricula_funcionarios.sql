begin;
alter table public.comercial_funcionarios add column if not exists matricula bigint;
create sequence if not exists public.comercial_funcionarios_matricula_seq;
lock table public.comercial_funcionarios in access exclusive mode;
select setval('public.comercial_funcionarios_matricula_seq', greatest(coalesce((select max(matricula) from public.comercial_funcionarios),0)+1,1), false);
-- A primeira matrícula é reservada ao João Paulo do Supermercado Vitória.
-- Não renumera matrículas já atribuídas.
do $mat$
declare v_id uuid; v_count integer;
begin
 if not exists(select 1 from public.comercial_funcionarios where matricula is not null) then
  select count(*) into v_count from public.comercial_funcionarios where upper(trim(nome))='JOÃO PAULO';
  if v_count<>1 then raise exception 'Identifique unicamente o funcionário João Paulo antes de atribuir a matrícula 0001'; end if;
  select id into v_id from public.comercial_funcionarios where upper(trim(nome))='JOÃO PAULO';
  update public.comercial_funcionarios set matricula=nextval('public.comercial_funcionarios_matricula_seq') where id=v_id;
 end if;
end; $mat$;
with numbered as (select id, row_number() over(order by admissao asc nulls last,nome,id) + coalesce((select max(matricula) from public.comercial_funcionarios),0) as code from public.comercial_funcionarios where matricula is null)
update public.comercial_funcionarios f set matricula=n.code from numbered n where f.id=n.id;
select setval('public.comercial_funcionarios_matricula_seq',greatest(coalesce((select max(matricula) from public.comercial_funcionarios),0)+1,1),false);
alter table public.comercial_funcionarios alter column matricula set default nextval('public.comercial_funcionarios_matricula_seq');
alter table public.comercial_funcionarios alter column matricula set not null;
create unique index if not exists comercial_funcionarios_matricula_unique on public.comercial_funcionarios(matricula);
grant usage on sequence public.comercial_funcionarios_matricula_seq to authenticated;
create or replace function public.comercial_proteger_matricula() returns trigger language plpgsql security invoker set search_path='' as $$begin if new.matricula is distinct from old.matricula then raise exception 'A matrícula do funcionário é permanente'; end if; return new; end;$$;
drop trigger if exists comercial_proteger_matricula on public.comercial_funcionarios;
create trigger comercial_proteger_matricula before update on public.comercial_funcionarios for each row execute function public.comercial_proteger_matricula();
commit;
