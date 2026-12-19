"""Idempotent, date-effective SCD2 loading for the lab 3 anchor model."""

import json
from contextlib import closing
from datetime import datetime, timedelta, timezone

from airflow.providers.postgres.hooks.postgres import PostgresHook
from psycopg2 import sql
from psycopg2.extras import Json


ANCHOR_SOURCES = {
    'customer': [('customers', 'customer_key'), ('visas', 'customer_key'), ('bookings', 'customer_key')],
    'hotel': [('hotels', 'hotel_key'), ('tours', 'hotel_key'), ('bookings', 'hotel_key')],
    'flight': [('flights', 'flight_key'), ('tours', 'flight_key'), ('bookings', 'flight_key')],
    'visa': [('visas', 'visa_key'), ('bookings', 'visa_key')],
    'tour': [('tours', 'tour_key'), ('bookings', 'tour_key')],
    'booking': [('bookings', 'booking_key')],
}

# target attribute -> staging table, staging value column
ATTRIBUTES = {
    'customer_full_name': ('customers', 'full_name'),
    'customer_passport': ('customers', 'passport'),
    'hotel_name': ('hotels', 'name'),
    'hotel_address': ('hotels', 'address'),
    'hotel_stars': ('hotels', 'stars'),
    'hotel_price': ('hotels', 'price'),
    'flight_date': ('flights', 'flight_date'),
    'flight_class': ('flights', 'class_code'),
    'flight_price': ('flights', 'price'),
    'flight_airline': ('flights', 'airline_code'),
    'visa_country': ('visas', 'country_code'),
    'visa_type': ('visas', 'type_code'),
    'visa_issue_date': ('visas', 'issue_date'),
    'visa_expiry_date': ('visas', 'expiry_date'),
    'visa_status': ('visas', 'status_code'),
    'visa_price': ('visas', 'price'),
    'tour_destination': ('tours', 'destination_code'),
    'tour_start_date': ('tours', 'start_date'),
    'tour_end_date': ('tours', 'end_date'),
    'booking_created_date': ('bookings', 'created_date'),
    'booking_status': ('bookings', 'status_code'),
    'booking_total': ('bookings', 'total'),
}

# target tie -> staging table, stable driving key, relationship value columns
TIES = {
    'customer_visa': ('visas', 'visa_key', ['customer_key']),
    'customer_booking': ('bookings', 'booking_key', ['customer_key']),
    'tour_booking': ('bookings', 'booking_key', ['tour_key']),
    'tour_hotel': ('tours', 'tour_key', ['hotel_key', 'checkin', 'checkout']),
    'tour_flight': ('tours', 'tour_key', ['flight_key']),
    'booking_hotel': ('bookings', 'booking_key', ['hotel_key', 'checkin', 'checkout']),
    'booking_flight': ('bookings', 'booking_key', ['flight_key', 'seat']),
    'booking_visa': ('bookings', 'booking_key', ['visa_key']),
}


def _context(context):
    dag_run = context['dag_run']
    datestartdag = dag_run.start_date or context['ti'].start_date or datetime.now(timezone.utc)
    return datestartdag, context['data_interval_end'].date(), dag_run.dag_id, context['task'].task_id


def _audit_start(conn, context):
    datestartdag, _, dag_id, task_id = _context(context)
    with conn.cursor() as cur:
        cur.execute(
            """INSERT INTO etl.load_runs (dag_id, task_id, datestartdag)
               VALUES (%s,%s,%s) RETURNING id""",
            (dag_id, task_id, datestartdag),
        )
        run_id = cur.fetchone()[0]
    conn.commit()
    return run_id


def _change(cur, run_id, table, key, day, operation, old, new):
    serialize = lambda value: json.dumps(value, default=str, ensure_ascii=False)
    cur.execute(
        """INSERT INTO etl.change_log
           (run_id, target_table, business_key, loaddate, operation, old_value, new_value)
           VALUES (%s,%s,%s,%s,%s,%s,%s)""",
        (run_id, table, key, day, operation,
         Json(old, dumps=serialize) if old is not None else None,
         Json(new, dumps=serialize) if new is not None else None),
    )


def _run(work, context):
    with closing(PostgresHook(postgres_conn_id='pg_travel').get_conn()) as conn:
        run_id = _audit_start(conn, context)
        try:
            with conn:
                with conn.cursor() as cur:
                    inserted, closed = work(cur, run_id)
                    cur.execute(
                        """UPDATE etl.load_runs SET status='success', inserted_count=%s,
                           closed_count=%s, finished_at=clock_timestamp() WHERE id=%s""",
                        (inserted, closed, run_id),
                    )
        except Exception as exc:
            conn.rollback()
            with conn:
                with conn.cursor() as cur:
                    cur.execute(
                        """UPDATE etl.load_runs SET status='failed', error=%s,
                           finished_at=clock_timestamp() WHERE id=%s""",
                        (str(exc)[:4000], run_id),
                    )
            raise


def verify_staging(**context):
    _, cutoff, _, _ = _context(context)

    def work(cur, _):
        sources = {
            'customers': 'customer_key', 'hotels': 'hotel_key',
            'flights': 'flight_key', 'visas': 'visa_key',
            'tours': 'tour_key', 'bookings': 'booking_key',
        }
        for table, key_column in sources.items():
            cur.execute(
                sql.SQL('SELECT count(DISTINCT {}) FROM stg.{} WHERE loaddate <= %s').format(
                    sql.Identifier(key_column), sql.Identifier(table)), (cutoff,))
            count = cur.fetchone()[0]
            if count < 10:
                raise ValueError(f'{table}: expected at least 10 business keys, found {count}')
        cur.execute(
            """SELECT b.booking_key FROM stg.bookings b
               LEFT JOIN LATERAL (
                 SELECT v.customer_key FROM stg.visas v
                 WHERE v.visa_key=b.visa_key AND v.loaddate<=b.loaddate
                 ORDER BY v.loaddate DESC LIMIT 1
               ) v ON TRUE
               WHERE b.loaddate<=%s AND (v.customer_key IS NULL OR
                                           v.customer_key<>b.customer_key)
               LIMIT 1""", (cutoff,))
        invalid = cur.fetchone()
        if invalid:
            raise ValueError(f'Booking {invalid[0]} references a visa of another customer')
        return 0, 0

    return _run(work, context)


def load_anchor(entity, **context):
    if entity not in ANCHOR_SOURCES:
        raise ValueError(entity)
    datestartdag, cutoff, _, _ = _context(context)

    def work(cur, run_id):
        inserted = 0
        for source, column in ANCHOR_SOURCES[entity]:
            query = sql.SQL(
                'INSERT INTO anchor.{} ({}, datestartdag) '
                'SELECT DISTINCT {}, %s FROM stg.{} WHERE loaddate <= %s '
                'ON CONFLICT ({}) DO NOTHING RETURNING {}'
            ).format(sql.Identifier(entity), sql.Identifier(entity + '_key'),
                     sql.Identifier(column), sql.Identifier(source),
                     sql.Identifier(entity + '_key'), sql.Identifier(entity + '_key'))
            cur.execute(query, (datestartdag, cutoff))
            keys = [row[0] for row in cur.fetchall()]
            inserted += len(keys)
            for key in keys:
                _change(cur, run_id, f'anchor.{entity}', key, cutoff, 'insert', None, {'key': key})
        return inserted, 0

    return _run(work, context)


def _load_scd(cur, run_id, schema, target, source, key_column, value_columns, cutoff, datestartdag):
    target_name = f'{schema}.{target}'
    fields = [key_column, *value_columns, 'loaddate']
    cur.execute(
        sql.SQL('SELECT {} FROM stg.{} WHERE loaddate <= %s ORDER BY loaddate, {}').format(
            sql.SQL(', ').join(map(sql.Identifier, fields)), sql.Identifier(source),
            sql.Identifier(key_column)), (cutoff,))
    events = cur.fetchall()
    inserted = closed = 0
    for row in events:
        key, values, day = row[0], tuple(row[1:-1]), row[-1]
        cur.execute(
            sql.SQL('SELECT {}, validfrom, validto FROM {}.{} '
                    'WHERE {}=%s AND validfrom<=%s AND (validto IS NULL OR validto>=%s) '
                    'FOR UPDATE').format(
                sql.SQL(', ').join(map(sql.Identifier, value_columns)),
                sql.Identifier(schema), sql.Identifier(target), sql.Identifier(key_column)),
            (key, day, day),
        )
        previous = cur.fetchone()
        if previous is not None and tuple(previous[:len(values)]) == values:
            continue
        if previous is not None:
            old_values = dict(zip(value_columns, previous[:len(values)]))
            old_from, old_to = previous[-2:]
            if old_to is not None or old_from >= day:
                raise ValueError(f'Out-of-order correction to {target_name}: {key} at {day}')
            if target == 'customer_visa':
                raise ValueError(f'Visa ownership cannot change: {key}')
            cur.execute(
                sql.SQL('UPDATE {}.{} SET validto=%s WHERE {}=%s AND validfrom=%s').format(
                    sql.Identifier(schema), sql.Identifier(target), sql.Identifier(key_column)),
                (day - timedelta(days=1), key, old_from),
            )
            closed += 1
            _change(cur, run_id, target_name, key, day, 'close', old_values, None)
        new_values = dict(zip(value_columns, values))
        insert_fields = [key_column, *value_columns, 'validfrom', 'datestartdag']
        cur.execute(
            sql.SQL('INSERT INTO {}.{} ({}) VALUES ({})').format(
                sql.Identifier(schema), sql.Identifier(target),
                sql.SQL(', ').join(map(sql.Identifier, insert_fields)),
                sql.SQL(', ').join(sql.Placeholder() for _ in insert_fields)),
            (key, *values, day, datestartdag),
        )
        inserted += 1
        _change(cur, run_id, target_name, key, day, 'insert', None, new_values)
    return inserted, closed


def load_attribute(name, **context):
    source, source_column = ATTRIBUTES[name]
    entity = name.split('_', 1)[0]
    datestartdag, cutoff, _, _ = _context(context)

    def work(cur, run_id):
        # Staging has its own field name; the target always calls it "value".
        cur.execute(
            sql.SQL('SELECT {}, {}, loaddate FROM stg.{} WHERE loaddate <= %s '
                    'ORDER BY loaddate, {}').format(
                sql.Identifier(entity + '_key'), sql.Identifier(source_column),
                sql.Identifier(source), sql.Identifier(entity + '_key')), (cutoff,))
        events = cur.fetchall()
        inserted = closed = 0
        for key, value, day in events:
            cur.execute(
                sql.SQL('SELECT value, validfrom, validto FROM attr.{} WHERE {}=%s '
                        'AND validfrom<=%s AND (validto IS NULL OR validto>=%s) FOR UPDATE').format(
                    sql.Identifier(name), sql.Identifier(entity + '_key')), (key, day, day))
            previous = cur.fetchone()
            if previous is not None and previous[0] == value:
                continue
            if previous is not None:
                old_value, old_from, old_to = previous
                if old_to is not None or old_from >= day:
                    raise ValueError(f'Out-of-order correction to attr.{name}: {key} at {day}')
                cur.execute(
                    sql.SQL('UPDATE attr.{} SET validto=%s WHERE {}=%s AND validfrom=%s').format(
                        sql.Identifier(name), sql.Identifier(entity + '_key')),
                    (day - timedelta(days=1), key, old_from))
                closed += 1
                _change(cur, run_id, f'attr.{name}', key, day, 'close', {'value': old_value}, None)
            cur.execute(
                sql.SQL('INSERT INTO attr.{} ({}, value, validfrom, datestartdag) '
                        'VALUES (%s,%s,%s,%s)').format(
                    sql.Identifier(name), sql.Identifier(entity + '_key')),
                (key, value, day, datestartdag))
            inserted += 1
            _change(cur, run_id, f'attr.{name}', key, day, 'insert', None, {'value': value})
        return inserted, closed

    return _run(work, context)


def load_tie(name, **context):
    source, key_column, value_columns = TIES[name]
    datestartdag, cutoff, _, _ = _context(context)
    return _run(lambda cur, run_id: _load_scd(
        cur, run_id, 'tie', name, source, key_column, value_columns, cutoff, datestartdag), context)
