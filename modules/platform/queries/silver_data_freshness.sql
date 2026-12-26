-- Days since the last observation per city; anything above 2 means ingestion is behind
-- (observation_date is a partition column, which the crawler catalogs as a string)
SELECT city,
       max(observation_date)                                               AS last_observation_date,
       date_diff('day', CAST(max(observation_date) AS date), current_date) AS days_behind,
       count(*)                                                            AS hours_stored
FROM ${silver_table}
GROUP BY city
ORDER BY days_behind DESC, city;
