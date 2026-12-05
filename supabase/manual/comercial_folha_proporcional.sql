create or replace function public.comercial_pagar_folha_proporcional(p_unidade uuid,p_mes date,p_data date,p_forma text,p_ajustes jsonb) returns uuid
language plpgsql security invoker set search_path='' as $$
declare v_total numeric; v_detalhes jsonb; v_lancamento uuid;
begin
 if not public.pode_gravar_modulo_comercial(p_unidade,'funcionarios') or not public.pode_gravar_modulo_comercial(p_unidade,'despesas') then raise exception 'Sem permissão'; end if;
 if p_mes is null or extract(day from p_mes)<>1 or p_mes>current_date or p_data is null or p_data>current_date then raise exception 'Competência ou data inválida'; end if;
 if exists(select 1 from public.financeiro_fechamentos where estabelecimento_id=p_unidade and data_fechamento=p_data) then raise exception 'Dia financeiro fechado'; end if;
 if exists(select 1 from public.comercial_folhas where estabelecimento_id=p_unidade and competencia=p_mes) then raise exception 'Folha já registrada'; end if;
 if jsonb_typeof(p_ajustes) is distinct from 'object' then raise exception 'Ajustes inválidos'; end if;
 with base as (
 select f.id,f.nome,f.matricula,f.cargo,f.salario,(select count(distinct a.data) from public.comercial_frequencia a where a.estabelecimento_id=p_unidade and a.funcionario_id=f.id and a.tipo in ('presenca','atraso') and a.data>=p_mes and a.data<p_mes+interval '1 month') dias_trabalhados,(select count(distinct a.data) from public.comercial_frequencia a where a.estabelecimento_id=p_unidade and a.funcionario_id=f.id and a.tipo='injustificada' and a.data>=p_mes and a.data<p_mes+interval '1 month') faltas,
 (select count(distinct a.data) from public.comercial_frequencia a where a.estabelecimento_id=p_unidade and a.funcionario_id=f.id and a.tipo='justificada' and a.data>=p_mes and a.data<p_mes+interval '1 month') dias_justificados,
 coalesce((p_ajustes->f.id::text->>'dias_remunerados_adicionais')::integer,0) dias_remunerados_adicionais,
 coalesce((p_ajustes->f.id::text->>'bonus')::numeric,0) bonus,coalesce((p_ajustes->f.id::text->>'discount')::numeric,0) desconto
 from public.comercial_funcionarios f where f.estabelecimento_id=p_unidade and f.ativo and f.admissao<p_mes+interval '1 month'
 ), remuneracao as (select *,least(30,dias_trabalhados+dias_justificados+dias_remunerados_adicionais) dias_remunerados from base), valores as (select *,round(salario*dias_remunerados/30,2) salario_proporcional from remuneracao), calc as (select *, 'proporcional'::text regra_calculo, salario-salario_proporcional ajuste_proporcional,0::numeric desconto_faltas,round(greatest(0,salario_proporcional+bonus-desconto),2) liquido from valores)
 select sum(liquido),jsonb_agg(to_jsonb(calc) order by nome) into v_total,v_detalhes from calc;
 if exists(select 1 from jsonb_array_elements(v_detalhes) j where (j->>'dias_remunerados_adicionais')::integer<0 or (j->>'dias_remunerados_adicionais')::integer>30 or (j->>'dias_remunerados')::integer=0 or (p_ajustes->(j->>'id')->>'conferido') is distinct from 'true' or (p_ajustes->(j->>'id')->>'liquido_esperado')::numeric is distinct from (j->>'liquido')::numeric) then raise exception 'Confira os dias remunerados e os valores de todos os funcionários antes de pagar'; end if;
 if v_total is null or v_total<=0 or exists(select 1 from jsonb_array_elements(v_detalhes) j where (j->>'bonus')::numeric<0 or (j->>'desconto')::numeric<0) then raise exception 'Valores inválidos'; end if;
 insert into public.financeiro_lancamentos(estabelecimento_id,data_lancamento,tipo,categoria,descricao,valor,forma_pagamento) values(p_unidade,p_data,'saida','Folha de pagamento','Folha de pagamento - '||to_char(p_mes,'MM/YYYY'),v_total,p_forma) returning id into v_lancamento;
 insert into public.comercial_folhas(estabelecimento_id,competencia,pagamento,total,detalhes,lancamento_id) values(p_unidade,p_mes,p_data,v_total,v_detalhes,v_lancamento);
 return v_lancamento;
end $$;

revoke execute on function public.comercial_pagar_folha_proporcional(uuid,date,date,text,jsonb) from public, anon;
grant execute on function public.comercial_pagar_folha_proporcional(uuid,date,date,text,jsonb) to authenticated;
