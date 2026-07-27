#!/usr/bin/env bash
set -euo pipefail

# Setup variables, you can modify these as needed
PROJECT_ID="${PROJECT_ID:-$(gcloud config get-value project -q 2>/dev/null)}"
REGION="${REGION:-$(gcloud config get-value run/region -q 2>/dev/null)}"
SERVICE_NAME="readeck"

# Pin the Readeck version explicitly, so you always know what is running.
# Bump this to upgrade. Available tags:
# https://codeberg.org/readeck/-/packages/container/readeck
READECK_VERSION="${READECK_VERSION:-0.22.3}"

BUCKET_NAME="${PROJECT_ID}-${SERVICE_NAME}-data"
AR_REPO="cloud-run-images"
SA_NAME="${SERVICE_NAME}-sa"
SECRET_NAME="${SERVICE_NAME}-secret-key"

SA_EMAIL="${SA_NAME}@${PROJECT_ID}.iam.gserviceaccount.com"
UPSTREAM_IMAGE="codeberg.org/readeck/readeck:${READECK_VERSION}"
IMAGE="${REGION}-docker.pkg.dev/${PROJECT_ID}/${AR_REPO}/${SERVICE_NAME}:${READECK_VERSION}"

for var in PROJECT_ID REGION; do
  if [[ -z "${!var}" || "${!var}" == "(unset)" ]]; then
    echo "error: ${var} is not set. Export it, or configure gcloud:" >&2
    echo "  export ${var}=..." >&2
    exit 1
  fi
done

gcloud config set project "$PROJECT_ID"

gcloud services enable \
  run.googleapis.com \
  storage.googleapis.com \
  artifactregistry.googleapis.com \
  secretmanager.googleapis.com \
  iam.googleapis.com

# Artifact Registry: Readeck is only published on the Codeberg registry, which
# Cloud Run cannot pull from. The image has to be mirrored into the project.
if ! gcloud artifacts repositories describe "$AR_REPO" --location="$REGION" >/dev/null 2>&1; then
  gcloud artifacts repositories create "$AR_REPO" \
    --repository-format=docker \
    --location="$REGION" \
    --description="Mirrored public images for Cloud Run"
fi

if ! gcloud artifacts docker images describe "$IMAGE" >/dev/null 2>&1; then
  echo "Mirroring ${UPSTREAM_IMAGE} -> ${IMAGE}"
  gcloud auth configure-docker "${REGION}-docker.pkg.dev" --quiet
  if command -v crane >/dev/null 2>&1; then
    crane copy "$UPSTREAM_IMAGE" "$IMAGE"
  elif command -v docker >/dev/null 2>&1; then
    docker pull "$UPSTREAM_IMAGE"
    docker tag "$UPSTREAM_IMAGE" "$IMAGE"
    docker push "$IMAGE"
  else
    echo "error: mirroring the image requires 'crane' or 'docker'." >&2
    echo "  brew install crane   # lightweight, no daemon needed" >&2
    exit 1
  fi
fi

# Bucket persistant pour les données Readeck.
# uniform-bucket-level-access: IAM is the only access path, no per-object ACLs.
# public-access-prevention: the bucket can never be granted to allUsers.
if ! gcloud storage buckets describe "gs://${BUCKET_NAME}" >/dev/null 2>&1; then
  gcloud storage buckets create "gs://${BUCKET_NAME}" \
    --location="$REGION" \
    --uniform-bucket-level-access \
    --public-access-prevention
fi

# Dedicated service account. Without it the service runs as the default Compute
# service account, which carries roles/editor on the whole project: a container
# compromise would then reach every bucket and resource. Readeck fetches
# arbitrary URLs by design, so that blast radius is worth closing.
if ! gcloud iam service-accounts describe "$SA_EMAIL" >/dev/null 2>&1; then
  gcloud iam service-accounts create "$SA_NAME" \
    --display-name="Readeck service account"
fi

# A freshly created service account is not immediately usable in IAM bindings;
# propagation takes up to a minute, so retry instead of failing outright.
grant_with_retry() {
  local i
  for i in $(seq 1 12); do
    if "$@" >/dev/null 2>&1; then
      return 0
    fi
    sleep 10
  done
  echo "error: IAM binding still failing after 2 minutes: $*" >&2
  return 1
}

# Scoped to this bucket only, never granted at project level.
grant_with_retry gcloud storage buckets add-iam-policy-binding "gs://${BUCKET_NAME}" \
  --member="serviceAccount:${SA_EMAIL}" \
  --role=roles/storage.objectAdmin

# Secret applicatif Readeck.
# Created once, then reused on every subsequent run. Readeck derives other keys
# from it, so replacing it invalidates existing API tokens, application
# passwords and share links. Upstream is explicit about this:
# "Do not change an already set secret_key."
if ! gcloud secrets describe "$SECRET_NAME" >/dev/null 2>&1; then
  # printf avoids the trailing newline that would corrupt the key
  printf '%s' "$(openssl rand -hex 32)" \
    | gcloud secrets create "$SECRET_NAME" \
        --data-file=- \
        --replication-policy=automatic
fi

grant_with_retry gcloud secrets add-iam-policy-binding "$SECRET_NAME" \
  --member="serviceAccount:${SA_EMAIL}" \
  --role=roles/secretmanager.secretAccessor

gcloud run deploy "$SERVICE_NAME" \
  --image="$IMAGE" \
  --region="$REGION" \
  --platform=managed \
  --allow-unauthenticated \
  --service-account="$SA_EMAIL" \
  --port=8000 \
  --cpu=1 \
  --memory=1Gi \
  --min-instances=0 \
  --max-instances=1 \
  --cpu-boost \
  --execution-environment=gen2 \
  --set-env-vars="READECK_SERVER_HOST=0.0.0.0" \
  --set-env-vars="READECK_SERVER_PORT=8000" \
  --set-env-vars="READECK_LOG_LEVEL=info" \
  --set-secrets="READECK_SECRET_KEY=${SECRET_NAME}:latest" \
  --add-volume="name=readeck-data,type=cloud-storage,bucket=${BUCKET_NAME}" \
  --add-volume-mount="volume=readeck-data,mount-path=/readeck"

URL="$(gcloud run services describe "$SERVICE_NAME" \
  --region="$REGION" \
  --format='value(status.url)')"

echo ""
echo "Readeck ${READECK_VERSION} deployed:"
echo "$URL"
echo ""
echo "Bucket:"
echo "gs://${BUCKET_NAME}"
echo ""
echo "Service account:"
echo "$SA_EMAIL"
