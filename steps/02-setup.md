[🏠 Workshop Home](../README.md) &nbsp;|&nbsp; [← Previous: Step 1](./01-introduction.md) &nbsp;|&nbsp; [Next: Step 3 →](./03-schema-and-graph.md)

<sub>**Steps:** [1. Introduction](./01-introduction.md) · **2. Prerequisites** · [3. Schema & Graph](./03-schema-and-graph.md) · [4. Schema Best Practices](./04-schema-best-practices.md) · [5. Populate Data](./05-populate-data-and-embeddings.md) · [6. Multi-Modal Queries](./06-multimodal-queries.md) · [7. Query Tuning](./07-query-tuning.md) · [8. Clean Up](./08-cleanup.md)</sub>

---
# Step 2: Prerequisites — Spanner Instance, Developer IAM Accounts & Permissions

⏱️ **Estimated time:** ~15 min (Admin pre-workshop preparation)

> [!IMPORTANT]
> **Workshop Prerequisite (Organizer / Admin Setup):** This step must be completed **before the workshop** by a Google Cloud Organization / Project Administrator so that the shared Cloud Spanner Enterprise instance, developer IAM accounts, security group, and `ML.PREDICT` service agent permissions are ready in advance.
>
> **Workshop Participants:** If your organizer has already provisioned your developer account and the shared Spanner instance (`YOUR_INSTANCE_ID`), coordinate who will run **Steps 3–5** to initialize the shared `mfg-ontology` database — only **one participant** needs to run Steps 3–5, and everyone else can review [Step 4](./04-schema-best-practices.md) and then join together at [Step 6: Multi-Modal Queries →](./06-multimodal-queries.md).

---

## 2.1 Create Developer User Accounts (Cloud Identity / Google Workspace)

In the **[Google Admin Console](https://admin.google.com)** (**Directory** -> **Users**), provision a **Cloud Identity (Free)** account for each attending developer:

- Create accounts manually via **Add new user** or in bulk via **Bulk update users** (CSV upload), **or**
- Provision them automatically via your corporate SSO/IdP directory sync (e.g., Microsoft Entra ID or Okta).

---

## 2.2 Enable APIs, Create Developer Security Group & Add Members

Enable the **Cloud Identity**, **Cloud Spanner**, and **Vertex AI / Gemini Enterprise Agent Platform** (`aiplatform.googleapis.com`) APIs, create a security group for workshop attendees, and add each developer account to the group:

```bash
export PROJECT_ID="YOUR_PROJECT_ID"
export INSTANCE_ID="YOUR_INSTANCE_ID"                       # e.g., mfg-ontology-instance
export ORG_DOMAIN="YOUR_ORG_DOMAIN.com"                     # e.g., example.com
export GROUP_EMAIL="spanner-workshop-devs@${ORG_DOMAIN}"

gcloud services enable cloudidentity.googleapis.com spanner.googleapis.com aiplatform.googleapis.com \
  --project="${PROJECT_ID}"

gcloud identity groups create "${GROUP_EMAIL}" \
  --organization="${ORG_DOMAIN}" \
  --display-name="Spanner Workshop Developers" \
  --group-type=security \
  --with-initial-owner

for DEV in dev1@${ORG_DOMAIN} dev2@${ORG_DOMAIN}; do
  gcloud identity groups memberships add \
    --group-email="${GROUP_EMAIL}" \
    --member-email="${DEV}" \
    --roles="MEMBER"
done
```

---

## 2.3 Configure Spanner-to-AI Model IAM (`CREATE MODEL` & `ML.PREDICT`)

Explicitly provision Cloud Spanner's Google-managed service identity and bind `roles/spanner.serviceAgent` on the project so Spanner can invoke `text-embedding-005` via `ML.PREDICT`:

```bash
export PROJECT_NUMBER="$(gcloud projects describe "${PROJECT_ID}" --format='value(projectNumber)')"

gcloud beta services identity create \
  --service=spanner.googleapis.com \
  --project="${PROJECT_ID}"

gcloud projects add-iam-policy-binding "${PROJECT_ID}" \
  --member="serviceAccount:service-${PROJECT_NUMBER}@gcp-sa-spanner.iam.gserviceaccount.com" \
  --role="roles/spanner.serviceAgent"
```

> [!TIP]
> If the `text-embedding-005` model endpoint is called in a *different* Google Cloud project than the Spanner instance, grant `roles/spanner.serviceAgent` to `service-${PROJECT_NUMBER}@gcp-sa-spanner.iam.gserviceaccount.com` on that target AI project as well.

---

## 2.4 Pre-Create the Shared Spanner Enterprise Instance & Grant Group Access

Provision a shared 100-PU **Enterprise** instance in `regional-asia-southeast1` (Spanner Graph and ScaNN Vector Indexes require Enterprise or Enterprise Plus edition) and grant the developer security group least-privilege access to browse the project, view the Spanner instance, and create/manage their own workshop databases:

```bash
gcloud spanner instances create "${INSTANCE_ID}" \
  --project="${PROJECT_ID}" \
  --config=regional-asia-southeast1 \
  --description="Mfg Ontology Workshop" \
  --edition=ENTERPRISE \
  --processing-units=100

gcloud projects add-iam-policy-binding "${PROJECT_ID}" \
  --member="group:${GROUP_EMAIL}" --role="roles/browser"

gcloud projects add-iam-policy-binding "${PROJECT_ID}" \
  --member="group:${GROUP_EMAIL}" --role="roles/spanner.viewer"

gcloud spanner instances add-iam-policy-binding "${INSTANCE_ID}" \
  --project="${PROJECT_ID}" \
  --member="group:${GROUP_EMAIL}" --role="roles/spanner.databaseAdmin"
```

> [!WARNING]
> Spanner display names (`--description`) must be between 4 and 30 characters. Exceeding 30 characters returns an `INVALID_ARGUMENT` error.

Verify that the instance is `READY`:

```bash
gcloud spanner instances list \
  --project="${PROJECT_ID}" \
  --format="table(name,config,edition,processingUnits,state)"
```

You should see output similar to:

```text
NAME                   CONFIG                    EDITION     PROCESSING_UNITS  STATE
mfg-ontology-instance  regional-asia-southeast1  ENTERPRISE  100               READY
```

| IAM Role | Scope | Purpose |
| :--- | :--- | :--- |
| `roles/browser` | Project | Allows developers to open and navigate the GCP project in Cloud Console. |
| `roles/spanner.viewer` | Project | Allows developers to list and view Spanner instances in Cloud Console. |
| `roles/spanner.databaseAdmin` | Instance (`${INSTANCE_ID}`) | Allows workshop developers to create, inspect, and query the shared `mfg-ontology` database in Spanner Studio without modifying instance-level capacity or billing. |

---

## 2.5 Quick Smoke Test Using a Developer IAM Account

Sign in with one of the newly provisioned developer accounts (`dev1@${ORG_DOMAIN}`) and run the following smoke test to verify end-to-end Spanner DDL permissions, `text-embedding-005` connectivity in `asia-southeast1`, and `ML.PREDICT` IAM bindings, then clean up the temporary database:

```bash
# Authenticate as a developer account and verify Spanner + text-embedding-005 + IAM
gcloud spanner databases create smoke-test \
  --instance="${INSTANCE_ID}" --project="${PROJECT_ID}" \
  --ddl="CREATE MODEL TestEmbed INPUT(content STRING(MAX)) OUTPUT(embeddings STRUCT<values ARRAY<FLOAT32>>) REMOTE OPTIONS (endpoint='//aiplatform.googleapis.com/projects/${PROJECT_ID}/locations/asia-southeast1/publishers/google/models/text-embedding-005')"

gcloud spanner databases execute-sql smoke-test \
  --instance="${INSTANCE_ID}" --project="${PROJECT_ID}" \
  --sql="SELECT ARRAY_LENGTH(embeddings.values) AS dims FROM ML.PREDICT(MODEL TestEmbed, (SELECT 'hello spanner' AS content))"

gcloud spanner databases delete smoke-test \
  --instance="${INSTANCE_ID}" --project="${PROJECT_ID}" --quiet
```

Expected query output:

```text
dims
768
```

> [!TIP]
> **Shared Database Tip:** All attendees work on the **same `mfg-ontology` database** inside `${INSTANCE_ID}`. Designate **one participant (or the instructor)** to run **Steps 3–5** (schema creation, data load, and index builds); once populated, everyone runs **Steps 6–7** concurrently. *(Running solo in your own project? You can use `--instance-type=free-instance` instead of `--edition=ENTERPRISE --processing-units=100` for a 90-day Free Trial instance.)*

---

| Previous | Home | Next |
| :--- | :---: | ---: |
| [← Step 1: Introduction](./01-introduction.md) | [🏠 Workshop Home](../README.md) | [Step 3: Schema & Graph →](./03-schema-and-graph.md) |
