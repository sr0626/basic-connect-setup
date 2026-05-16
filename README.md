# Amazon Connect — Nested CloudFormation Stacks

One CloudFormation stack per AWS resource, orchestrated by a single root stack (`main.yaml`).

## Structure

```
cft/
├── main.yaml                              ← Root stack (references all nested stacks)
├── stacks/
│   ├── 01-s3-call-recordings.yaml         ← S3 bucket + bucket policy
│   ├── 02-kinesis-ctr-stream.yaml         ← Kinesis: Contact Trace Records
│   ├── 03-kinesis-agent-events-stream.yaml← Kinesis: Agent Events
│   ├── 04-iam-lambda-role.yaml            ← IAM execution role for Lambda
│   ├── 05-lambda-function.yaml            ← Lambda (Python 3.12) + invoke permission
│   ├── 06-connect-instance.yaml           ← Connect instance (Connect-managed users)
│   ├── 07-connect-storage-recordings.yaml ← Storage config: recordings → S3
│   ├── 08-connect-storage-ctr.yaml        ← Storage config: CTRs → Kinesis
│   ├── 09-connect-storage-agent-events.yaml← Storage config: agent events → Kinesis
│   ├── 10-connect-lambda-association.yaml ← Lambda ↔ Connect association
│   ├── 11-connect-hours-of-operation.yaml ← Hours of operation (24×7 UTC)
│   ├── 12-connect-queue.yaml              ← BasicQueue (all channels)
│   ├── 13-connect-routing-profile.yaml    ← RoutingProfile (voice/chat/task)
│   ├── 14-connect-flow-voice.yaml         ← Inbound voice contact flow
│   ├── 15-connect-flow-chat.yaml          ← Inbound chat contact flow
│   ├── 16-connect-flow-outbound-whisper.yaml← Outbound whisper flow
│   └── 17-connect-phone-number.yaml       ← DID phone number
├── scripts/
│   ├── deploy.sh                          ← Upload templates + deploy stack
│   ├── validate.sh                        ← Validate all templates
│   └── teardown.sh                        ← Delete stack
└── .vscode/
    └── tasks.json                         ← VS Code Task Runner integration
```

## Prerequisites

- AWS CLI v2 configured (`aws configure` or named profile)
- An S3 bucket (or let the deploy script create one) for nested template URLs
- Optional: `pip install cfn-lint` for enhanced validation

## Quick Start

### Option 1 — VS Code Task Runner (recommended)
1. Open this folder as the VS Code workspace root
2. `Terminal → Run Task...` (or `Ctrl+Shift+P → Tasks: Run Task`)
3. Pick **CFT: Validate All Templates** first, then **CFT: Deploy Stack**
4. VS Code will prompt for alias, bucket, region, and profile interactively

### Option 2 — Shell
```bash
# Make scripts executable (first time)
chmod +x scripts/*.sh

# Validate
./scripts/validate.sh --region us-east-1 --profile default

# Deploy
./scripts/deploy.sh \
  --alias      my-contact-center \
  --bucket     my-cft-templates-bucket \
  --stack-name connect-basic \
  --region     us-east-1 \
  --profile    default

# Dry run (changeset preview, no deploy)
./scripts/deploy.sh --alias my-contact-center --bucket my-cft-templates-bucket --dry-run
```

## Deploy Script Flow

```
deploy.sh
  1. Pre-flight  → verify AWS credentials
  2. Validate    → cfn-lint (if installed) + aws validate-template
  3. S3          → create bucket if missing, sync all templates
  4. Deploy      → aws cloudformation deploy (root stack only;
                    CloudFormation resolves nested stacks automatically)
  5. Outputs     → print all stack outputs in a table
```

## Teardown

```bash
./scripts/teardown.sh \
  --stack-name connect-basic \
  --bucket     my-cft-templates-bucket \
  --region     us-east-1

# Also delete the templates bucket
./scripts/teardown.sh --stack-name connect-basic --bucket my-cft-templates-bucket --delete-bucket
```

> **Note:** The call recordings S3 bucket has `DeletionPolicy: Retain` — it will **not** be deleted when the stack is torn down.

## Key Features

| Feature | Details |
|---|---|
| **Channels** | Voice, Chat, Task |
| **Identity** | Connect-managed users |
| **Flow logs** | Enabled → CloudWatch Logs |
| **Call recording** | Agent + Customer, stored in S3 |
| **CTR streaming** | `CONTACT_TRACE_RECORDS` → Kinesis (KMS) |
| **Agent Events** | `AGENT_EVENTS` → Kinesis (KMS) |
| **Hours of operation** | 24×7, all days, UTC |
| **Routing** | Voice ×1, Chat ×3, Task ×5 concurrency |
| **Lambda** | Python 3.12, stubbed handler — add your logic in `stacks/05-lambda-function.yaml` |
