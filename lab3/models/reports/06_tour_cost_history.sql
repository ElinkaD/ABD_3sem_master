-- Consecutive cost intervals are built with LAG/LEAD in the view.
SELECT tour_key, validfrom, validto, tour_service_cost
FROM mart.tour_price_history
WHERE tour_key='T001'
ORDER BY validfrom;
