#!/usr/bin/env bash
# =============================================================================
# deploy.sh — Upload nested templates to S3, then deploy the root stack
# Usage: ./scripts/deploy.sh [OPTIONS]
#
# Options:
#   -a, --alias         Connect instance alias         (required)
#   -b, --bucket        S3 bucket for templates        (required)
#   -s, --stack-name    CloudFormation stack name      (default: connect-basic)
#   -r, --region        AWS region                     (default: us-east-1)
#   -p, --profile       AWS CLI profile                (default: default)
#   -c, --country-code  Phone number country code      (default: US)
#   -l, --lambda-name   Lambda function name           (default: connect-integration-lambda)
#       --dry-run       Validate + show changeset only, do not deploy
# =============================================================================
set -euo pipefail

# ── Defaults ──────────────────────────────────────────────────────────────────
STACK_NAME="connect-basic"
REGION="us-east-1"
PROFILE="default"
COUNTRY_CODE="US"
LAMBDA_NAME="connect-integration-lambda"
CTR_SHARDS=1
AGENT_EVENT_SHARDS=1
DRY_RUN=false
INSTANCE_ALIAS="my-basic-connect"
TEMPLATES_BUCKET=""

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CFT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# ── Colour helpers ─────────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
info()    { echo -e "${BLUE}[INFO]${NC}  $*"; }
success() { echo -e "${GREEN}[OK]${NC}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error()   { echo -e "${RED}[ERROR]${NC} $*" >&2; exit 1; }

# ── Argument parsing ───────────────────────────────────────────────────────────
while [[ $# -gt 0 ]]; do
  case $1 in
    -a|--alias)          INSTANCE_ALIAS="$2";      shift 2 ;;
    -b|--bucket)         TEMPLATES_BUCKET="$2";    shift 2 ;;
    -s|--stack-name)     STACK_NAME="$2";          shift 2 ;;
    -r|--region)         REGION="$2";              shift 2 ;;
    -p|--profile)        PROFILE="$2";             shift 2 ;;
    -c|--country-code)   COUNTRY_CODE="$2";        shift 2 ;;
    -l|--lambda-name)    LAMBDA_NAME="$2";         shift 2 ;;
        --ctr-shards)    CTR_SHARDS="$2";          shift 2 ;;
        --agent-shards)  AGENT_EVENT_SHARDS="$2";  shift 2 ;;
        --dry-run)       DRY_RUN=true;             shift   ;;
    -h|--help)
      sed -n '2,15p' "${BASH_SOURCE[0]}" | sed 's/^# \?//'
      exit 0
      ;;
    *) error "Unknown argument: $1. Run with --help for usage." ;;
  esac
done

[[ -z "$INSTANCE_ALIAS"   ]] && error "--alias is required"
[[ -z "$TEMPLATES_BUCKET" ]] && error "--bucket is required"

AWS="aws --region ${REGION} --profile ${PROFILE}"
S3_PREFIX="cft"

# ── Pre-flight checks ──────────────────────────────────────────────────────────
info "Pre-flight checks..."
command -v aws  >/dev/null 2>&1 || error "aws CLI not found"
command -v python3 >/dev/null 2>&1 || error "python3 not found (needed for cfn-lint)"

${AWS} sts get-caller-identity >/dev/null 2>&1 || error "AWS credentials not configured for profile '${PROFILE}'"
success "AWS credentials OK"

# ── Validate all templates (cfn-lint if available, else cloudformation validate) ──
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
  if ${AWS} cloudformation describe-stacks --stack-name "${STACK_NAME}" &>/dev/null; then
    CS_TYPE="UPDATE"
  else
    CS_TYPE="CREATE"
  fi
  info "Dry run: creating ${CS_TYPE} changeset '${CHANGESET_NAME}'..."
  ${AWS} cloudformation create-change-set \
    --stack-name    "${STACK_NAME}" \
    --change-set-name "${CHANGESET_NAME}" \
    --change-set-type "${CS_TYPE}" \
    --template-url  "https://${TEMPLATES_BUCKET}.s3.${REGION}.amazonaws.com/${S3_PREFIX}/main.yaml" \
    --capabilities  CAPABILITY_NAMED_IAM CAPABILITY_AUTO_EXPAND \
    --parameters \
      ParameterKey=InstanceAlias,ParameterValue="${INSTANCE_ALIAS}" \
      ParameterKey=PhoneNumberCountryCode,ParameterValue="${COUNTRY_CODE}" \
      ParameterKey=LambdaFunctionName,ParameterValue="${LAMBDA_NAME}" \
      ParameterKey=CTRShardCount,ParameterValue="${CTR_SHARDS}" \
      ParameterKey=AgentEventsShardCount,ParameterValue="${AGENT_EVENT_SHARDS}" \
      ParameterKey=TemplatesBucket,ParameterValue="${TEMPLATES_BUCKET}" >/dev/null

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

# ── Deploy ────────────────────────────────────────────────────────────────────
info "Deploying stack '${STACK_NAME}' to ${REGION}..."
${AWS} cloudformation deploy \
  --stack-name    "${STACK_NAME}" \
  --template-url  "https://${TEMPLATES_BUCKET}.s3.${REGION}.amazonaws.com/${S3_PREFIX}/main.yaml" \
  --capabilities  CAPABILITY_NAMED_IAM CAPABILITY_AUTO_EXPAND \
  --no-fail-on-empty-changeset \
  --parameter-overrides \
    InstanceAlias="${INSTANCE_ALIAS}" \
    PhoneNumberCountryCode="${COUNTRY_CODE}" \
    LambdaFunctionName="${LAMBDA_NAME}" \
    CTRShardCount="${CTR_SHARDS}" \
    AgentEventsShardCount="${AGENT_EVENT_SHARDS}" \
    TemplatesBucket="${TEMPLATES_BUCKET}"

# ── Associate phone number with the inbound voice contact flow ─────────────────
# AWS::Connect::PhoneNumber has no CFN property for this association, so it is
# performed here after the stack is stable.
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
  --instance-id      "${INSTANCE_ID}" \
  --phone-number-id  "${PHONE_NUMBER_ARN}" \
  --contact-flow-id  "${VOICE_FLOW_ARN}"
success "Phone number associated with InboundVoiceFlow"

# ── Print outputs ─────────────────────────────────────────────────────────────
echo ""
success "Stack deployed successfully!"
echo ""
info "Stack outputs:"
${AWS} cloudformation describe-stacks \
  --stack-name "${STACK_NAME}" \
  --query "Stacks[0].Outputs[*].{Key:OutputKey,Value:OutputValue}" \
  --output table
