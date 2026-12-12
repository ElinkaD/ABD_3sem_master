"""Daily staging -> anchors -> independent SCD2 attributes -> historical ties."""

from datetime import timedelta

import pendulum
from airflow import DAG
from airflow.operators.python import PythonOperator
from airflow.utils.task_group import TaskGroup

from common.anchor_loader import (
    ANCHOR_SOURCES, ATTRIBUTES, TIES,
    load_anchor, load_attribute, load_tie, verify_staging,
)


with DAG(
    dag_id='anchor.LOAD_TRAVEL',
    description='Daily travel anchor model from staged snapshots',
    schedule='0 3 * * *',
    start_date=pendulum.datetime(2026, 10, 1, tz='Europe/Moscow'),
    catchup=False,
    max_active_runs=1,
    is_paused_upon_creation=False,
    default_args={'retries': 1, 'retry_delay': timedelta(seconds=30)},
    tags=['lab3', 'stg', 'anchor', 'scd2'],
) as dag:
    staging = PythonOperator(
        task_id='verify_staging', python_callable=verify_staging,
        execution_timeout=timedelta(minutes=5), do_xcom_push=False,
    )

    with TaskGroup('anchors') as anchors:
        for name in ANCHOR_SOURCES:
            PythonOperator(
                task_id=f'load_{name}', python_callable=load_anchor,
                op_kwargs={'entity': name}, execution_timeout=timedelta(minutes=5),
                do_xcom_push=False,
            )

    with TaskGroup('attributes') as attributes:
        for name in ATTRIBUTES:
            PythonOperator(
                task_id=f'load_{name}', python_callable=load_attribute,
                op_kwargs={'name': name}, execution_timeout=timedelta(minutes=5),
                do_xcom_push=False,
            )

    with TaskGroup('ties') as ties:
        for name in TIES:
            PythonOperator(
                task_id=f'load_{name}', python_callable=load_tie,
                op_kwargs={'name': name}, execution_timeout=timedelta(minutes=5),
                do_xcom_push=False,
            )

    staging >> anchors >> attributes >> ties
