with
    transaction_dates as /* расчет максимальной даты и количества дней, прошедших с даты последней транзакции */
    (select distinct 
            card,
            max(datetime) over() as max_date, /* максимальная дата в базе - 2022-06-09 */
            last_value(datetime) over(partition by card order by datetime
                                      rows between unbounded preceding and unbounded following
                                     ) as last_date, /* дата-время последней транзакции по каждому клиенту */
            extract(days from max(datetime) over() -
                              last_value(datetime) over(partition by card order by datetime
                                                        rows between unbounded preceding and unbounded following
                                                       )
                   ) as dt_diff /* количество полных дней между датами */                 
       from bonuscheques
      where length(card) = 13 /* оставляем только номер карты, а не зашифрованную последовательность символов */   
    ),
    percentile_dt as /* расчет перцентиля: recency (давность покупки) */  
    (select round(percentile_cont(0.33) within group(order by dt_diff):: numeric, 0) as dt_threshold_1, /* 48 */
            round(percentile_cont(0.66) within group(order by dt_diff):: numeric, 0) as dt_threshold_2  /* 143 */
       from (select dt_diff
               from transaction_dates
            ) t 
    ),
    clients as /* уникальные клиенты, их сумма и количество покупок */
    (select card,
            count(distinct doc_id) as cnt,
            sum(summ) as summ
       from bonuscheques
      where length(card) = 13 
   group by card
    ),
    percentile_cnt as /* расчет перцентиля: frequency (количество покупок или частота) */
    (select round(percentile_cont(0.33) within group(order by cnt):: numeric, 0) as cnt_threshold_1, /* 1 */
            round(percentile_cont(0.66) within group(order by cnt):: numeric, 0) as cnt_threshold_2  /* 3 */ 
       from (select cnt
               from clients
            ) t
    ),
    percentile_summ as /* расчет перцентиля: сумма */
    (select round(percentile_cont(0.33) within group(order by summ):: numeric, 0) as summ_threshold_1, /* 922 */
            round(percentile_cont(0.66) within group(order by summ):: numeric, 0) as summ_threshold_2  /* 2 404 */ 
       from (select summ
               from clients
            ) t
    ),
    rfm as /* rfm-распределение: 1 - хорошо, 3 - плохо */ 
    (select c.card,
            td.dt_diff,
            c.cnt,
            c.summ,
            pd.dt_threshold_1,
            pd.dt_threshold_2,
            pc.cnt_threshold_1,
            pc.cnt_threshold_2,
            ps.summ_threshold_1,
            ps.summ_threshold_2,
            /* r - recency, давность (чем меньше, тем лучше) */
            case when td.dt_diff < pd.dt_threshold_1 then 1
                 when td.dt_diff < pd.dt_threshold_2 then 2
                 else 3
                 end as recency,           
            /* f - frequency, частота (чем меньше, тем хуже) */
            case when c.cnt < pc.cnt_threshold_1 then 3
                 when c.cnt < pc.cnt_threshold_2 then 2
                 else 1
                 end as frequency,            
            /* m - monetary, сумма (чем меньше, тем хуже) */
            case when c.summ < ps.summ_threshold_1 then 3
                 when c.summ < ps.summ_threshold_2 then 2
                 else 1
                 end as monetary  
       from clients c
            inner join transaction_dates td on td.card = c.card
            cross join percentile_dt pd
            cross join percentile_cnt pc
            cross join percentile_summ ps
    ),
    result as /* итоговая таблица, выделение групп для аналитики */
    (select card,
            dt_diff as dt,
            cnt,
            summ,
            dt_threshold_1,
            dt_threshold_2,
            cnt_threshold_1,
            cnt_threshold_2,
            summ_threshold_1,
            summ_threshold_2,
            recency,
            frequency,
            monetary,
            concat(recency, frequency, monetary) as rfm,                          
            case /* постоянные */
	             when concat(recency, frequency, monetary) = '111' then 'Постоянные VIP'
                 when concat(recency, frequency, monetary) = '112' then 'Постоянные со средним чеком'
                 when concat(recency, frequency, monetary) = '113' then 'Постоянные с маленьким чеком'
                 when concat(recency, frequency, monetary) = '121' then 'Практически постоянные с высоким чеком'
                 when concat(recency, frequency, monetary) = '122' then 'Практически постоянные со средним чеком'
                 when concat(recency, frequency, monetary) = '123' then 'Практически постоянные с маленьким чеком'
                 when concat(recency, frequency, monetary) = '131' then 'Новички с высоким чеком'
                 when concat(recency, frequency, monetary) = '132' then 'Новички со средним чеком'
                 when concat(recency, frequency, monetary) = '133' then 'Новички с маленьким чеком'
                 /* спящие */
                 when concat(recency, frequency, monetary) = '211' then 'Спящие VIP'
                 when concat(recency, frequency, monetary) = '212' then 'Спящие постоянные со средним чеком'
                 when concat(recency, frequency, monetary) = '213' then 'Спящие постоянные с маленьким чеком'
                 when concat(recency, frequency, monetary) = '221' then 'Спящие редкие с высоким чеком'
                 when concat(recency, frequency, monetary) = '222' then 'Спящие редкие со средним чеком'
                 when concat(recency, frequency, monetary) = '223' then 'Спящие редкие с маленьким чеком'
                 when concat(recency, frequency, monetary) = '231' then 'Спящие разовые с высоким чеком'
                 when concat(recency, frequency, monetary) = '232' then 'Спящие разовые со средним чеком'
                 when concat(recency, frequency, monetary) = '233' then 'Спящие разовые с маленьким чеком'
                 /* уходящие */
                 when concat(recency, frequency, monetary) = '311' then 'Уходящие VIP'
                 when concat(recency, frequency, monetary) = '312' then 'Уходящие постоянные со средним чеком'
                 when concat(recency, frequency, monetary) = '313' then 'Уходящие постоянные с маленьким чеком'
                 when concat(recency, frequency, monetary) = '321' then 'Уходящие редкие с высоким чеком'
                 when concat(recency, frequency, monetary) = '322' then 'Уходящие редкие со средним чеком'
                 when concat(recency, frequency, monetary) = '323' then 'Уходящие редкие с маленьким чеком'
                 when concat(recency, frequency, monetary) = '331' then 'Одноразовые с высоким чеком'
                 when concat(recency, frequency, monetary) = '332' then 'Одноразовые со средним чеком'
                 when concat(recency, frequency, monetary) = '333' then 'Потерянные'
                 end as rfm_desc,
            /* цифры 1-3 указаны для корректной фильтрации на дашборде или в xlsx */
            case when concat(recency, frequency, monetary) in ('111', '112', '113',
                                                               '121', '122', '123',
                                                               '131', '132', '133'
                                                              ) then '1_Постоянные'
                 when concat(recency, frequency, monetary) in ('211', '212', '213',
                                                               '221', '222', '223',
                                                               '231', '232', '233'
                                                              ) then '2_Cпящие'
                 when concat(recency, frequency, monetary) in ('311', '312', '313',
                                                               '321', '322', '323',
                                                               '331', '332', '333'
                                                              ) then '3_Уходящие'
                 end as rfm_group  
       from rfm 
    )
  select rfm_group,
         rfm,
         rfm_desc,
         card,
         dt,
         cnt,
         summ
    from result
order by rfm,
         card