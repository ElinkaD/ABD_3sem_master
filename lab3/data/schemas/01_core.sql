CREATE EXTENSION IF NOT EXISTS btree_gist;
ALTER DATABASE travel SET timezone TO 'Europe/Moscow';
CREATE SCHEMA IF NOT EXISTS stg;
CREATE SCHEMA IF NOT EXISTS knot;
CREATE SCHEMA IF NOT EXISTS anchor;
CREATE SCHEMA IF NOT EXISTS attr;
CREATE SCHEMA IF NOT EXISTS tie;
CREATE SCHEMA IF NOT EXISTS etl;
CREATE SCHEMA IF NOT EXISTS mart;

CREATE TABLE IF NOT EXISTS knot.country (code text PRIMARY KEY, name text NOT NULL UNIQUE);
CREATE TABLE IF NOT EXISTS knot.visa_type (code text PRIMARY KEY, name text NOT NULL UNIQUE);
CREATE TABLE IF NOT EXISTS knot.flight_class (code text PRIMARY KEY, name text NOT NULL UNIQUE);
CREATE TABLE IF NOT EXISTS knot.booking_status (code text PRIMARY KEY, name text NOT NULL UNIQUE);
CREATE TABLE IF NOT EXISTS knot.visa_status (code text PRIMARY KEY, name text NOT NULL UNIQUE);
CREATE TABLE IF NOT EXISTS knot.airline (code text PRIMARY KEY, name text NOT NULL UNIQUE);

-- Business keys and technical audit timestamp only. Every descriptive value is in attr.
DO $$
DECLARE entity text;
BEGIN
  FOREACH entity IN ARRAY ARRAY['customer','hotel','flight','visa','tour','booking'] LOOP
    EXECUTE format('CREATE TABLE IF NOT EXISTS anchor.%I (%I text PRIMARY KEY, datestartdag timestamptz NOT NULL)',
                   entity, entity || '_key');
  END LOOP;
END $$;

CREATE TABLE IF NOT EXISTS stg.customers (
  customer_key text NOT NULL, full_name text NOT NULL, passport text NOT NULL,
  loaddate date NOT NULL, PRIMARY KEY (customer_key, loaddate)
);
CREATE TABLE IF NOT EXISTS stg.hotels (
  hotel_key text NOT NULL, name text NOT NULL, address text NOT NULL,
  stars smallint NOT NULL CHECK (stars BETWEEN 1 AND 5), price numeric(12,2) NOT NULL CHECK (price >= 0),
  loaddate date NOT NULL, PRIMARY KEY (hotel_key, loaddate)
);
CREATE TABLE IF NOT EXISTS stg.flights (
  flight_key text NOT NULL, flight_date date NOT NULL, class_code text NOT NULL,
  price numeric(12,2) NOT NULL CHECK (price >= 0), airline_code text NOT NULL,
  loaddate date NOT NULL, PRIMARY KEY (flight_key, loaddate)
);
CREATE TABLE IF NOT EXISTS stg.visas (
  visa_key text NOT NULL, customer_key text NOT NULL, country_code text NOT NULL,
  type_code text NOT NULL, issue_date date NOT NULL, expiry_date date NOT NULL,
  status_code text NOT NULL, price numeric(12,2) NOT NULL CHECK (price >= 0),
  loaddate date NOT NULL, PRIMARY KEY (visa_key, loaddate),
  CHECK (expiry_date >= issue_date)
);
CREATE TABLE IF NOT EXISTS stg.tours (
  tour_key text NOT NULL, destination_code text NOT NULL, start_date date NOT NULL,
  end_date date NOT NULL, hotel_key text NOT NULL, flight_key text NOT NULL,
  checkin date NOT NULL, checkout date NOT NULL, loaddate date NOT NULL,
  PRIMARY KEY (tour_key, loaddate), CHECK (end_date > start_date), CHECK (checkout > checkin)
);
CREATE TABLE IF NOT EXISTS stg.bookings (
  booking_key text NOT NULL, customer_key text NOT NULL, tour_key text NOT NULL,
  hotel_key text NOT NULL, flight_key text NOT NULL, visa_key text NOT NULL,
  created_date date NOT NULL, status_code text NOT NULL, total numeric(12,2) NOT NULL,
  checkin date NOT NULL, checkout date NOT NULL, seat text NOT NULL, loaddate date NOT NULL,
  PRIMARY KEY (booking_key, loaddate), CHECK (total >= 0), CHECK (checkout > checkin)
);

CREATE TABLE IF NOT EXISTS etl.load_runs (
  id bigserial PRIMARY KEY, dag_id text NOT NULL, task_id text NOT NULL,
  datestartdag timestamptz NOT NULL, started_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  finished_at timestamptz, status text NOT NULL DEFAULT 'running',
  inserted_count integer NOT NULL DEFAULT 0, closed_count integer NOT NULL DEFAULT 0,
  error text, CHECK (status IN ('running','success','failed'))
);
CREATE TABLE IF NOT EXISTS etl.change_log (
  id bigserial PRIMARY KEY, run_id bigint NOT NULL REFERENCES etl.load_runs(id),
  target_table text NOT NULL, business_key text NOT NULL, loaddate date NOT NULL,
  operation text NOT NULL CHECK (operation IN ('insert','close')),
  old_value jsonb, new_value jsonb, changed_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

-- Each historical attribute is physically independent, including knot references.
DO $$
DECLARE spec record;
BEGIN
  FOR spec IN
    SELECT * FROM (VALUES
      ('customer','full_name','text'), ('customer','passport','text'),
      ('hotel','name','text'), ('hotel','address','text'), ('hotel','stars','smallint'), ('hotel','price','numeric(12,2)'),
      ('flight','date','date'), ('flight','class','text'), ('flight','price','numeric(12,2)'), ('flight','airline','text'),
      ('visa','country','text'), ('visa','type','text'), ('visa','issue_date','date'),
      ('visa','expiry_date','date'), ('visa','status','text'), ('visa','price','numeric(12,2)'),
      ('tour','destination','text'), ('tour','start_date','date'), ('tour','end_date','date'),
      ('booking','created_date','date'), ('booking','status','text'), ('booking','total','numeric(12,2)')
    ) AS x(entity, property, data_type)
  LOOP
    EXECUTE format(
      'CREATE TABLE IF NOT EXISTS attr.%I (%I text NOT NULL REFERENCES anchor.%I(%I),
        value %s NOT NULL, validfrom date NOT NULL, validto date,
        datestartdag timestamptz NOT NULL, PRIMARY KEY (%I, validfrom),
        CHECK (validto IS NULL OR validto >= validfrom),
        EXCLUDE USING gist (%I WITH =, daterange(validfrom, coalesce(validto, ''infinity''::date), ''[]'') WITH &&))',
      spec.entity || '_' || spec.property, spec.entity || '_key', spec.entity,
      spec.entity || '_key', spec.data_type, spec.entity || '_key', spec.entity || '_key');
  END LOOP;
END $$;

-- Knot-backed attributes keep their own history while validating reference codes.
DO $$
DECLARE spec record;
BEGIN
  FOR spec IN SELECT * FROM (VALUES
      ('visa_country','country'), ('tour_destination','country'),
      ('visa_type','visa_type'), ('visa_status','visa_status'),
      ('flight_class','flight_class'), ('flight_airline','airline'),
      ('booking_status','booking_status')
    ) AS x(attribute_name, knot_name)
  LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_constraint
                   WHERE conname='fk_'||spec.attribute_name||'_knot') THEN
      EXECUTE format('ALTER TABLE attr.%I ADD CONSTRAINT %I FOREIGN KEY (value) REFERENCES knot.%I(code)',
                     spec.attribute_name, 'fk_'||spec.attribute_name||'_knot', spec.knot_name);
    END IF;
  END LOOP;
END $$;

CREATE TABLE IF NOT EXISTS tie.customer_visa (
  visa_key text NOT NULL REFERENCES anchor.visa, customer_key text NOT NULL REFERENCES anchor.customer,
  validfrom date NOT NULL, validto date, datestartdag timestamptz NOT NULL,
  PRIMARY KEY (visa_key, validfrom), CHECK (validto IS NULL OR validto >= validfrom),
  EXCLUDE USING gist (visa_key WITH =, daterange(validfrom, coalesce(validto, 'infinity'::date), '[]') WITH &&)
);
CREATE TABLE IF NOT EXISTS tie.customer_booking (
  booking_key text NOT NULL REFERENCES anchor.booking, customer_key text NOT NULL REFERENCES anchor.customer,
  validfrom date NOT NULL, validto date, datestartdag timestamptz NOT NULL,
  PRIMARY KEY (booking_key, validfrom), CHECK (validto IS NULL OR validto >= validfrom),
  EXCLUDE USING gist (booking_key WITH =, daterange(validfrom, coalesce(validto, 'infinity'::date), '[]') WITH &&)
);
CREATE TABLE IF NOT EXISTS tie.tour_booking (
  booking_key text NOT NULL REFERENCES anchor.booking, tour_key text NOT NULL REFERENCES anchor.tour,
  validfrom date NOT NULL, validto date, datestartdag timestamptz NOT NULL,
  PRIMARY KEY (booking_key, validfrom), CHECK (validto IS NULL OR validto >= validfrom),
  EXCLUDE USING gist (booking_key WITH =, daterange(validfrom, coalesce(validto, 'infinity'::date), '[]') WITH &&)
);
CREATE TABLE IF NOT EXISTS tie.tour_hotel (
  tour_key text NOT NULL REFERENCES anchor.tour, hotel_key text NOT NULL REFERENCES anchor.hotel,
  checkin date NOT NULL, checkout date NOT NULL, validfrom date NOT NULL, validto date,
  datestartdag timestamptz NOT NULL, PRIMARY KEY (tour_key, validfrom),
  CHECK (checkout > checkin), CHECK (validto IS NULL OR validto >= validfrom),
  EXCLUDE USING gist (tour_key WITH =, daterange(validfrom, coalesce(validto, 'infinity'::date), '[]') WITH &&)
);
CREATE TABLE IF NOT EXISTS tie.tour_flight (
  tour_key text NOT NULL REFERENCES anchor.tour, flight_key text NOT NULL REFERENCES anchor.flight,
  validfrom date NOT NULL, validto date, datestartdag timestamptz NOT NULL,
  PRIMARY KEY (tour_key, validfrom), CHECK (validto IS NULL OR validto >= validfrom),
  EXCLUDE USING gist (tour_key WITH =, daterange(validfrom, coalesce(validto, 'infinity'::date), '[]') WITH &&)
);
CREATE TABLE IF NOT EXISTS tie.booking_hotel (
  booking_key text NOT NULL REFERENCES anchor.booking, hotel_key text NOT NULL REFERENCES anchor.hotel,
  checkin date NOT NULL, checkout date NOT NULL, validfrom date NOT NULL, validto date,
  datestartdag timestamptz NOT NULL, PRIMARY KEY (booking_key, validfrom),
  CHECK (checkout > checkin), CHECK (validto IS NULL OR validto >= validfrom),
  EXCLUDE USING gist (booking_key WITH =, daterange(validfrom, coalesce(validto, 'infinity'::date), '[]') WITH &&)
);
CREATE TABLE IF NOT EXISTS tie.booking_flight (
  booking_key text NOT NULL REFERENCES anchor.booking, flight_key text NOT NULL REFERENCES anchor.flight,
  seat text NOT NULL, validfrom date NOT NULL, validto date, datestartdag timestamptz NOT NULL,
  PRIMARY KEY (booking_key, validfrom), CHECK (validto IS NULL OR validto >= validfrom),
  EXCLUDE USING gist (booking_key WITH =, daterange(validfrom, coalesce(validto, 'infinity'::date), '[]') WITH &&)
);
CREATE TABLE IF NOT EXISTS tie.booking_visa (
  booking_key text NOT NULL REFERENCES anchor.booking, visa_key text NOT NULL REFERENCES anchor.visa,
  validfrom date NOT NULL, validto date, datestartdag timestamptz NOT NULL,
  PRIMARY KEY (booking_key, validfrom), CHECK (validto IS NULL OR validto >= validfrom),
  EXCLUDE USING gist (booking_key WITH =, daterange(validfrom, coalesce(validto, 'infinity'::date), '[]') WITH &&)
);
