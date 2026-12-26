-- The 20 wettest city-days on record
SELECT city,
       observation_date,
       round(sum(precipitation_mm), 1)  AS precipitation_mm,
       round(max(wind_speed_kmh), 1)    AS max_wind_speed_kmh
FROM ${silver_table}
GROUP BY city, observation_date
ORDER BY precipitation_mm DESC
LIMIT 20;
