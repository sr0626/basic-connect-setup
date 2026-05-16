#!/usr/bin/env bash
# =============================================================================
# validate.sh — Validate all CFT templates (cfn-lint + AWS validate-template)
# Usage: ./scripts/validate.sh [--region us-east-1] [--profile default]
# =============================================================================
set -euo pipefail

REGION="us-east-1"
PROFILE="default"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CFT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
info()    { echo -e "${BLUE}[INFO]${NC}  $*"; }
success() { echo -e "${GREEN}[OK]${NC}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error()   { echo -e "${RED}[ERROR]${NC} $*" >&2; exit 1; }

while [[ $# -gt 0 ]]; do
  case $1 in
    -r|--region)  REGION="$2";  shift 2 ;;
    -p|--profile) PROFILE="$2"; shift 2 ;;
    *) error "Unknown argument: $1" ;;
  esac
done

AWS="aws --region ${REGION} --profile ${PROFILE}"
TEMPLATES=("${CFT_ROOT}/main.yaml" "${CFT_ROOT}/stacks/"*.yaml)
PASS=0; FAIL=0

echo ""
info "Validating ${#TEMPLATES[@]} templates..."
echo ""

# ── cfn-lint pass ──────────────────────────────────────────────────────────────
if command -v cfn-lint >/dev/null 2>&1; then
  info "Running cfn-lint..."
  for tpl in "${TEMPLATES[@]}"; do
    name=$(basename "${tpl}")
    if cfn-lint "${tpl}" 2>/dev/null; then
      echo -e "  ${GREEN}✓${NC}  ${name}"
      ((PASS++))
    else
      echo -e "  ${RED}✗${NC}  ${name}"
      ((FAIL++))
    fi
  done
else
  warn "cfn-lint not found. Install: pip install cfn-lint"
fi

echo ""
# ── AWS CloudFormation validate-template pass ──────────────────────────────────
info "Running aws cloudformation validate-template..."
for tpl in "${TEMPLATES[@]}"; do
  name=$(basename "${tpl}")
  if ${AWS} cloudformation validate-template \
      --template-body "file://${tpl}" >/dev/null 2>&1; then
    echo -e "  ${GREEN}✓${NC}  ${name}"
  else
    echo -e "  ${RED}✗${NC}  ${name}"
    ${AWS} cloudformation validate-template --template-body "file://${tpl}" 2>&1 | sed 's/^/      /'
    ((FAIL++))
  fi
done

echo ""
if [[ ${FAIL} -eq 0 ]]; then
  success "All templates passed validation"
else
  error "${FAIL} template(s) failed validation"
fi
