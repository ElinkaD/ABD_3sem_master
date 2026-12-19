-- Prices of every booked service at the booking creation date.
SELECT booking_key, created_date, hotel_key, nightly_hotel_price, nights,
       flight_key, flight_price, visa_key, visa_price, service_cost
FROM mart.booking_cost_at_creation
ORDER BY booking_key;
