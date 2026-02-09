#!/bin/bash

# Configuration
# Replace these or set them as environment variables before running
# Example: export GCP_PROJECT_ID="my-project-123"
PROJECT_ID="${GCP_PROJECT_ID}"
REGION="us-central1"
FUNCTION_NAME="billing-spike-alerter"
SCHEDULER_JOB_NAME="trigger-billing-alerter-daily"
SERVICE_ACCOUNT_NAME="billing-alerter-sa"

# BigQuery Settings
# The dataset where your billing export lives
BQ_DATASET_ID="${BQ_DATASET_ID}" 
# The specific table name (usually starts with gcp_billing_export_v1_)
BQ_TABLE_ID="${BQ_TABLE_ID}"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m' # No Color

if [ -z "$PROJECT_ID" ] || [ -z "$BQ_DATASET_ID" ] || [ -z "$BQ_TABLE_ID" ]; then
    echo -e "${RED}Error: Environment variables GCP_PROJECT_ID, BQ_DATASET_ID, and BQ_TABLE_ID must be set.${NC}"
    echo "Usage:"
    echo "  export GCP_PROJECT_ID='your-project-id'"
    echo "  export BQ_DATASET_ID='your_billing_dataset'"
    echo "  export BQ_TABLE_ID='gcp_billing_export_v1_XXXXXX_XXXXXX_XXXXXX'"
    echo "  ./deploy.sh"
    exit 1
fi

echo -e "${GREEN}Setting GCP Project to $PROJECT_ID...${NC}"
gcloud config set project "$PROJECT_ID"

# 1. Enable Required APIs
echo -e "${GREEN}Enabling required APIs (cloudfunctions, run, cloudscheduler, build)...${NC}"
gcloud services enable \
    cloudfunctions.googleapis.com \
    run.googleapis.com \
    cloudscheduler.googleapis.com \
    cloudbuild.googleapis.com \
    logging.googleapis.com

# 2. Create Service Account (if not exists)
echo -e "${GREEN}Checking Service Account...${NC}"
if ! gcloud iam service-accounts describe "${SERVICE_ACCOUNT_NAME}@${PROJECT_ID}.iam.gserviceaccount.com" > /dev/null 2>&1; then
    echo "Creating service account $SERVICE_ACCOUNT_NAME..."
    gcloud iam service-accounts create "$SERVICE_ACCOUNT_NAME" \
        --display-name="Billing Alerter Service Account"
else
    echo "Service account exists."
fi

# 3. Grant Permissions
# Needs BigQuery Job User and Data Viewer to read billing data
echo -e "${GREEN}Granting IAM permissions...${NC}"
gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:${SERVICE_ACCOUNT_NAME}@${PROJECT_ID}.iam.gserviceaccount.com" \
    --role="roles/bigquery.jobUser"

gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:${SERVICE_ACCOUNT_NAME}@${PROJECT_ID}.iam.gserviceaccount.com" \
    --role="roles/bigquery.dataViewer"
    
gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:${SERVICE_ACCOUNT_NAME}@${PROJECT_ID}.iam.gserviceaccount.com" \
    --role="roles/logging.logWriter"

# 4. Deploy Cloud Function (Gen 2)
echo -e "${GREEN}Deploying Cloud Function...${NC}"
gcloud functions deploy "$FUNCTION_NAME" \
    --gen2 \
    --runtime=python311 \
    --region="$REGION" \
    --source=. \
    --entry-point=check_billing_spikes \
    --trigger-http \
    --service-account="${SERVICE_ACCOUNT_NAME}@${PROJECT_ID}.iam.gserviceaccount.com" \
    --set-env-vars GCP_PROJECT_ID="$PROJECT_ID",BQ_DATASET_ID="$BQ_DATASET_ID",BQ_TABLE_ID="$BQ_TABLE_ID" \
    --allow-unauthenticated # Warning: For demo simplicity. In prod, use --no-allow-unauthenticated and Auth with Scheduler

# 5. Create Cloud Scheduler Job
echo -e "${GREEN}Creating Cloud Scheduler job...${NC}"
FUNCTION_URL=$(gcloud functions describe "$FUNCTION_NAME" --gen2 --region="$REGION" --format='value(serviceConfig.uri)')

if gcloud scheduler jobs describe "$SCHEDULER_JOB_NAME" --location="$REGION" > /dev/null 2>&1; then
    echo "Updating existing scheduler job..."
    gcloud scheduler jobs update http "$SCHEDULER_JOB_NAME" \
        --location="$REGION" \
        --schedule="0 8 * * *" \
        --uri="$FUNCTION_URL" \
        --http-method=GET \
        --time-zone="Etc/UTC"
else
    echo "Creating new scheduler job..."
    gcloud scheduler jobs create http "$SCHEDULER_JOB_NAME" \
        --location="$REGION" \
        --schedule="0 8 * * *" \
        --uri="$FUNCTION_URL" \
        --http-method=GET \
        --time-zone="Etc/UTC"
fi

echo -e "${GREEN}Deployment Complete!${NC}"
echo "Your function will run daily at 08:00 UTC."
echo "Logs will be visible in Cloud Logging."
