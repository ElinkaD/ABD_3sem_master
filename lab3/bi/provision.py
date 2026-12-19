"""Provision SQL datasets, reusable metrics, charts and three Superset dashboards."""

import http.cookiejar
import json
import os
import urllib.error
import urllib.parse
import urllib.request


BASE = os.environ['SUPERSET_URL'].rstrip('/')
PUBLIC_BASE = os.environ.get('PUBLIC_SUPERSET_URL', BASE).rstrip('/')
OPENER = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()))
TOKEN = None
CSRF = None


def api(method, path, payload=None):
    headers = {'Accept': 'application/json'}
    if TOKEN:
        headers['Authorization'] = f'Bearer {TOKEN}'
    if CSRF and method in ('POST', 'PUT', 'DELETE'):
        headers['X-CSRFToken'] = CSRF
    body = None
    if payload is not None:
        headers['Content-Type'] = 'application/json'
        body = json.dumps(payload, ensure_ascii=False).encode('utf-8')
    request = urllib.request.Request(BASE + path, data=body, headers=headers, method=method)
    try:
        with OPENER.open(request, timeout=60) as response:
            raw = response.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as exc:
        raise RuntimeError(f'{method} {path}: HTTP {exc.code}: {exc.read().decode()}') from exc


def find(resource, key, value):
    query = urllib.parse.quote('(page_size:100)')
    rows = api('GET', f'/api/v1/{resource}/?q={query}').get('result', [])
    return next((row for row in rows if row.get(key) == value), None)


def make_metric(name, expression, label):
    return {'metric_name': name, 'expression': expression,
            'verbose_name': label, 'description': label}


DATASETS = {
    'lab3_bookings': {
        'sql': '''SELECT b.booking_key, b.created_date, b.status_code, b.destination_name,
                         c.service_cost
                  FROM mart.operational_bookings b
                  JOIN mart.booking_cost_at_creation c USING (booking_key)''',
        'metrics': [make_metric('booking_count', 'COUNT(*)', 'Число бронирований'),
                    make_metric('average_cost', 'AVG(service_cost)', 'Средняя стоимость при бронировании')],
    },
    'lab3_hotel_monthly': {
        'sql': "SELECT to_char(month, 'YYYY-MM') AS month_label, hotel_name, booked_nights FROM mart.hotel_monthly",
        'metrics': [make_metric('nights', 'SUM(booked_nights)', 'Ночей')],
    },
    'lab3_completed_stays': {
        'sql': 'SELECT hotel_name, nights FROM mart.completed_stays',
        'metrics': [make_metric('average_nights', 'AVG(nights)', 'Средняя длительность')],
    },
    'lab3_visa_problems': {
        'sql': '''SELECT customer_name, booking_key, tour_key, visa_key,
                         departure_date, visa_expiry_date FROM mart.visa_problems''',
        'metrics': [make_metric('problem_count', 'COUNT(*)', 'Проблемные вылеты')],
    },
    'lab3_visa_risk': {
        'sql': 'SELECT departure_date, visa_result FROM mart.visa_risk_distribution',
        'metrics': [make_metric('tour_count', 'COUNT(*)', 'Число туров')],
    },
}


def chart(name, dataset, viz_type, form_data, dashboard_id):
    found = find('chart', 'slice_name', name)
    params = {'viz_type': viz_type, 'datasource': f'{dataset}__table',
              'time_range': 'No filter', 'row_limit': 10000, **form_data}
    if found:
        chart_id = found['id']
    else:
        result = api('POST', '/api/v1/chart/', {
            'slice_name': name, 'datasource_id': dataset, 'datasource_type': 'table',
            'viz_type': viz_type, 'params': json.dumps(params), 'dashboards': [dashboard_id],
        })
        chart_id = result['id']
    params['slice_id'] = chart_id
    if viz_type == 'heatmap_v2':
        dimensions = [form_data['x_axis'], form_data['groupby']]
    else:
        dimensions = form_data.get('all_columns') or form_data.get('groupby') or []
    if isinstance(dimensions, str):
        dimensions = [dimensions]
    if not dimensions:
        dimensions = [key for key in ('x_axis', 'all_columns_x', 'all_columns_y')
                      if key in form_data]
        dimensions = [form_data[key] for key in dimensions]
    metrics = form_data.get('metrics') or ([form_data['metric']] if 'metric' in form_data else [])
    query_context = {
        'datasource': {'id': dataset, 'type': 'table'}, 'force': False,
        'queries': [{
            'time_range': 'No filter', 'granularity': None, 'filters': [],
            'extras': {'time_grain_sqla': None, 'having': '', 'where': ''},
            'applied_time_extras': {}, 'columns': dimensions, 'metrics': metrics,
            'annotation_layers': [], 'row_limit': params['row_limit'], 'series_limit': 0,
            'order_desc': True, 'url_params': {}, 'custom_params': {},
            'custom_form_data': {},
        }],
        'form_data': params, 'result_format': 'json', 'result_type': 'full',
    }
    api('PUT', f'/api/v1/chart/{chart_id}', {
        'viz_type': viz_type, 'params': json.dumps(params),
        'query_context': json.dumps(query_context),
    })
    return chart_id


def layout(charts):
    root = {'DASHBOARD_VERSION_KEY': 'v2',
            'ROOT_ID': {'type': 'ROOT', 'id': 'ROOT_ID', 'children': ['GRID_ID']},
            'GRID_ID': {'type': 'GRID', 'id': 'GRID_ID', 'children': [], 'parents': ['ROOT_ID']}}
    for row_number, row_charts in enumerate((charts[i:i+2] for i in range(0, len(charts), 2)), 1):
        row_id = f'ROW-{row_number}'
        root['GRID_ID']['children'].append(row_id)
        root[row_id] = {'type': 'ROW', 'id': row_id, 'children': [],
                        'parents': ['ROOT_ID', 'GRID_ID'],
                        'meta': {'background': 'BACKGROUND_TRANSPARENT'}}
        for chart_id, name in row_charts:
            block_id = f'CHART-{chart_id}'
            root[row_id]['children'].append(block_id)
            root[block_id] = {'type': 'CHART', 'id': block_id, 'children': [],
                              'parents': ['ROOT_ID', 'GRID_ID', row_id],
                              'meta': {'chartId': chart_id, 'width': 6, 'height': 50,
                                       'sliceName': name}}
    return json.dumps(root)


def dashboard(name):
    found = find('dashboard', 'dashboard_title', name)
    if found:
        return found['id']
    return api('POST', '/api/v1/dashboard/', {'dashboard_title': name,
               'published': True})['id']


def main():
    global TOKEN, CSRF
    TOKEN = api('POST', '/api/v1/security/login', {
        'username': os.environ['SUPERSET_USER'], 'password': os.environ['SUPERSET_PASSWORD'],
        'provider': 'db', 'refresh': True,
    })['access_token']
    CSRF = api('GET', '/api/v1/security/csrf_token/')['result']

    db = find('database', 'database_name', 'Travel Anchor Lab')
    db_id = db['id'] if db else api('POST', '/api/v1/database/', {
        'database_name': 'Travel Anchor Lab', 'sqlalchemy_uri': os.environ['TRAVEL_DB_URI'],
        'expose_in_sqllab': True,
    })['id']
    datasets = {}
    for name, spec in DATASETS.items():
        existing = find('dataset', 'table_name', name)
        dataset_id = existing['id'] if existing else api('POST', '/api/v1/dataset/', {
            'database': db_id, 'table_name': name, 'sql': spec['sql'],
            'schema': 'mart',
        })['id']
        if existing:
            detail = api('GET', f'/api/v1/dataset/{dataset_id}')['result']
            if detail.get('sql') != spec['sql']:
                api('PUT', f'/api/v1/dataset/{dataset_id}', {'sql': spec['sql']})
        api('PUT', f'/api/v1/dataset/{dataset_id}/refresh')
        detail = api('GET', f'/api/v1/dataset/{dataset_id}')['result']
        metric_fields = {'id', 'metric_name', 'expression', 'verbose_name',
                         'description', 'metric_type', 'd3format', 'extra'}
        metrics = [{k: v for k, v in metric.items() if k in metric_fields}
                   for metric in (detail.get('metrics') or [])]
        known = {metric['metric_name'] for metric in metrics}
        additions = [m for m in spec['metrics'] if m['metric_name'] not in known]
        if additions:
            api('PUT', f'/api/v1/dataset/{dataset_id}', {
                'metrics': metrics + additions,
            })
        datasets[name] = dataset_id

    specs = [
        ('Операционные метрики', [
            ('Новые бронирования по дням', 'lab3_bookings', 'echarts_timeseries_line',
             {'x_axis': 'created_date', 'metrics': ['booking_count']}),
            ('Средняя стоимость тура при бронировании', 'lab3_bookings', 'big_number_total',
             {'metric': 'average_cost'}),
            ('Топ-5 направлений', 'lab3_bookings', 'echarts_timeseries_bar',
             {'x_axis': 'destination_name', 'metrics': ['booking_count'], 'row_limit': 5,
              'orientation': 'horizontal',
              'sort_series_type': 'sum', 'sort_series_ascending': False}),
        ]),
        ('Загрузка отелей', [
            ('Ночи по месяцам и отелям', 'lab3_hotel_monthly', 'heatmap_v2',
             {'x_axis': 'month_label', 'groupby': 'hotel_name', 'metric': 'nights',
              'normalize_across': 'heatmap', 'show_values': True}),
            ('Средняя длительность проживания', 'lab3_completed_stays', 'echarts_timeseries_bar',
             {'x_axis': 'hotel_name', 'metrics': ['average_nights'],
              'orientation': 'horizontal'}),
        ]),
        ('Проблемы с визами', [
            ('Клиенты с просроченными визами', 'lab3_visa_problems', 'table',
             {'query_mode': 'raw', 'all_columns': ['customer_name','booking_key',
                'departure_date','visa_expiry_date'], 'row_limit': 100}),
            ('Доля туров с визовой проблемой', 'lab3_visa_risk', 'pie',
             {'groupby': ['visa_result'], 'metric': 'tour_count'}),
        ]),
    ]
    for dashboard_name, items in specs:
        dashboard_id = dashboard(dashboard_name)
        charts = []
        for name, dataset_name, viz_type, params in items:
            chart_id = chart(name, datasets[dataset_name], viz_type, params, dashboard_id)
            charts.append((chart_id, name))
        api('PUT', f'/api/v1/dashboard/{dashboard_id}', {
            'position_json': layout(charts),
            'published': True,
        })
        for chart_id, name in charts:
            result = api('GET', f'/api/v1/chart/{chart_id}/data/')
            rows = sum(len(query.get('data') or []) for query in result.get('result', []))
            if rows == 0 and os.environ.get('BI_VALIDATE_NONEMPTY') == '1':
                raise RuntimeError(f'Chart returned no rows: {name}')
            print(f'Validated chart {name}: {rows} rows')
        print(f'Created dashboard {dashboard_name}: {PUBLIC_BASE}/superset/dashboard/{dashboard_id}/')


if __name__ == '__main__':
    main()
