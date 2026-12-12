-- Actual visa expiry is compared with the departure date; validto is model history.
SELECT booking_key, customer_key, customer_name, tour_key, visa_key,
       visa_expiry_date, departure_date
FROM mart.visa_problems
ORDER BY departure_date, customer_key;
