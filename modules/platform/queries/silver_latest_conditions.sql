-- Most recent hourly observation for every city
SELECT city,
       observed_at,
       temperature_c,
       relative_humidity_pct,
       precipitation_mm,
       wind_speed_kmh
FROM (
    SELECT *,
           row_number() OVER (PARTITION BY city ORDER BY observed_at DESC) AS rn
    FROM ${silver_table}
) AS ranked
WHERE rn = 1
ORDER BY city;
