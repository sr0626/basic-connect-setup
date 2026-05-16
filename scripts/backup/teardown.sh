#!/usr/bin/env bash
# =============================================================================
# teardown.sh — Delete the Connect CloudFormation stack (and optionally S3)
# Usage: ./scripts/teardown.sh -s STACK_NAME -b BUCKET [OPTIONS]
#
# Options:
#   -s, --stack-name    CloudFormation stack name    (required)
#   -b, --bucket        S3 bucket used for templates (required)
#   -r, --region        AWS region                   (default: us-east-1)
#   -p, --profile       AWS CLI profile              (default: default)
#       --delete-bucket Also empty + delete the templates S3 bucket
# =============================================================================
set -euo pipefail

STACK_NAME=""
TEMPLATES_BUCKET=""
REGION="us-east-1"
PROFILE="default"
DELETE_BUCKET=false

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
info()    { echo -e "${BLUE}[INFO]${NC}  $*"; }
success() { echo -e "${GREEN}[OK]${NC}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error()   { echo -e "${RED}[ERROR]${NC} $*" >&2; exit 1; }

while [[ $# -gt 0 ]]; do
  case $1 in
    -s|--stack-name)    STACK_NAME="$2";        shift 2 ;;
    -b|--bucket)        TEMPLATES_BUCKET="$2";  shift 2 ;;
    -r|--region)        REGION="$2";            shift 2 ;;
    -p|--profile)       PROFILE="$2";           shift 2 ;;
        --delete-bucket) DELETE_BUCKET=true;    shift ;;
    *) error "Unknown argument: $1" ;;
  esac
done

[[ -z "$STACK_NAME"       ]] && error "--stack-name is required"
[[ -z "$TEMPLATES_BUCKET" ]] && error "--bucket is required"

AWS="aws --region ${REGION} --profile ${PROFILE}"

# ── Confirm ────────────────────────────────────────────────────────────────────
echo ""
warn "This will DELETE stack '${STACK_NAME}' and ALL its nested stacks."
warn "NOTE: The call recordings S3 bucket has DeletionPolicy=Retain — it will NOT be deleted."
echo ""
read -rp "Type the stack name to confirm deletion: " CONFIRM

[[ "${CONFIRM}" != "${STACK_NAME}" ]] && error "Confirmation did not match. Aborted."

# ── Delete stack ───────────────────────────────────────────────────────────────
info "Deleting stack '${STACK_NAME}'..."
${AWS} cloudformation delete-stack --stack-name "${STACK_NAME}"

info "Waiting for deletion to complete (this can take 10-15 minutes)..."
${AWS} cloudformation wait stack-delete-complete --stack-name "${STACK_NAME}"
success "Stack '${STACK_NAME}' deleted"

# ── Optionally delete the templates bucket ─────────────────────────────────────
if [[ "${DELETE_BUCKET}" == "true" ]]; then
  warn "Emptying and deleting S3 bucket '${TEMPLATES_BUCKET}'..."
  ${AWS} s3 rm "s3://${TEMPLATES_BUCKET}" --recursive
  ${AWS} s3api delete-bucket --bucket "${TEMPLATES_BUCKET}"
  success "Bucket '${TEMPLATES_BUCKET}' deleted"
fi

echo ""
success "Teardown complete."
