alter table public.usuarios_modulos drop constraint usuarios_modulos_modulo_check;
alter table public.usuarios_modulos add constraint usuarios_modulos_modulo_check check(modulo in ('dashboard','caixa','movimentacoes','despesas','fechamento','relatorios','opinioes','usuarios','estabelecimentos','funcionarios'));
alter table public.comercial_frequencia drop constraint comercial_frequencia_tipo_check;
alter table public.comercial_frequencia add constraint comercial_frequencia_tipo_check check(tipo in ('injustificada','justificada','atraso','presenca'));
create policy comercial_funcionarios_rh_select on public.comercial_funcionarios for select to authenticated using(public.tem_modulo_comercial(estabelecimento_id,'funcionarios'));
create policy comercial_funcionarios_rh_insert on public.comercial_funcionarios for insert to authenticated with check(public.pode_gravar_modulo_comercial(estabelecimento_id,'funcionarios'));
create policy comercial_frequencia_rh_select on public.comercial_frequencia for select to authenticated using(public.tem_modulo_comercial(estabelecimento_id,'funcionarios'));
create policy comercial_frequencia_rh_insert on public.comercial_frequencia for insert to authenticated with check(public.pode_gravar_modulo_comercial(estabelecimento_id,'funcionarios') and not exists(select 1 from public.comercial_folhas f where f.estabelecimento_id=comercial_frequencia.estabelecimento_id and f.competencia=date_trunc('month',comercial_frequencia.data)::date));
create policy comercial_folhas_rh_select on public.comercial_folhas for select to authenticated using(public.tem_modulo_comercial(estabelecimento_id,'funcionarios'));
create policy comercial_folhas_rh_insert on public.comercial_folhas for insert to authenticated with check(public.pode_gravar_modulo_comercial(estabelecimento_id,'funcionarios') and criado_por=auth.uid() and public.pode_gravar_modulo_comercial(estabelecimento_id,'despesas'));
create policy comercial_funcionarios_rh_update on public.comercial_funcionarios for update to authenticated using(public.pode_gravar_modulo_comercial(estabelecimento_id,'funcionarios')) with check(public.pode_gravar_modulo_comercial(estabelecimento_id,'funcionarios'));
alter policy comercial_funcionario_delete_sem_folha on public.comercial_funcionarios using(public.pode_gravar_modulo_comercial(estabelecimento_id,'funcionarios') and not exists(select 1 from public.comercial_folhas f cross join lateral jsonb_array_elements(f.detalhes) d where f.estabelecimento_id=comercial_funcionarios.estabelecimento_id and d->>'id'=comercial_funcionarios.id::text));
alter policy comercial_frequencia_delete_aberta on public.comercial_frequencia using(public.pode_gravar_modulo_comercial(estabelecimento_id,'funcionarios') and not exists(select 1 from public.comercial_folhas f where f.estabelecimento_id=comercial_frequencia.estabelecimento_id and f.competencia=date_trunc('month',comercial_frequencia.data)::date));
create or replace function public.comercial_pagar_folha(p_unidade uuid,p_mes date,p_data date,p_forma text,p_ajustes jsonb) returns uuid
language plpgsql security invoker set search_path='' as $$
declare v_total numeric; v_detalhes jsonb; v_lancamento uuid;
begin
 if not public.pode_gravar_modulo_comercial(p_unidade,'funcionarios') or not public.pode_gravar_modulo_comercial(p_unidade,'despesas') then raise exception 'Sem permissão'; end if;
 if p_mes is null or extract(day from p_mes)<>1 or p_mes>current_date or p_data is null or p_data>current_date then raise exception 'Competência ou data inválida'; end if;
 if exists(select 1 from public.financeiro_fechamentos where estabelecimento_id=p_unidade and data_fechamento=p_data) then raise exception 'Dia financeiro fechado'; end if;
 if exists(select 1 from public.comercial_folhas where estabelecimento_id=p_unidade and competencia=p_mes) then raise exception 'Folha já registrada'; end if;
 if jsonb_typeof(p_ajustes) is distinct from 'object' then raise exception 'Ajustes inválidos'; end if;
 with base as (
 select f.id,f.nome,f.salario,(select count(*) from public.comercial_frequencia a where a.funcionario_id=f.id and a.tipo in ('presenca','atraso') and a.data>=p_mes and a.data<p_mes+interval '1 month') dias_trabalhados,(select count(*) from public.comercial_frequencia a where a.funcionario_id=f.id and a.tipo='injustificada' and a.data>=p_mes and a.data<p_mes+interval '1 month') faltas,
 coalesce((p_ajustes->f.id::text->>'bonus')::numeric,0) bonus,coalesce((p_ajustes->f.id::text->>'discount')::numeric,0) desconto
 from public.comercial_funcionarios f where f.estabelecimento_id=p_unidade and f.ativo and f.admissao<p_mes+interval '1 month'
 ), calc as (select *,round(salario*faltas/30,2) desconto_faltas,round(greatest(0,salario-round(salario*faltas/30,2)+bonus-desconto),2) liquido from base)
 select sum(liquido),jsonb_agg(to_jsonb(calc) order by nome) into v_total,v_detalhes from calc;
 if v_total is null or v_total<=0 or exists(select 1 from jsonb_array_elements(v_detalhes) j where (j->>'bonus')::numeric<0 or (j->>'desconto')::numeric<0) then raise exception 'Valores inválidos'; end if;
 insert into public.financeiro_lancamentos(estabelecimento_id,data_lancamento,tipo,categoria,descricao,valor,forma_pagamento) values(p_unidade,p_data,'saida','Folha de pagamento','Folha de pagamento - '||to_char(p_mes,'MM/YYYY'),v_total,p_forma) returning id into v_lancamento;
 insert into public.comercial_folhas(estabelecimento_id,competencia,pagamento,total,detalhes,lancamento_id) values(p_unidade,p_mes,p_data,v_total,v_detalhes,v_lancamento);
 return v_lancamento;
end $$;
