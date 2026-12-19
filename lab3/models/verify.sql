-- Run after anchor.LOAD_TRAVEL; every failed assertion aborts psql with ON_ERROR_STOP=1.
DO $$
DECLARE entity text; count_keys integer;
BEGIN
  FOREACH entity IN ARRAY ARRAY['customer','hotel','flight','visa','tour','booking'] LOOP
    EXECUTE format('SELECT count(*) FROM anchor.%I', entity) INTO count_keys;
    IF count_keys NOT BETWEEN 10 AND 20 THEN
      RAISE EXCEPTION 'anchor.% has % keys, expected 10..20', entity, count_keys;
    END IF;
  END LOOP;
  IF (SELECT count(*) FROM attr.hotel_price WHERE hotel_key='H001') <> 3 THEN
    RAISE EXCEPTION 'Hotel price must have three historical versions';
  END IF;
  IF (SELECT count(*) FROM mart.booking_cost_at_creation) <> 12 THEN
    RAISE EXCEPTION 'Every booking must have a historical service cost';
  END IF;
  IF (SELECT count(*) FROM mart.completed_stays) <> 8 THEN
    RAISE EXCEPTION 'Only eight completed stays should count toward occupancy';
  END IF;
  IF (SELECT coalesce(sum(nights),0) FROM mart.completed_stays) <> 40 THEN
    RAISE EXCEPTION 'Completed stays should contribute exactly 40 nights';
  END IF;
  IF (SELECT count(*) FROM mart.visa_problems) <> 2 THEN
    RAISE EXCEPTION 'Expected two upcoming flights with expired visas';
  END IF;
  IF EXISTS (SELECT visa_key FROM tie.customer_visa GROUP BY visa_key
             HAVING count(DISTINCT customer_key) > 1) THEN
    RAISE EXCEPTION 'A visa cannot belong to multiple customers';
  END IF;
  IF EXISTS (SELECT 1 FROM attr.hotel_price p
             JOIN attr.hotel_price q ON p.hotel_key=q.hotel_key
              AND p.validfrom<q.validfrom
              AND p.validto>=q.validfrom) THEN
    RAISE EXCEPTION 'Overlapping hotel price history';
  END IF;
END $$;
