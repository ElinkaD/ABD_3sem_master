CREATE OR REPLACE VIEW mart.booking_current AS
SELECT b.booking_key, cb.customer_key, tb.tour_key, bd.value AS created_date,
       bs.value AS status_code, bt.value AS booking_total
FROM anchor.booking b
JOIN tie.customer_booking cb ON cb.booking_key=b.booking_key AND cb.validto IS NULL
JOIN tie.tour_booking tb ON tb.booking_key=b.booking_key AND tb.validto IS NULL
JOIN attr.booking_created_date bd ON bd.booking_key=b.booking_key AND bd.validto IS NULL
JOIN attr.booking_status bs ON bs.booking_key=b.booking_key AND bs.validto IS NULL
JOIN attr.booking_total bt ON bt.booking_key=b.booking_key AND bt.validto IS NULL;

CREATE OR REPLACE VIEW mart.operational_bookings AS
SELECT b.*, td.value AS destination_code, c.name AS destination_name
FROM mart.booking_current b
JOIN attr.tour_destination td ON td.tour_key=b.tour_key AND td.validto IS NULL
JOIN knot.country c ON c.code=td.value;

-- One row per completed stay. Historical hotel changes are not counted as extra stays.
CREATE OR REPLACE VIEW mart.completed_stays AS
SELECT b.booking_key, bh.hotel_key, hn.value AS hotel_name,
       bh.checkin, bh.checkout, (bh.checkout-bh.checkin) AS nights
FROM mart.booking_current b
JOIN tie.booking_hotel bh ON bh.booking_key=b.booking_key AND bh.validto IS NULL
JOIN attr.hotel_name hn ON hn.hotel_key=bh.hotel_key AND hn.validto IS NULL
WHERE b.status_code='completed' AND bh.checkout <= CURRENT_DATE;

CREATE OR REPLACE VIEW mart.hotel_monthly AS
SELECT s.hotel_key, s.hotel_name, date_trunc('month', d.night)::date AS month,
       count(*)::integer AS booked_nights
FROM mart.completed_stays s
CROSS JOIN LATERAL generate_series(s.checkin::timestamp,
                                   (s.checkout-1)::timestamp,
                                   interval '1 day') AS d(night)
GROUP BY s.hotel_key, s.hotel_name, date_trunc('month', d.night)::date;

CREATE OR REPLACE VIEW mart.visa_problems AS
SELECT b.booking_key, b.customer_key, cn.value AS customer_name,
       b.tour_key, bv.visa_key, fd.value AS departure_date,
       ve.value AS visa_expiry_date, vc.value AS visa_country_code,
       td.value AS destination_code
FROM mart.booking_current b
JOIN tie.booking_flight bf ON bf.booking_key=b.booking_key AND bf.validto IS NULL
JOIN attr.flight_date fd ON fd.flight_key=bf.flight_key AND fd.validto IS NULL
JOIN tie.booking_visa bv ON bv.booking_key=b.booking_key AND bv.validto IS NULL
JOIN tie.customer_visa cv ON cv.visa_key=bv.visa_key AND cv.customer_key=b.customer_key
                           AND cv.validto IS NULL
JOIN attr.visa_expiry_date ve ON ve.visa_key=bv.visa_key AND ve.validto IS NULL
JOIN attr.visa_country vc ON vc.visa_key=bv.visa_key AND vc.validto IS NULL
JOIN attr.customer_full_name cn ON cn.customer_key=b.customer_key AND cn.validto IS NULL
JOIN attr.tour_destination td ON td.tour_key=b.tour_key AND td.validto IS NULL
WHERE b.status_code='confirmed' AND fd.value >= CURRENT_DATE
  AND ve.value < fd.value;

CREATE OR REPLACE VIEW mart.visa_risk_distribution AS
SELECT b.booking_key, fd.value AS departure_date,
       CASE WHEN ve.value < fd.value THEN 'Просрочена' ELSE 'Действует' END AS visa_result
FROM mart.booking_current b
JOIN tie.booking_flight bf ON bf.booking_key=b.booking_key AND bf.validto IS NULL
JOIN attr.flight_date fd ON fd.flight_key=bf.flight_key AND fd.validto IS NULL
JOIN tie.booking_visa bv ON bv.booking_key=b.booking_key AND bv.validto IS NULL
JOIN attr.visa_expiry_date ve ON ve.visa_key=bv.visa_key AND ve.validto IS NULL
WHERE b.status_code='confirmed' AND fd.value >= CURRENT_DATE;

-- Historical service prices and booking ties at the immutable booking creation date.
CREATE OR REPLACE VIEW mart.booking_cost_at_creation AS
SELECT b.booking_key, b.customer_key, b.tour_key, b.created_date,
       bh.hotel_key, bf.flight_key, bv.visa_key,
       hp.value AS nightly_hotel_price, (bh.checkout-bh.checkin) AS nights,
       fp.value AS flight_price, vp.value AS visa_price,
       (hp.value*(bh.checkout-bh.checkin)+fp.value+vp.value)::numeric(12,2) AS service_cost
FROM mart.booking_current b
JOIN tie.booking_hotel bh ON bh.booking_key=b.booking_key
 AND b.created_date BETWEEN bh.validfrom AND coalesce(bh.validto,'infinity'::date)
JOIN tie.booking_flight bf ON bf.booking_key=b.booking_key
 AND b.created_date BETWEEN bf.validfrom AND coalesce(bf.validto,'infinity'::date)
JOIN tie.booking_visa bv ON bv.booking_key=b.booking_key
 AND b.created_date BETWEEN bv.validfrom AND coalesce(bv.validto,'infinity'::date)
JOIN attr.hotel_price hp ON hp.hotel_key=bh.hotel_key
 AND b.created_date BETWEEN hp.validfrom AND coalesce(hp.validto,'infinity'::date)
JOIN attr.flight_price fp ON fp.flight_key=bf.flight_key
 AND b.created_date BETWEEN fp.validfrom AND coalesce(fp.validto,'infinity'::date)
JOIN attr.visa_price vp ON vp.visa_key=bv.visa_key
 AND b.created_date BETWEEN vp.validfrom AND coalesce(vp.validto,'infinity'::date);

CREATE OR REPLACE VIEW mart.flight_price_monthly AS
SELECT date_trunc('month', month_start)::date AS month,
       avg(value)::numeric(12,2) AS average_flight_price
FROM attr.flight_price p
CROSS JOIN LATERAL generate_series(date_trunc('month',p.validfrom)::date,
    date_trunc('month',least(coalesce(p.validto,CURRENT_DATE),CURRENT_DATE))::date,
    interval '1 month') AS month_start
GROUP BY date_trunc('month',month_start)::date;

-- Every change to a tour tie or its current service price becomes a boundary.
CREATE OR REPLACE VIEW mart.tour_price_history AS
WITH boundaries AS (
  SELECT tour_key, validfrom AS day FROM tie.tour_hotel
  UNION SELECT tour_key, validfrom FROM tie.tour_flight
  UNION SELECT th.tour_key, hp.validfrom FROM tie.tour_hotel th
        JOIN attr.hotel_price hp ON hp.hotel_key=th.hotel_key
  UNION SELECT tf.tour_key, fp.validfrom FROM tie.tour_flight tf
        JOIN attr.flight_price fp ON fp.flight_key=tf.flight_key
), priced AS (
  SELECT x.tour_key, x.day AS validfrom,
         (hp.value*(th.checkout-th.checkin)+fp.value)::numeric(12,2) AS tour_service_cost
  FROM boundaries x
  JOIN tie.tour_hotel th ON th.tour_key=x.tour_key
       AND x.day BETWEEN th.validfrom AND coalesce(th.validto,'infinity'::date)
  JOIN tie.tour_flight tf ON tf.tour_key=x.tour_key
       AND x.day BETWEEN tf.validfrom AND coalesce(tf.validto,'infinity'::date)
  JOIN attr.hotel_price hp ON hp.hotel_key=th.hotel_key
       AND x.day BETWEEN hp.validfrom AND coalesce(hp.validto,'infinity'::date)
  JOIN attr.flight_price fp ON fp.flight_key=tf.flight_key
       AND x.day BETWEEN fp.validfrom AND coalesce(fp.validto,'infinity'::date)
), changes AS (
  SELECT *, lag(tour_service_cost) OVER (PARTITION BY tour_key ORDER BY validfrom) AS previous_cost
  FROM priced
), intervals AS (
  SELECT tour_key, validfrom, tour_service_cost,
         lead(validfrom) OVER (PARTITION BY tour_key ORDER BY validfrom) - 1 AS validto
  FROM changes WHERE previous_cost IS DISTINCT FROM tour_service_cost
)
SELECT * FROM intervals;

CREATE OR REPLACE VIEW mart.tour_cost_seasonality AS
SELECT extract(year FROM validfrom)::integer AS year,
       extract(quarter FROM validfrom)::integer AS quarter,
       avg(tour_service_cost)::numeric(12,2) AS average_tour_cost
FROM mart.tour_price_history
GROUP BY extract(year FROM validfrom), extract(quarter FROM validfrom);
