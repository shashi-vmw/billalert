# GCP Billing Spike Alerter

This project deploys a Google Cloud Function that checks your Billing Export data daily. If any SKU's cost increases by more than **10%** (compared to the previous day), it logs a warning alert.

## Prerequisites

1.  **Billing Export Enabled**: You must have [Cloud Billing Export to BigQuery](https://cloud.google.com/billing/docs/how-to/export-data-bigquery) enabled.
2.  **GCloud CLI**: Installed and authenticated (`gcloud auth login`).

## Setup & Deployment

1.  **Find your BigQuery Table ID**:
    *   Go to BigQuery in the Console.
    *   Find the dataset created by the Billing Export (e.g., `all_billing_data`).
    *   Find the table named `gcp_billing_export_v1_XXXXXX_XXXXXX_XXXXXX`.

2.  **Set Environment Variables**:
    You need to provide the target Project ID and the BigQuery details.

    ```bash
    export GCP_PROJECT_ID="your-project-id"
    export BQ_DATASET_ID="your_dataset_name" # e.g. all_billing_data
    export BQ_TABLE_ID="gcp_billing_export_v1_XXXXXX_XXXXXX_XXXXXX"
    ```

3.  **Run the Deployment Script**:
    ```bash
    ./deploy.sh
    ```

## How it Works

1.  **Cloud Scheduler** triggers the **Cloud Function** every day at 08:00 UTC.
2.  The function executes a SQL query against your **BigQuery** billing table.
    *   It calculates the cost for "Yesterday" and "Day Before Yesterday".
    *   It filters for SKUs where the cost > $0.50 (to reduce noise).
    *   It checks if the percentage increase is > 10%.
3.  If a spike is found, it writes a structured JSON log entry with severity `WARNING`.

## Viewing Alerts

1.  Go to **Cloud Logging**.
2.  Filter by:
    ```text
    jsonPayload.alert_type = "BILLING_SPIKE"
    ```
3.  (Optional) Click "Create Alert" in the Logging interface to send these logs to Email, Slack, or PagerDuty.
