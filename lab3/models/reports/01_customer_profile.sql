-- Current profile and completed bookings, evaluated at query date.
SELECT c.customer_key, n.value AS full_name, p.value AS passport,
       count(b.booking_key) FILTER (WHERE b.status_code='completed') AS completed_tours
FROM anchor.customer c
JOIN attr.customer_full_name n ON n.customer_key=c.customer_key
 AND CURRENT_DATE BETWEEN n.validfrom AND coalesce(n.validto,'infinity'::date)
JOIN attr.customer_passport p ON p.customer_key=c.customer_key
 AND CURRENT_DATE BETWEEN p.validfrom AND coalesce(p.validto,'infinity'::date)
LEFT JOIN mart.booking_current b ON b.customer_key=c.customer_key
GROUP BY c.customer_key, n.value, p.value
ORDER BY c.customer_key;
