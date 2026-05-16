#!/usr/bin/env bash
# =============================================================================
# teardown.sh — Delete the Connect CloudFormation stack (and optionally S3)
# Edit the CONFIG section below before running.
# =============================================================================
set -euo pipefail

# ── CONFIG — edit these before running ────────────────────────────────────────
STACK_NAME="connect-basic"
TEMPLATES_BUCKET="my-cft-templates-bucket"  # S3 bucket used for templates

REGION="us-east-1"
PROFILE="default"
DELETE_BUCKET=false     # Set to true to also empty + delete the templates bucket
# ── END CONFIG ─────────────────────────────────────────────────────────────────

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
info()    { echo -e "${BLUE}[INFO]${NC}  $*"; }
success() { echo -e "${GREEN}[OK]${NC}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error()   { echo -e "${RED}[ERROR]${NC} $*" >&2; exit 1; }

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
