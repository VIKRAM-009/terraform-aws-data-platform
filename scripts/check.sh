#!/usr/bin/env bash
# Run every offline check CI runs: formatting, validation, Terraform tests,
# TFLint, a Trivy misconfiguration scan and the Python tests.
#
# Terraform, TFLint and Trivy run from their official Docker images, so the
# only requirements are Docker, Python 3 and (for Python) `pip install pytest`.
# No AWS credentials are needed: tests use mocked providers.
#
#   ./scripts/check.sh            # everything
#   ./scripts/check.sh terraform  # only the Terraform checks

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

# Git Bash on Windows rewrites /paths in arguments; Docker needs them as-is.
export MSYS_NO_PATHCONV=1
if command -v cygpath >/dev/null 2>&1; then
  HOST_ROOT="$(cygpath -m "$ROOT")"
else
  HOST_ROOT="$ROOT"
fi

TF_IMAGE="hashicorp/terraform:1.17"
TFLINT_IMAGE="ghcr.io/terraform-linters/tflint:latest"
TRIVY_IMAGE="aquasec/trivy:latest"

ROOTS=(bootstrap environments/dev environments/prod)
TESTED_MODULES=(modules/secure_bucket modules/data_lake modules/ingestion modules/glue_pipeline modules/platform)

tf() {
  local dir="$1"; shift
  docker run --rm \
    -v "$HOST_ROOT:/work" -w "/work/$dir" \
    -v tf-plugin-cache:/plugin-cache -e TF_PLUGIN_CACHE_DIR=/plugin-cache \
    -e TF_IN_AUTOMATION=1 \
    "$TF_IMAGE" "$@"
}

step() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }

terraform_checks() {
  step "terraform fmt"
  tf . fmt -check -recursive -diff

  for dir in "${ROOTS[@]}"; do
    step "terraform validate: $dir"
    tf "$dir" init -backend=false -input=false >/dev/null
    tf "$dir" validate
  done

  for dir in "${TESTED_MODULES[@]}"; do
    step "terraform test: $dir"
    tf "$dir" init -backend=false -input=false >/dev/null
    tf "$dir" test
  done

  step "tflint"
  docker run --rm -v "$HOST_ROOT:/data" -w /data -v tflint-plugins:/root/.tflint.d \
    --entrypoint sh "$TFLINT_IMAGE" -c 'tflint --init >/dev/null && tflint --recursive --format compact'

  step "trivy config scan"
  docker run --rm -v "$HOST_ROOT:/src" -v trivy-cache:/root/.cache "$TRIVY_IMAGE" \
    config --quiet --exit-code 1 --severity MEDIUM,HIGH,CRITICAL \
    --skip-dirs /src/.venv --ignorefile /src/.trivyignore /src
}

python_checks() {
  step "pytest"
  local python="python"
  if [[ -x .venv/Scripts/python.exe ]]; then python=".venv/Scripts/python.exe"
  elif [[ -x .venv/bin/python ]]; then python=".venv/bin/python"; fi
  "$python" -m pytest -q
}

case "${1:-all}" in
  terraform) terraform_checks ;;
  python) python_checks ;;
  all) terraform_checks; python_checks ;;
  *) echo "usage: $0 [all|terraform|python]" >&2; exit 2 ;;
esac

step "all checks passed"
