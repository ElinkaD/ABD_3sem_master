-- Replace H001 with the hotel business key of interest.
SELECT hotel_key, value AS nightly_price, validfrom, validto, datestartdag
FROM attr.hotel_price
WHERE hotel_key='H001'
ORDER BY validfrom;
