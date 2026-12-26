# Terraform AWS Data Platform

A serverless weather data lake on AWS, built entirely with Terraform. Every
night a Lambda function collects hourly weather for a list of cities, Glue
Spark jobs refine it through **bronze → silver → gold**, and Athena serves the
results. The platform is encrypted end to end, monitored, cost-capped, and
deployed as separate **dev** and **prod** environments from the same modules.

```mermaid
flowchart LR
    subgraph Ingestion
        S[EventBridge Scheduler<br/>01:15 UTC] --> L[Lambda<br/>ingest_weather]
        L -. failures .-> Q[(SQS dead-letter queue)]
    end
    API[Open-Meteo API] --> L
    L --> B[(S3 bronze<br/>raw JSON)]

    subgraph "Glue workflow (02:00 UTC)"
        J1[bronze_to_silver<br/>Spark job] --> J2[silver_to_gold<br/>Spark job, MERGE]
        C1[bronze crawler]
        C2[silver crawler]
    end
    B --> J1 --> SV[(S3 silver<br/>hourly Parquet)]
    SV --> J2 --> G[(S3 gold<br/>Iceberg table)]
    J1 -. on success .-> C2

    SV & G --> A[Athena workgroup<br/>+ saved queries]

    L & Q & J1 & J2 -. alarms / failure events .-> N[SNS alerts → e-mail]
```

| Layer | What lives there | Format |
|---|---|---|
| **Bronze** | One object per city per day, exactly as the API returned it, plus ingestion metadata | JSON, `dt=YYYY-MM-DD/city=<id>/` |
| **Silver** | One row per city per hour, range-checked and deduplicated (latest ingest wins) | Parquet, partitioned by `observation_date` |
| **Gold** | Monthly climate per city, upserted with `MERGE` so re-runs are safe | Apache Iceberg table, defined in Terraform |

## What it demonstrates

**Terraform**
- Reusable modules composed by a `platform` module; environments are thin roots that only differ in settings (retention, workers, schedules), so dev and prod cannot drift in structure.
- Remote state in S3 with native S3 locking (`use_lockfile`), created by a separate `bootstrap` configuration.
- `for_each` over maps, `dynamic` blocks, `optional()` object attributes with defaults, `templatefile`, `fileset`.
- Input **validation** rules, resource **preconditions** and **check** blocks that warn on risky settings.
- `terraform test` with **mocked providers**: 36 plan-level tests that need no AWS account.
- Provider `default_tags`, `allowed_account_ids` as a wrong-account guard, and lock files for Linux, Windows and macOS.

**AWS**
- One hardened `secure_bucket` module behind every bucket: public access blocked, ACLs disabled, TLS-only bucket policy, versioning, lifecycle rules, access logging.
- Customer-managed KMS key with rotation; S3 Bucket Keys to cut KMS costs; SNS topic encrypted with the same key.
- Least-privilege IAM: the Lambda can only `PutObject` under `raw/weather/`, Glue can read bronze but never write it.
- EventBridge Scheduler with retries and a dead-letter queue; Lambda async retries to the same queue.
- Glue workflow chaining jobs and crawlers on success; Iceberg `MERGE` from Spark; EventBridge rules alerting on failed jobs and crawlers.
- Athena workgroup with enforced, encrypted results and a per-query scan limit.
- CloudWatch alarms and dashboard, AWS Budgets e-mails.
- Optional GitHub Actions OIDC role, so CI can run `terraform plan` with no stored AWS keys.

## Repository layout

```
bootstrap/                  state bucket + optional GitHub OIDC plan role (local state)
environments/
  dev/                      provider, backend, dev-sized settings
  prod/                     provider, backend, prod-sized settings
modules/
  secure_bucket/            hardened S3 bucket (used by everything else)
  data_lake/                KMS key, bronze/silver/gold buckets, access-log bucket
  ingestion/                Lambda, scheduler, DLQ, IAM, alarms
  glue_pipeline/            catalog databases, Iceberg gold table, crawlers, jobs, workflow
  athena/                   workgroup, results bucket, saved queries
  monitoring/               SNS topic, e-mail subscriptions, budget, dashboard
  platform/                 wires all of the above together for one environment
    queries/*.sql           saved Athena queries (templated per environment)
  */tests/*.tftest.hcl      Terraform tests with mocked providers
src/
  ingest_weather/handler.py Lambda code (standard library only)
  glue_jobs/*.py            PySpark scripts for the two Glue jobs
tests/python/               pytest for the Lambda and the Glue scripts
scripts/check.sh            every CI check, runnable locally through Docker
.github/workflows/          CI: fmt, validate, tflint, trivy, tests, plan on PRs
```

## Run the checks locally

No AWS account and no Terraform install are needed: Terraform, TFLint and
Trivy run from their official Docker images.

```bash
python -m venv .venv
.venv/Scripts/pip install -r requirements-dev.txt   # Windows (bin/ on macOS/Linux)
./scripts/check.sh            # fmt, validate, terraform test, tflint, trivy, pytest
./scripts/check.sh terraform  # just the Terraform part
./scripts/check.sh python     # just pytest
```

## Deploy

You need an AWS account, credentials for it in your shell (`aws configure` or
SSO), and Terraform 1.10 or newer.

**1. Bootstrap the state bucket (once per account)**

```bash
cd bootstrap
terraform init
terraform apply                                  # add -var github_repository=owner/repo for the CI role
terraform output -json backend_config            # backend settings for each environment
```

**2. Deploy dev**

```bash
cd ../environments/dev
cp backend.hcl.example backend.hcl               # put the state bucket name in it
terraform init -backend-config=backend.hcl
terraform plan
terraform apply
```

Add your address to `alert_emails` in `terraform.tfvars` first if you want
alerts; AWS sends a confirmation e-mail that must be accepted.

**3. Run the pipeline by hand** (dev has its schedules switched off)

```bash
# Collect yesterday, or a specific day for a backfill
aws lambda invoke --function-name weather-dev-ingest-weather --payload '{}' out.json
aws lambda invoke --function-name weather-dev-ingest-weather \
  --cli-binary-format raw-in-base64-out --payload '{"date":"2026-12-01"}' out.json

# Run bronze -> silver -> gold
aws glue start-workflow-run --name weather-dev-daily
```

Then open Athena, switch to the `weather-dev` workgroup and run the saved
queries (`gold_monthly_climate`, `silver_data_freshness`, ...).

**4. Prod** works the same way from `environments/prod`, with schedules on,
longer retention and more Glue workers. Set `allowed_account_ids` in its
`terraform.tfvars` so it can only ever be applied to the right account.

**5. Tear down**

```bash
cd environments/dev && terraform destroy
```

Dev sets `force_destroy`, so its buckets are emptied on destroy. Prod does not:
its buckets must be emptied by hand first, on purpose.

## CI

`.github/workflows/terraform.yml` runs on every push and pull request:
formatting, validation of all three roots, TFLint (with the AWS ruleset),
a Trivy misconfiguration scan, the Terraform tests for each module and the
Python tests. On pull requests it also runs `terraform plan` for dev, once
these repository variables exist:

| Variable | Value |
|---|---|
| `AWS_PLAN_ROLE_ARN` | `terraform -chdir=bootstrap output -raw github_plan_role_arn` |
| `TF_STATE_BUCKET` | `terraform -chdir=bootstrap output -raw state_bucket` |
| `AWS_REGION` | optional, defaults to `ap-south-1` |

## Cost

Rough monthly figures in `ap-south-1` for the default city lists:

| Item | Dev (manual runs) | Prod (daily) |
|---|---|---|
| KMS key | $1 | $1 |
| Glue jobs (2 jobs, 2-4 workers, a few minutes per run) | cents per run | ~$5 |
| Glue crawlers (billed in 10-minute minimums) | cents per run | ~$9 |
| Lambda, Scheduler, SQS, SNS, S3, Athena at this volume | < $1 | < $1 |

The budget in each `terraform.tfvars` sends e-mails at 80% forecast and 100%
actual spend. To cut prod cost further, run the crawlers weekly instead of
daily: the jobs read S3 paths directly and do not depend on them.

## Design notes

- **Account id in bucket names** instead of random suffixes keeps names unique *and* stable, so a re-created environment gets the same buckets.
- **Bronze is immutable to processing.** Only ingestion writes it; Glue's role has read-only access, so a buggy job can't damage the raw record.
- **Idempotent at every step.** Ingestion overwrites the same keys for a day, the silver job overwrites only the partitions it produces, and gold uses `MERGE`. Any step can be re-run or backfilled safely.
- **Silver reprocesses all of bronze** each run. At a few kB per city-day this is simpler than job bookmarks and costs nothing; partition pruning is the next step if volume grows.
- **The access-log bucket uses SSE-S3**, because S3 server access logging cannot deliver to KMS-encrypted buckets; everything else uses the lake's KMS key.
- **Tests run on plans with mocked providers.** They check configuration logic (naming, wiring, IAM scoping, validation) without AWS. They cannot prove AWS will accept every setting, so the first real `apply` is still the final test.
