# Лабораторная работа 3. Якорная модель туристических данных

## Запуск

Из корня `ABD_3sem_master`:

```powershell
docker compose -f lab3/docker-compose.yml up -d --build --wait
docker compose -f lab3/docker-compose.yml exec airflow cat /opt/airflow/standalone_admin_password.txt
```

- Airflow: http://localhost:8083, логин `admin`, пароль из второй команды.
- Superset: http://localhost:8088, логин `admin`, пароль `admin12345` (можно задать через `SUPERSET_ADMIN_PASSWORD`).
- PostgreSQL: `localhost:5435`, база `travel`, пользователь и пароль `travel`.

Первый запуск создаёт таблицы и три снимка источника в `stg`. DAG `anchor.LOAD_TRAVEL`
стартует ежедневно в 03:00 по Москве. Для немедленного заполнения нажмите **Trigger DAG**
в Airflow или выполните:

```powershell
docker compose -f lab3/docker-compose.yml exec airflow airflow dags trigger anchor.LOAD_TRAVEL
```

Сервис `bi-provision` создаёт SQL-датасеты, метрики, семь виджетов и три дашборда
в Apache Superset. Повторный запуск не создаёт копий объектов.

## Модель и семантика

| Слой | Содержимое |
| --- | --- |
| `stg` | Шесть таблиц снимков с датой события `loaddate` |
| `knot` | Страны, типы виз, классы перелёта, статусы, авиакомпании |
| `anchor` | Только бизнес-ключ и техническая дата запуска `datestartdag` |
| `attr` | По одной таблице на каждый из 22 атрибутов |
| `tie` | По одной таблице на каждую из восьми связей |
| `etl` | Запуски задач и построчный журнал изменений |
| `mart` | SQL-представления для отчётов и BI |

| Якорь | Исторические атрибуты |
| --- | --- |
| Customer | `full_name`, `passport` |
| Hotel | `name`, `address`, `stars`, `price` за ночь |
| Flight | `date`, `class`, `price`, `airline` |
| Visa | `country`, `type`, `issue_date`, `expiry_date`, `status`, `price` |
| Tour | `destination`, `start_date`, `end_date` |
| Booking | `created_date`, `status`, `total` |

Связи: `customer_visa`, `customer_booking`, `tour_booking`, `tour_hotel`,
`tour_flight`, `booking_hotel`, `booking_flight`, `booking_visa`.
Типизированные связи бронирования с услугами дают внешние ключи и исключают
неоднозначный полиморфный `BookingService`.

Все исторические интервалы включают обе границы: `validfrom <= дата <= validto`.
`NULL` в `validto` означает текущую версию. При изменении предыдущая версия
закрывается датой `loaddate - 1`, новая начинается в `loaddate`.
`datestartdag` хранит фактическое время старта DAG независимо от даты события.
Ограничения PostgreSQL запрещают пересечение интервалов одного бизнес-ключа.

Виза принадлежит одному клиенту (`tie.customer_visa` по `visa_key`), при этом
клиент может иметь несколько виз. В демоданных 15 виз для 12 клиентов.
Смена владельца визы отклоняется загрузчиком. Связь тура с отелем описывает
планируемую услугу, а `tie.booking_hotel` хранит фактический выбор при бронировании.
Отель считается загруженным только по действующей версии состоявшегося
бронирования, если дата выезда уже прошла. Исторические переносы и отменённые
бронирования не добавляют ночей.

Поле даты создания бронирования и связи с клиентом/визой обычно имеют одну
версию: их повторное копирование ради искусственной истории исказило бы смысл
модели. Остальные изменяемые атрибуты и связи демонстрируют SCD Type 2 на
трёх снимках источника. Дополнительная цена визы нужна для восстановления
полной стоимости услуг при бронировании. Для проверки просрочки используется
`VisaExpiryDate`: `validto` задаёт срок действия версии записи, а не визы.

## Структура проекта

- `data/schemas/01_core.sql` — DDL, ограничения и журнал.
- `data/seeds/01_demo.sql` — 12–15 бизнес-ключей в каждом якоре, снимки разных дат.
- `dags/anchor/LOAD_TRAVEL.py` — порядок `stg → anchors → attributes → ties`.
- `dags/common/anchor_loader.py` — общая транзакционная загрузка SCD Type 2.
- `data/views/01_marts.sql` — аналитические представления.
- `models/reports/` — семь запросов для отчёта, включая сезонность.
- `bi/provision.py` — SQL-датасеты, метрики и дашборды Superset.

## Проверка

```powershell
docker compose -f lab3/docker-compose.yml exec -T postgres psql -U travel -d travel -v ON_ERROR_STOP=1 -f /models/verify.sql
docker compose -f lab3/docker-compose.yml exec -T postgres psql -U travel -d travel -c "SELECT task_id, sum(inserted_count) FROM etl.load_runs WHERE status='success' GROUP BY task_id;"
```

Повторный Trigger DAG должен завершиться успешно с нулём новых записей в
`etl.change_log`. Примеры SQL-отчётов находятся в `models/reports/`.

## BI-дашборды

| Дашборд | URL | Виджеты |
| --- | --- | --- |
| Операционные метрики | http://localhost:8088/superset/dashboard/1/ | новые бронирования, средняя стоимость при бронировании, топ-5 направлений |
| Загрузка отелей | http://localhost:8088/superset/dashboard/2/ | месячная тепловая карта, средняя длительность проживания |
| Проблемы с визами | http://localhost:8088/superset/dashboard/3/ | список клиентов, доля проблемных туров |

Для проверки, что каждый виджет получает непустые данные после загрузки DAG:

```powershell
docker compose -f lab3/docker-compose.yml run --rm -e BI_VALIDATE_NONEMPTY=1 bi-provision
```

На демоданных получено 12 стоимостей бронирования, 8 состоявшихся проживаний
на 40 ночей и 2 будущих вылета с истёкшей визой. Повторный запуск DAG дал
0 вставок и 0 закрытых версий; журнал изменений остался на 1548 записях.

Superset выбран из-за рабочего процесса [SQL Lab → датасет → метрики →
графики → дашборды](https://superset.apache.org/docs/using-superset/creating-your-first-dashboard/).
Это бесплатный проект с открытым исходным кодом; данный Docker-стенд рассчитан
на локальную лабораторную работу.
