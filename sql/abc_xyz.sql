/* подготовка данных для abc-анализа */
with abc as (
             select dr_ndrugs as product,
                    sum(dr_kol) as amount,
                    sum(dr_kol * dr_croz - dr_sdisc) as revenue,      
                    sum(dr_kol * (dr_croz - dr_czak) - dr_sdisc) as profit
               from sales
           group by dr_ndrugs            
),
/* подготовка данных для xyz-анализа */
     xyz_src as (
                 select dr_ndrugs as product,
                        /* первая неделя начинается в первый день соответствующего года (вне зависимости от дня недели) */
                        to_char(dr_dat, 'YYYY-WW') as week_number,
                        sum(dr_kol) as amount
                   from sales
               group by dr_ndrugs,
                        to_char(dr_dat, 'YYYY-WW')
),
/* расчет коэффициента вариации = стандартное отклонение / среднее значение */
     xyz as (
             select product,
                    case when stddev_samp(amount) / avg(amount) < 0.1  then 'X'
                         when stddev_samp(amount) / avg(amount) > 0.25 then 'Z'
                         else 'Y'
                         end as amount_xyz
               from xyz_src
           group by product
             having count(distinct week_number) >= 3 /* должно быть минимум 3 продажи конкретного товара в разные недели */
),
/* расчет abc и соединение с xyz */
     subresult_src as (
                       select a.product,        
                              a.amount,
                              a.revenue,
                              a.profit,
                              case when sum(a.amount) over(order by a.amount desc) /
                                        sum(a.amount) over() <= 0.8 then 'A'
                                   when sum(a.amount) over(order by a.amount desc) /
                                        sum(a.amount) over() <= 0.95 then 'B'
                                   else 'C'
                                   end as amount_abc,
                              case when sum(a.revenue) over(order by a.revenue desc) /
                                        sum(a.revenue) over() <= 0.8 then 'A'
                                   when sum(a.revenue) over(order by a.revenue desc) /
                                        sum(a.revenue) over() <= 0.95 then 'B'
                                   else 'C'
                                   end as revenue_abc,
                              case when sum(a.profit) over(order by a.profit desc) /
                                        sum(a.profit) over() <= 0.8 then 'A'
                                   when sum(a.profit) over(order by a.profit desc) /
                                        sum(a.profit) over() <= 0.95 then 'B'
                                   else 'C'
                                   end as profit_abc,
                              x.amount_xyz
                         from abc a
                              /* если xyz-группу для конкретного товара определить не удалось, то в итоговой таблице будет NULL */
                              left join xyz x
                                     on a.product = x.product
),
/* выделение продуктовых групп */
     subresult_abc_group as (
                             select product,
                                    amount,
                                    revenue,
                                    profit,                                   
                                    amount_abc,
                                    revenue_abc,
                                    profit_abc,
                                    concat(amount_abc, revenue_abc, profit_abc) as common_abc,
                                    /*
                                    Результат - максимум 27 групп, ниже агрегация до трех:
                                    A - два или три маркера A, нет маркера C
                                    B - прочие
                                    C - два или три маркера C, нет маркера A
                                    */
                                    case when concat(amount_abc, revenue_abc, profit_abc) in ('AAA', 'BAA', 'ABA', 'AAB') then 'A'
                                         when concat(amount_abc, revenue_abc, profit_abc) in ('CCC', 'BCC', 'CBC', 'CCB') then 'C'
                                         else 'B'
                                         end as group_abc,
                                    amount_xyz
                           from subresult_src
)
/* позиционирование продукта по результатам двух анализов */
  select product,
         round(amount:: numeric, 0) as amount,
         round(revenue:: numeric, 0) as revenue,
         round(profit:: numeric, 0) as profit, 
         amount_abc,
         revenue_abc,
         profit_abc,
         common_abc,
         group_abc,
         /* чтобы на дашборде не было пустого значения в фильтре */
         coalesce(amount_xyz, '(n/a)') as group_xyz,
         case when amount_xyz is null then '(n/a)'
              else concat(group_abc, amount_xyz)
              end as group_abc_xyz,
         /* цифры 1-3 указаны для корректной фильтрации на дашборде или в xlsx */
         case when concat(group_abc, amount_xyz) in ('AX', 'AY', 'BX') then '1_green'
              when concat(group_abc, amount_xyz) in ('AZ', 'BY', 'CX') then '2_yellow'
              when concat(group_abc, amount_xyz) in ('BZ', 'CY', 'CZ') then '3_red'
              else '(n/a)'
              end as group_total          
    from subresult_abc_group
order by product