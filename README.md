# Readeck on Cloud Run

Deploy Readeck (read-it-later / bookmark manager) on Google Cloud Run with persistent storage using a Cloud Storage bucket.

This repository provides a simple script to deploy a personal instance with minimal setup.

---

## Overview

This setup runs Readeck in a single Cloud Run instance and stores data in a mounted Cloud Storage bucket.

Key characteristics:

* Stateless container (Cloud Run)
* Persistent storage via mounted bucket
* SQLite database
* Single instance to avoid concurrency issues

---

## Why this setup

This deployment is designed for **personal use**:

* Simple to deploy (single script)
* No database to manage (SQLite)
* Very low cost

### Cost considerations

For light usage (a few requests per day):

* **Cloud Run**: often free (within free tier)
* **Cloud Storage**: a few cents per month
* **Artifact Registry**: negligible

👉 In practice, this setup typically costs **~0–1€/month** for personal usage.

Trade-offs:

* Not scalable (single instance)
* Not suitable for teams or heavy traffic

---

## Architecture

```
Cloud Run
  └─ Readeck container
        └─ /readeck (mounted bucket)

Artifact Registry
  └─ Docker image

Cloud Storage
  └─ SQLite database + files
```

---

## Requirements

* Google Cloud project
* gcloud CLI installed and authenticated
* Docker installed (for image copy)

---

## Deployment

### 1. Clone the repository

```bash
git clone https://github.com/YOUR_USERNAME/readeck-run.git
cd readeck-run
```

### 2. Configure

Set your environment variables directly:

```bash
export PROJECT_ID="your-project-id"
export REGION="europe-west1"
```

Make sure the script uses these variables (or update them in the script if needed).

### 3. Run

```bash
chmod +x deploy.sh
./deploy.sh
```

---

## What the script does

* Enables required Google Cloud APIs
* Creates an Artifact Registry repository
* Copies the Readeck image into your project
* Creates a Cloud Storage bucket
* Deploys a Cloud Run service

---

## Access

After deployment, a URL is displayed in the terminal.

Open it in your browser and create your account.

---

## Update

To update to the latest version:

```bash
./deploy.sh
```

---

## Limitations

* SQLite is stored on a mounted bucket (not a full POSIX filesystem)
* Only one instance is allowed (`max-instances=1`)
* Not designed for high traffic or team usage

---

## Production setup

For a more robust setup, consider:

* Using PostgreSQL (Cloud SQL)
* Removing the single-instance limitation

---

## License

MIT

---

## Credits

Inspired by [https://github.com/daniefdz/actual-run](https://github.com/daniefdz/actual-run)
