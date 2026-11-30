[🏠 Workshop Home](../README.md) &nbsp;|&nbsp; [← Previous: Step 1](./01-introduction.md) &nbsp;|&nbsp; [Next: Step 3 →](./03-schema-and-graph.md)

<sub>**Steps:** [1. Introduction](./01-introduction.md) · **2. Setup** · [3. Schema & Graph](./03-schema-and-graph.md) · [4. Schema Best Practices](./04-schema-best-practices.md) · [5. Populate Data](./05-populate-data-and-embeddings.md) · [6. Multi-Modal Queries](./06-multimodal-queries.md) · [7. Query Tuning](./07-query-tuning.md) · [8. Clean Up](./08-cleanup.md)</sub>

---
# Step 2: Setup Cloud Spanner & Gemini Enterprise Agent Platform

⏱️ **Estimated time:** ~10 min

## Self-paced environment setup

1. Sign in to the [Google Cloud Console](https://console.cloud.google.com/) and create a new project or select an existing one with an active billing account attached (billing is required even for a Spanner Free Trial instance).
2. Note your immutable **Project ID** (`PROJECT_ID`), which you will substitute into the `CREATE MODEL` DDL statement in Step 3.
3. From the top-right toolbar of the Google Cloud Console, click **Activate Cloud Shell** to open a browser-based terminal with `gcloud` pre-installed.

Verify your active account and target project in Cloud Shell:

```bash
gcloud auth list
gcloud config list project
```

If your project is not yet configured, set it explicitly:

```bash
export PROJECT_ID="YOUR_PROJECT_ID"
gcloud config set project "${PROJECT_ID}"
```

## Enable Required APIs

Enable both the **Cloud Spanner API** and the **Gemini Enterprise Agent Platform API** (`aiplatform.googleapis.com`, which hosts the `text-embedding-005` publisher model):

```bash
gcloud services enable spanner.googleapis.com aiplatform.googleapis.com
```

You should see output similar to:

```text
Operation "operations/acf.p2-..." finished successfully.
```

## Provision a Cloud Spanner Instance

You can create the instance in the **Google Cloud Console** (**Spanner** -> **Instances** -> **Create Instance**) or directly from Cloud Shell. Choose **Option A (Free Trial)** for zero-cost learning or **Option B (Enterprise Edition)** for dedicated compute and repeatable performance benchmarks.

### Option A (Primary — Workshop Free Trial Instance)

A Cloud Spanner Free Trial instance is free for 90 days (up to 10 GB storage) and unlocks **Enterprise features** including Spanner Graph, ScaNN Vector Search, Full-Text Search, and `ML.PREDICT`.

```bash
gcloud spanner instances create mfg-ontology-instance \
  --config=regional-asia-southeast1 \
  --description="Mfg Ontology Workshop" \
  --instance-type=free-instance
```

### Option B (Dedicated / Benchmark — Enterprise Edition)

If your project has already used its Free Trial quota or you are running a shared enterprise workshop, provision a 100-PU **Enterprise** instance (Spanner Graph and ScaNN Vector Indexes require Enterprise or Enterprise Plus edition):

```bash
gcloud spanner instances create mfg-ontology-instance \
  --config=regional-asia-southeast1 \
  --description="Mfg Ontology Workshop" \
  --edition=ENTERPRISE \
  --processing-units=100
```

> [!WARNING]
> Spanner display names (`--description`) must be between 4 and 30 characters. Exceeding 30 characters returns an `INVALID_ARGUMENT` error.

Verify that your instance is `READY`:

```bash
gcloud spanner instances list --format="table(name,config,edition,processingUnits,state)"
```

You should see output similar to:

```text
NAME                   CONFIG                    EDITION     PROCESSING_UNITS  STATE
mfg-ontology-instance  regional-asia-southeast1  ENTERPRISE  100               READY
```

> [!TIP]
> **IAM for `ML.PREDICT`:** When Spanner and the Gemini Enterprise Agent Platform model endpoint reside in the same project, Cloud Spanner automatically provisions its Google-managed service agent (`service-PROJECT_NUMBER@gcp-sa-spanner.iam.gserviceaccount.com`) with `roles/spanner.serviceAgent` on your first `CREATE MODEL` statement. If you call a model in a *different* GCP project, grant `roles/spanner.serviceAgent` to that service agent on the target AI project.

---

| Previous | Home | Next |
| :--- | :---: | ---: |
| [← Step 1: Introduction](./01-introduction.md) | [🏠 Workshop Home](../README.md) | [Step 3: Schema & Graph →](./03-schema-and-graph.md) |
