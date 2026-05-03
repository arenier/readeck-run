#!/usr/bin/env bash
set -euo pipefail

# Setup variables, you can modify these as needed
PROJECT_ID="$(gcloud config get-value project -q)"
REGION="$(gcloud config get-value run/region -q)"
SERVICE_NAME="readeck"
BUCKET_NAME="${PROJECT_ID}-${SERVICE_NAME}-data"
IMAGE="codeberg.org/readeck/readeck:latest"

gcloud config set project "$PROJECT_ID"

gcloud services enable \
  run.googleapis.com \
  storage.googleapis.com \
  artifactregistry.googleapis.com

# Bucket persistant pour les données Readeck
if ! gcloud storage buckets describe "gs://${BUCKET_NAME}" >/dev/null 2>&1; then
  gcloud storage buckets create "gs://${BUCKET_NAME}" \
    --location="$REGION" \
    --uniform-bucket-level-access
fi

# Secret applicatif Readeck
READECK_SECRET_KEY="$(openssl rand -hex 32)"

gcloud run deploy "$SERVICE_NAME" \
  --image="$IMAGE" \
  --region="$REGION" \
  --platform=managed \
  --allow-unauthenticated \
  --port=8000 \
  --cpu=1 \
  --memory=1Gi \
  --min-instances=0 \
  --max-instances=1 \
  --execution-environment=gen2 \
  --set-env-vars="READECK_SERVER_HOST=0.0.0.0" \
  --set-env-vars="READECK_SERVER_PORT=8000" \
  --set-env-vars="READECK_LOG_LEVEL=info" \
  --set-env-vars="READECK_SECRET_KEY=${READECK_SECRET_KEY}" \
  --add-volume="name=readeck-data,type=cloud-storage,bucket=${BUCKET_NAME}" \
  --add-volume-mount="volume=readeck-data,mount-path=/readeck"

URL="$(gcloud run services describe "$SERVICE_NAME" \
  --region="$REGION" \
  --format='value(status.url)')"

echo ""
echo "Readeck deployed:"
echo "$URL"
echo ""
echo "Bucket:"
echo "gs://${BUCKET_NAME}"