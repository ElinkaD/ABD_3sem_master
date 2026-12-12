INSERT INTO knot.country VALUES
 ('TR','Турция'), ('EG','Египет'), ('AE','ОАЭ'), ('TH','Таиланд'),
 ('IT','Италия'), ('FR','Франция') ON CONFLICT DO NOTHING;
INSERT INTO knot.visa_type VALUES ('tourist','Туристическая'), ('business','Деловая') ON CONFLICT DO NOTHING;
INSERT INTO knot.flight_class VALUES ('economy','Эконом'), ('business','Бизнес') ON CONFLICT DO NOTHING;
INSERT INTO knot.booking_status VALUES
 ('created','Создано'), ('confirmed','Подтверждено'),
 ('completed','Состоялось'), ('cancelled','Отменено') ON CONFLICT DO NOTHING;
INSERT INTO knot.visa_status VALUES ('pending','Оформляется'), ('valid','Действует') ON CONFLICT DO NOTHING;
INSERT INTO knot.airline VALUES
 ('SU','Аэрофлот'), ('S7','S7 Airlines'), ('TK','Turkish Airlines') ON CONFLICT DO NOTHING;

-- Three source snapshots, deliberately separate from actual DAG run time.
WITH versions AS (
  SELECT i, v, (CASE WHEN i<=4 THEN (ARRAY[DATE '2026-01-01', DATE '2026-02-01', DATE '2026-04-01'])[v+1]
                 WHEN i<=8 THEN (ARRAY[DATE '2026-05-01', DATE '2026-06-01', DATE '2026-09-01'])[v+1]
                 ELSE (ARRAY[DATE '2026-09-01', DATE '2026-10-01', DATE '2026-12-01'])[v+1] END) AS loaddate
  FROM generate_series(1,12) i CROSS JOIN generate_series(0,2) v
)
INSERT INTO stg.customers (customer_key, full_name, passport, loaddate)
SELECT 'C'||lpad(i::text,3,'0'), 'Клиент '||i||' версия '||(v+1),
       lpad((7000000000+i*10+v)::text,10,'0'), loaddate
FROM versions ON CONFLICT DO NOTHING;

WITH versions AS (
  SELECT i, v, (CASE WHEN i<=4 THEN (ARRAY[DATE '2026-01-01', DATE '2026-02-01', DATE '2026-04-01'])[v+1]
                 WHEN i<=8 THEN (ARRAY[DATE '2026-05-01', DATE '2026-06-01', DATE '2026-09-01'])[v+1]
                 ELSE (ARRAY[DATE '2026-09-01', DATE '2026-10-01', DATE '2026-12-01'])[v+1] END) AS loaddate
  FROM generate_series(1,12) i CROSS JOIN generate_series(0,2) v
)
INSERT INTO stg.hotels (hotel_key, name, address, stars, price, loaddate)
SELECT 'H'||lpad(i::text,3,'0'), 'Отель '||i||' ('||(v+1)||')',
       'Курортная улица, '||i||', корпус '||(v+1),
       (3+(i+v)%3)::smallint, (4000+i*170+v*350)::numeric(12,2), loaddate
FROM versions ON CONFLICT DO NOTHING;

WITH versions AS (
  SELECT i, v, (CASE WHEN i<=4 THEN (ARRAY[DATE '2026-01-01', DATE '2026-02-01', DATE '2026-04-01'])[v+1]
                 WHEN i<=8 THEN (ARRAY[DATE '2026-05-01', DATE '2026-06-01', DATE '2026-09-01'])[v+1]
                 ELSE (ARRAY[DATE '2026-09-01', DATE '2026-10-01', DATE '2026-12-01'])[v+1] END) AS loaddate
  FROM generate_series(1,12) i CROSS JOIN generate_series(0,2) v
)
INSERT INTO stg.flights (flight_key, flight_date, class_code, price, airline_code, loaddate)
SELECT 'F'||lpad(i::text,3,'0'),
       CASE WHEN i<=4 THEN DATE '2026-03-12' + LEAST(v,1)
            WHEN i<=8 THEN DATE '2026-07-12' + LEAST(v,1)
            ELSE DATE '2026-12-20' + (i-9) + v END,
       CASE WHEN (i+v)%3=0 THEN 'business' ELSE 'economy' END,
       (11000+i*450+v*700)::numeric(12,2),
       (ARRAY['SU','S7','TK'])[((i+v-1)%3)+1], loaddate
FROM versions ON CONFLICT DO NOTHING;

WITH versions AS (
  SELECT i, v, (CASE WHEN i<=4 THEN (ARRAY[DATE '2026-01-01', DATE '2026-02-01', DATE '2026-04-01'])[v+1]
                 WHEN i<=8 THEN (ARRAY[DATE '2026-05-01', DATE '2026-06-01', DATE '2026-09-01'])[v+1]
                 ELSE (ARRAY[DATE '2026-09-01', DATE '2026-10-01', DATE '2026-12-01'])[v+1] END) AS loaddate
  FROM generate_series(1,15) i CROSS JOIN generate_series(0,2) v
)
INSERT INTO stg.visas (visa_key, customer_key, country_code, type_code,
                       issue_date, expiry_date, status_code, price, loaddate)
SELECT 'V'||lpad(i::text,3,'0'), 'C'||lpad((CASE WHEN i <= 12 THEN i ELSE i-12 END)::text,3,'0'),
       (ARRAY['TR','EG','AE','TH','IT','FR'])[((i+v-1)%6)+1],
       CASE WHEN (i+v)%2=0 THEN 'tourist' ELSE 'business' END,
       DATE '2025-01-01' + i + v,
       CASE WHEN i IN (9,11) THEN DATE '2026-12-17' + v
            ELSE DATE '2027-06-01' + i + v END,
       CASE WHEN v=0 THEN 'pending' ELSE 'valid' END,
       (2500+i*80+v*120)::numeric(12,2), loaddate
FROM versions ON CONFLICT DO NOTHING;

WITH versions AS (
  SELECT i, v, (CASE WHEN i<=4 THEN (ARRAY[DATE '2026-01-01', DATE '2026-02-01', DATE '2026-04-01'])[v+1]
                 WHEN i<=8 THEN (ARRAY[DATE '2026-05-01', DATE '2026-06-01', DATE '2026-09-01'])[v+1]
                 ELSE (ARRAY[DATE '2026-09-01', DATE '2026-10-01', DATE '2026-12-01'])[v+1] END) AS loaddate
  FROM generate_series(1,12) i CROSS JOIN generate_series(0,2) v
)
INSERT INTO stg.tours (tour_key, destination_code, start_date, end_date,
                       hotel_key, flight_key, checkin, checkout, loaddate)
SELECT 'T'||lpad(i::text,3,'0'),
       (ARRAY['TR','EG','AE','TH','IT','FR'])[((i+v-1)%6)+1],
       CASE WHEN i<=4 THEN DATE '2026-03-12' + LEAST(v,1)
            WHEN i<=8 THEN DATE '2026-07-12' + LEAST(v,1)
            ELSE DATE '2026-12-20' + (i-9) + v END,
       CASE WHEN i<=4 THEN DATE '2026-03-21' + LEAST(v,1)
            WHEN i<=8 THEN DATE '2026-07-21' + LEAST(v,1)
            ELSE DATE '2026-12-28' + (i-9) + v END,
       'H'||lpad(((((i-1)/4)*4 + ((i-1+v)%4)+1))::text,3,'0'),
       'F'||lpad(i::text,3,'0'),
       CASE WHEN i<=4 THEN DATE '2026-03-15' + LEAST(v,1)
            WHEN i<=8 THEN DATE '2026-07-15' + LEAST(v,1)
            ELSE DATE '2026-12-21' + (i-9) + v END,
       CASE WHEN i<=4 THEN DATE '2026-03-20' + LEAST(v,1)
            WHEN i<=8 THEN DATE '2026-07-20' + LEAST(v,1)
            ELSE DATE '2026-12-27' + (i-9) + v END,
       loaddate
FROM versions ON CONFLICT DO NOTHING;

WITH versions AS (
  SELECT i, v, (CASE WHEN i<=4 THEN (ARRAY[DATE '2026-01-01', DATE '2026-02-01', DATE '2026-04-01'])[v+1]
                 WHEN i<=8 THEN (ARRAY[DATE '2026-05-01', DATE '2026-06-01', DATE '2026-09-01'])[v+1]
                 ELSE (ARRAY[DATE '2026-09-01', DATE '2026-10-01', DATE '2026-12-01'])[v+1] END) AS loaddate
  FROM generate_series(1,12) i CROSS JOIN generate_series(0,2) v
)
INSERT INTO stg.bookings (booking_key, customer_key, tour_key, hotel_key, flight_key,
                          visa_key, created_date, status_code, total, checkin, checkout, seat, loaddate)
SELECT 'B'||lpad(i::text,3,'0'), 'C'||lpad(i::text,3,'0'),
       'T'||lpad(i::text,3,'0'),
       'H'||lpad(((((i-1)/4)*4 +
           ((i-1+(CASE WHEN i<=8 THEN LEAST(v,1) ELSE v END))%4)+1))::text,3,'0'),
       'F'||lpad(i::text,3,'0'), 'V'||lpad(i::text,3,'0'),
       CASE WHEN i<=4 THEN DATE '2026-01-01'+i
            WHEN i<=8 THEN DATE '2026-05-01'+(i-4)
            ELSE DATE '2026-09-01'+(i-8) END,
       CASE WHEN v=0 THEN 'created' WHEN v=1 THEN 'confirmed'
            WHEN i<=8 THEN 'completed' WHEN i=12 THEN 'cancelled' ELSE 'confirmed' END,
       (29000+i*1100+v*2100)::numeric(12,2),
       CASE WHEN i<=4 THEN DATE '2026-03-15'+LEAST(v,1)
            WHEN i<=8 THEN DATE '2026-07-15'+LEAST(v,1)
            ELSE DATE '2026-12-21'+(i-9)+v END,
       CASE WHEN i<=4 THEN DATE '2026-03-20'+LEAST(v,1)
            WHEN i<=8 THEN DATE '2026-07-20'+LEAST(v,1)
            ELSE DATE '2026-12-27'+(i-9)+v END,
       (10+i+(CASE WHEN i<=8 THEN LEAST(v,1) ELSE v END))::text||'A', loaddate
FROM versions ON CONFLICT DO NOTHING;
