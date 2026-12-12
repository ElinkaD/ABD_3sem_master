-- Average service cost by quarter over the full history of tour prices.
SELECT year, quarter, average_tour_cost
FROM mart.tour_cost_seasonality
ORDER BY year, quarter;
