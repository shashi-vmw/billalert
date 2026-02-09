import os
import json
from google.cloud import bigquery
from google.cloud import logging as cloud_logging
import functions_framework

# Configure Logging
log_client = cloud_logging.Client()
log_client.setup_logging()
import logging

def get_billing_data(project_id, dataset_id, table_id):
    client = bigquery.Client()
    
    # SQL query to compare yesterday's cost vs day before yesterday
    # We filter for cost > 0.1 to avoid noise from tiny SKU usages
    query = f"""
        WITH daily_cost AS (
            SELECT
                sku.description as sku_name,
                service.description as service_name,
                usage_start_time,
                cost
            FROM
                `{project_id}.{dataset_id}.{table_id}`
            WHERE
                usage_start_time >= TIMESTAMP(DATE_SUB(CURRENT_DATE(), INTERVAL 2 DAY))
                AND usage_start_time < TIMESTAMP(CURRENT_DATE())
        ),
        aggregated_daily AS (
            SELECT
                sku_name,
                service_name,
                DATE(usage_start_time) as usage_date,
                SUM(cost) as total_daily_cost
            FROM
                daily_cost
            GROUP BY
                1, 2, 3
        ),
        comparison AS (
            SELECT
                sku_name,
                service_name,
                SUM(CASE WHEN usage_date = DATE_SUB(CURRENT_DATE(), INTERVAL 1 DAY) THEN total_daily_cost ELSE 0 END) as yesterday_cost,
                SUM(CASE WHEN usage_date = DATE_SUB(CURRENT_DATE(), INTERVAL 2 DAY) THEN total_daily_cost ELSE 0 END) as day_before_cost
            FROM
                aggregated_daily
            GROUP BY
                1, 2
        )
        SELECT
            sku_name,
            service_name,
            yesterday_cost,
            day_before_cost,
            CASE
                WHEN day_before_cost > 0 THEN ((yesterday_cost - day_before_cost) / day_before_cost) * 100
                ELSE NULL
            END as percentage_change
        FROM
            comparison
        WHERE
            yesterday_cost > 0.5 -- Minimum daily spend threshold ($0.50) to avoid noise
            AND day_before_cost > 0
            AND ((yesterday_cost - day_before_cost) / day_before_cost) * 100 > 10
        ORDER BY
            percentage_change DESC
    """
    
    query_job = client.query(query)
    results = query_job.result()
    return results

@functions_framework.http
def check_billing_spikes(request):
    """HTTP Cloud Function to check for billing spikes."""
    
    # Get configuration from environment variables
    PROJECT_ID = os.environ.get('GCP_PROJECT_ID')
    DATASET_ID = os.environ.get('BQ_DATASET_ID', 'all_billing_data') # Default dataset name often used
    TABLE_ID = os.environ.get('BQ_TABLE_ID')

    if not all([PROJECT_ID, DATASET_ID, TABLE_ID]):
        logging.error("Missing configuration: GCP_PROJECT_ID, BQ_DATASET_ID, or BQ_TABLE_ID env vars not set.")
        return "Configuration Error", 500

    try:
        logging.info(f"Starting billing analysis for {PROJECT_ID}...")
        results = get_billing_data(PROJECT_ID, DATASET_ID, TABLE_ID)
        
        alerts_found = 0
        for row in results:
            alerts_found += 1
            alert_payload = {
                "alert_type": "BILLING_SPIKE",
                "sku": row.sku_name,
                "service": row.service_name,
                "percentage_increase": f"{row.percentage_change:.2f}%",
                "yesterday_cost": f"${row.yesterday_cost:.2f}",
                "previous_day_cost": f"${row.day_before_cost:.2f}"
            }
            # Log as a structured JSON payload. 
            # In GCP Log Explorer, you can create a Log-Based Alert on jsonPayload.alert_type = "BILLING_SPIKE"
            logging.warning(json.dumps(alert_payload))
            
        if alerts_found == 0:
            logging.info("No SKU usage spikes > 10% detected.")
            return "No alerts detected.", 200
        else:
            msg = f"Analysis complete. {alerts_found} alerts logged."
            logging.info(msg)
            return msg, 200

    except Exception as e:
        logging.exception("Error executing billing check")
        return f"Error: {str(e)}", 500
