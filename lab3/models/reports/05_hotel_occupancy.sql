-- Monthly nights for the top five hotels over the last twelve months.
WITH top_hotels AS (
  SELECT hotel_key, sum(booked_nights) AS year_nights
  FROM mart.hotel_monthly
  WHERE month >= date_trunc('month',CURRENT_DATE - interval '1 year')::date
  GROUP BY hotel_key
  ORDER BY year_nights DESC, hotel_key
  LIMIT 5
)
SELECT m.hotel_key, m.hotel_name, m.month, m.booked_nights, t.year_nights
FROM mart.hotel_monthly m
JOIN top_hotels t USING (hotel_key)
WHERE m.month >= date_trunc('month',CURRENT_DATE - interval '1 year')::date
ORDER BY t.year_nights DESC, m.hotel_key, m.month;
