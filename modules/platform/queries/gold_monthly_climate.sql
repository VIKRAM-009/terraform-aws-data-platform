-- Monthly climate per city with the change against the previous month
SELECT city,
       month,
       round(avg_temperature_c, 1)                                                    AS avg_temperature_c,
       round(avg_temperature_c - lag(avg_temperature_c) OVER (PARTITION BY city ORDER BY month), 1)
                                                                                      AS change_vs_prev_month_c,
       round(total_precipitation_mm, 1)                                               AS total_precipitation_mm,
       round(max_wind_speed_kmh, 1)                                                   AS max_wind_speed_kmh,
       hours_observed,
       updated_at
FROM ${gold_table}
ORDER BY city, month DESC;
