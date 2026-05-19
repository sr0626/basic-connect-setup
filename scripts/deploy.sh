#!/usr/bin/env bash
# =============================================================================
# deploy.sh — Upload nested templates to S3, then deploy the root stack
# Edit the CONFIG section below before running.
# =============================================================================
set -euo pipefail

# ── CONFIG — edit these before running ────────────────────────────────────────
INSTANCE_ALIAS="my-basic-connect"       # Connect instance alias (must be unique)
TEMPLATES_BUCKET="my-cft-templates-bucket-sr0626"  # S3 bucket for CFT templates

STACK_NAME="connect-basic"
REGION="us-east-1"
PROFILE="default"
COUNTRY_CODE="US"
LAMBDA_NAME="connect-integration-lambda"
CTR_SHARDS=1
AGENT_EVENT_SHARDS=1
DRY_RUN=false                           # Set to true to create a changeset only
CLAIM_PHONE_NUMBER=false                # Set to true only if numbers are available in your region
ENABLE_CALL_RECORDINGS=false            # Set to true to create call-recordings S3 bucket
ENABLE_CHAT_TRANSCRIPTS=false           # Set to true to create chat-transcripts S3 bucket
ENABLE_DATA_STREAMING=false             # Set to true to create Kinesis streams (CTR + Agent Events)
TRANSFER_DEST1_NAME="Operations"        # Display name for SEEN transfer destination 1
TRANSFER_DEST2_NAME="Emergency"         # Display name for SEEN transfer destination 2
TRANSFER_DEST3_NAME="Administration"    # Display name for SEEN transfer destination 3
# ── END CONFIG ─────────────────────────────────────────────────────────────────

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CFT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
info()    { echo -e "${BLUE}[INFO]${NC}  $*"; }
success() { echo -e "${GREEN}[OK]${NC}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error()   { echo -e "${RED}[ERROR]${NC} $*" >&2; exit 1; }

AWS="aws --region ${REGION} --profile ${PROFILE}"
S3_PREFIX="cft"

# ── Pre-flight checks ──────────────────────────────────────────────────────────
info "Pre-flight checks..."
command -v aws     >/dev/null 2>&1 || error "aws CLI not found"
command -v python3 >/dev/null 2>&1 || error "python3 not found (needed for cfn-lint)"

${AWS} sts get-caller-identity >/dev/null 2>&1 || error "AWS credentials not configured for profile '${PROFILE}'"
success "AWS credentials OK"

# ── Validate all templates ─────────────────────────────────────────────────────
info "Validating templates..."
if command -v cfn-lint >/dev/null 2>&1; then
  cfn-lint "${CFT_ROOT}/main.yaml" "${CFT_ROOT}/stacks/"*.yaml && success "cfn-lint passed"
else
  warn "cfn-lint not installed — falling back to aws cloudformation validate-template"
  for tpl in "${CFT_ROOT}/main.yaml" "${CFT_ROOT}/stacks/"*.yaml; do
    ${AWS} cloudformation validate-template \
      --template-body "file://${tpl}" >/dev/null \
      && echo "  ✓ $(basename ${tpl})"
  done
  success "All templates validated"
fi

# ── Create S3 bucket if it doesn't exist ──────────────────────────────────────
info "Ensuring S3 bucket '${TEMPLATES_BUCKET}' exists..."
if ! ${AWS} s3api head-bucket --bucket "${TEMPLATES_BUCKET}" 2>/dev/null; then
  if [[ "${REGION}" == "us-east-1" ]]; then
    ${AWS} s3api create-bucket --bucket "${TEMPLATES_BUCKET}" >/dev/null
  else
    ${AWS} s3api create-bucket \
      --bucket "${TEMPLATES_BUCKET}" \
      --create-bucket-configuration LocationConstraint="${REGION}" >/dev/null
  fi
  ${AWS} s3api put-bucket-versioning \
    --bucket "${TEMPLATES_BUCKET}" \
    --versioning-configuration Status=Enabled
  ${AWS} s3api put-public-access-block \
    --bucket "${TEMPLATES_BUCKET}" \
    --public-access-block-configuration \
      "BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true"
  success "Bucket created"
else
  success "Bucket already exists"
fi

# ── Sync templates to S3 ──────────────────────────────────────────────────────
info "Uploading templates to s3://${TEMPLATES_BUCKET}/${S3_PREFIX}/..."
${AWS} s3 sync "${CFT_ROOT}" "s3://${TEMPLATES_BUCKET}/${S3_PREFIX}/" \
  --exclude "*" \
  --include "main.yaml" \
  --include "stacks/*.yaml" \
  --delete
success "Templates uploaded"

# ── Dry run — create changeset only ──────────────────────────────────────────
if [[ "${DRY_RUN}" == "true" ]]; then
  CHANGESET_NAME="dry-run-$(date +%s)"
  DRY_STACK_STATUS=$(${AWS} cloudformation describe-stacks \
    --stack-name "${STACK_NAME}" \
    --query "Stacks[0].StackStatus" \
    --output text 2>/dev/null || echo "DOES_NOT_EXIST")
  if [[ "${DRY_STACK_STATUS}" == "DOES_NOT_EXIST" || "${DRY_STACK_STATUS}" == "ROLLBACK_COMPLETE" ]]; then
    if [[ "${DRY_STACK_STATUS}" == "ROLLBACK_COMPLETE" ]]; then
      warn "Stack is in ROLLBACK_COMPLETE — dry run will show a CREATE (delete the stack first to actually deploy)"
    fi
    CS_TYPE="CREATE"
  else
    CS_TYPE="UPDATE"
  fi
  info "Dry run: creating ${CS_TYPE} changeset '${CHANGESET_NAME}'..."
  ${AWS} cloudformation create-change-set \
    --stack-name      "${STACK_NAME}" \
    --change-set-name "${CHANGESET_NAME}" \
    --change-set-type "${CS_TYPE}" \
    --template-url    "https://${TEMPLATES_BUCKET}.s3.${REGION}.amazonaws.com/${S3_PREFIX}/main.yaml" \
    --capabilities    CAPABILITY_NAMED_IAM CAPABILITY_AUTO_EXPAND \
    --parameters \
      ParameterKey=InstanceAlias,ParameterValue="${INSTANCE_ALIAS}" \
      ParameterKey=PhoneNumberCountryCode,ParameterValue="${COUNTRY_CODE}" \
      ParameterKey=LambdaFunctionName,ParameterValue="${LAMBDA_NAME}" \
      ParameterKey=CTRShardCount,ParameterValue="${CTR_SHARDS}" \
      ParameterKey=AgentEventsShardCount,ParameterValue="${AGENT_EVENT_SHARDS}" \
      ParameterKey=TemplatesBucket,ParameterValue="${TEMPLATES_BUCKET}" \
      ParameterKey=EnableCallRecordings,ParameterValue="${ENABLE_CALL_RECORDINGS}" \
      ParameterKey=EnableChatTranscripts,ParameterValue="${ENABLE_CHAT_TRANSCRIPTS}" \
      ParameterKey=EnableDataStreaming,ParameterValue="${ENABLE_DATA_STREAMING}" \
      ParameterKey=TransferDest1Name,ParameterValue="${TRANSFER_DEST1_NAME}" \
      ParameterKey=TransferDest2Name,ParameterValue="${TRANSFER_DEST2_NAME}" \
      ParameterKey=TransferDest3Name,ParameterValue="${TRANSFER_DEST3_NAME}" >/dev/null

  info "Waiting for changeset to be created..."
  ${AWS} cloudformation wait change-set-create-complete \
    --stack-name "${STACK_NAME}" --change-set-name "${CHANGESET_NAME}" 2>/dev/null || true

  echo ""
  ${AWS} cloudformation describe-change-set \
    --stack-name "${STACK_NAME}" --change-set-name "${CHANGESET_NAME}" \
    --query "Changes[].{Action:ResourceChange.Action,Resource:ResourceChange.LogicalResourceId,Type:ResourceChange.ResourceType}" \
    --output table

  ${AWS} cloudformation delete-change-set \
    --stack-name "${STACK_NAME}" --change-set-name "${CHANGESET_NAME}" >/dev/null
  warn "Dry run complete — no resources deployed"
  exit 0
fi

# ── Clean up ROLLBACK_COMPLETE stacks before deploying ────────────────────────
STACK_STATUS=$(${AWS} cloudformation describe-stacks \
  --stack-name "${STACK_NAME}" \
  --query "Stacks[0].StackStatus" \
  --output text 2>/dev/null || echo "DOES_NOT_EXIST")

if [[ "${STACK_STATUS}" == "ROLLBACK_COMPLETE" ]]; then
  warn "Stack '${STACK_NAME}' is in ROLLBACK_COMPLETE — deleting before redeploy..."
  ${AWS} cloudformation delete-stack --stack-name "${STACK_NAME}"
  ${AWS} cloudformation wait stack-delete-complete --stack-name "${STACK_NAME}"
  success "Stack deleted"

  # DeletionPolicy:Retain buckets survive rollback and block the next create.
  # Safe to delete here because a ROLLBACK_COMPLETE stack never had real data.
  ACCOUNT_ID=$(${AWS} sts get-caller-identity --query Account --output text)
  for orphan_bucket in \
    "${INSTANCE_ALIAS}-call-recordings-${ACCOUNT_ID}" \
    "${INSTANCE_ALIAS}-chat-transcripts-${ACCOUNT_ID}"; do
    if ${AWS} s3api head-bucket --bucket "${orphan_bucket}" 2>/dev/null; then
      warn "Removing orphaned retained bucket '${orphan_bucket}'..."
      ${AWS} s3 rm "s3://${orphan_bucket}" --recursive --quiet
      ${AWS} s3api delete-bucket --bucket "${orphan_bucket}"
      success "Orphaned bucket removed"
    fi
  done
fi

# ── Deploy ────────────────────────────────────────────────────────────────────
info "Deploying stack '${STACK_NAME}' to ${REGION}..."

# Run deploy in background; suppress its own output — we stream events ourselves
${AWS} cloudformation deploy \
  --stack-name    "${STACK_NAME}" \
  --template-file "${CFT_ROOT}/main.yaml" \
  --capabilities  CAPABILITY_NAMED_IAM CAPABILITY_AUTO_EXPAND \
  --no-fail-on-empty-changeset \
  --parameter-overrides \
    InstanceAlias="${INSTANCE_ALIAS}" \
    PhoneNumberCountryCode="${COUNTRY_CODE}" \
    LambdaFunctionName="${LAMBDA_NAME}" \
    CTRShardCount="${CTR_SHARDS}" \
    AgentEventsShardCount="${AGENT_EVENT_SHARDS}" \
    TemplatesBucket="${TEMPLATES_BUCKET}" \
    ClaimPhoneNumber="${CLAIM_PHONE_NUMBER}" \
    EnableCallRecordings="${ENABLE_CALL_RECORDINGS}" \
    EnableChatTranscripts="${ENABLE_CHAT_TRANSCRIPTS}" \
    EnableDataStreaming="${ENABLE_DATA_STREAMING}" \
    TransferDest1Name="${TRANSFER_DEST1_NAME}" \
    TransferDest2Name="${TRANSFER_DEST2_NAME}" \
    TransferDest3Name="${TRANSFER_DEST3_NAME}" \
  >/dev/null 2>&1 &
DEPLOY_PID=$!

# Stream events from root + any nested stacks that spin up during deploy
echo ""
printf "  %-8s  %-28s  %-35s  %-26s  %s\n" "TIME" "STACK" "RESOURCE" "STATUS" "REASON"
printf "  %-8s  %-28s  %-35s  %-26s  %s\n" "--------" "----------------------------" "-----------------------------------" "--------------------------" "------"
SEEN_IDS=""
START_TIME=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
# Space-separated list of nested stack ARNs discovered during deploy (bash 3.x compatible)
WATCH_NESTED=""

_print_stack_events() {
  local label="$1" stack="$2"
  local events
  events=$(${AWS} cloudformation describe-stack-events \
    --stack-name "${stack}" \
    --query "StackEvents[?Timestamp>=\`${START_TIME}\`].{id:EventId,t:Timestamp,r:LogicalResourceId,ty:ResourceType,s:ResourceStatus,m:ResourceStatusReason,p:PhysicalResourceId}" \
    --output json 2>/dev/null || echo "[]")

  while IFS=$'\t' read -r eid t r ty s m p; do
    [[ -z "${eid}" || "${SEEN_IDS}" == *"${eid}"* ]] && continue
    SEEN_IDS="${SEEN_IDS} ${eid}"
    local col="${BLUE}"
    [[ "${s}" == *"FAILED"*   ]] && col="${RED}"
    [[ "${s}" == *"ROLLBACK"* ]] && col="${YELLOW}"
    [[ "${s}" == *"COMPLETE"* ]] && col="${GREEN}"
    printf "  ${col}%-8s${NC}  %-28s  %-35s  %-26s  %s\n" \
      "${t:11:8}" "${label:0:28}" "${r:0:35}" "${s:0:26}" "${m:0:90}"
    # Auto-discover nested stacks as they're created
    if [[ "${ty}" == "AWS::CloudFormation::Stack" && -n "${p}" && "${WATCH_NESTED}" != *"${p}"* ]]; then
      WATCH_NESTED="${WATCH_NESTED} ${p}"
    fi
  done < <(echo "${events}" | python3 -c "
import sys,json
for e in sorted(json.load(sys.stdin), key=lambda x: x['t']):
    print('\t'.join([e['id'],e['t'],e['r'],e.get('ty',''),e['s'],(e['m'] or ''),(e.get('p') or '')]))
" 2>/dev/null)
}

while kill -0 "${DEPLOY_PID}" 2>/dev/null; do
  _print_stack_events "${STACK_NAME}" "${STACK_NAME}"
  for nested_arn in ${WATCH_NESTED}; do
    _print_stack_events "${nested_arn##*/connect-basic-}" "${nested_arn}"
  done
  sleep 4
done

wait "${DEPLOY_PID}"
DEPLOY_EXIT=$?

# aws cloudformation deploy can exit non-zero even when CFN itself succeeded.
# Trust the actual stack status over the CLI exit code.
FINAL_STATUS=$(${AWS} cloudformation describe-stacks \
  --stack-name "${STACK_NAME}" \
  --query "Stacks[0].StackStatus" --output text 2>/dev/null || echo "UNKNOWN")
if [[ "${FINAL_STATUS}" == *"_COMPLETE" && "${FINAL_STATUS}" != *"ROLLBACK"* ]]; then
  DEPLOY_EXIT=0
fi

if [[ ${DEPLOY_EXIT} -ne 0 ]]; then
  echo ""
  error "Deploy FAILED (stack status: ${FINAL_STATUS}) — fetching failure details..."

  # Root stack failures
  echo ""
  warn "── Root stack failures ──────────────────────────────────────────"
  ${AWS} cloudformation describe-stack-events \
    --stack-name "${STACK_NAME}" \
    --query "StackEvents[?contains(ResourceStatus,'FAILED')].{Resource:LogicalResourceId,Reason:ResourceStatusReason}" \
    --output table 2>&1 || true

  # Drill into any nested stacks still alive
  echo ""
  warn "── Nested stack failures ────────────────────────────────────────"
  NESTED_ARNS=$(${AWS} cloudformation describe-stack-events \
    --stack-name "${STACK_NAME}" \
    --query "StackEvents[?contains(ResourceStatusReason,'arn:aws:cloudformation')].ResourceStatusReason" \
    --output text 2>/dev/null \
    | grep -oE 'arn:aws:cloudformation:[^ ]+stack/[^ ]+' || true)

  for nested_arn in ${NESTED_ARNS}; do
    nested_name=$(basename "${nested_arn%%/*}")
    echo ""
    info "Events for nested stack: ${nested_name}"
    ${AWS} cloudformation describe-stack-events \
      --stack-name "${nested_arn}" \
      --query "StackEvents[?contains(ResourceStatus,'FAILED')].{Resource:LogicalResourceId,Reason:ResourceStatusReason}" \
      --output table 2>/dev/null || warn "  (stack already deleted)"
  done

  exit 1
fi

# ── Associate phone number with the inbound voice contact flow ─────────────────
# AWS::Connect::PhoneNumber has no CFN property for this association, so it is
# performed here after the stack is stable.
if [[ "${CLAIM_PHONE_NUMBER}" == "true" ]]; then
  info "Associating phone number with InboundVoiceFlow..."
  INSTANCE_ID=$(${AWS} cloudformation describe-stacks \
    --stack-name "${STACK_NAME}" \
    --query "Stacks[0].Outputs[?OutputKey=='ConnectInstanceId'].OutputValue" \
    --output text)
  PHONE_NUMBER_ARN=$(${AWS} cloudformation describe-stacks \
    --stack-name "${STACK_NAME}" \
    --query "Stacks[0].Outputs[?OutputKey=='PhoneNumberArn'].OutputValue" \
    --output text)
  VOICE_FLOW_ARN=$(${AWS} cloudformation describe-stacks \
    --stack-name "${STACK_NAME}" \
    --query "Stacks[0].Outputs[?OutputKey=='InboundVoiceFlowArn'].OutputValue" \
    --output text)
  ${AWS} connect associate-phone-number-contact-flow \
    --instance-id     "${INSTANCE_ID}" \
    --phone-number-id "${PHONE_NUMBER_ARN}" \
    --contact-flow-id "${VOICE_FLOW_ARN}"
  success "Phone number associated with InboundVoiceFlow"
else
  warn "Phone number not claimed (CLAIM_PHONE_NUMBER=false). Claim manually when numbers are available."
fi

# ── Print outputs ─────────────────────────────────────────────────────────────
echo ""
success "Stack deployed successfully!"
echo ""
info "Stack outputs:"
${AWS} cloudformation describe-stacks \
  --stack-name "${STACK_NAME}" \
  --query "Stacks[0].Outputs[*].{Key:OutputKey,Value:OutputValue}" \
  --output table
