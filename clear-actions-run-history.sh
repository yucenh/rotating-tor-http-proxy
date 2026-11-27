#!/bin/bash
set -euo pipefail

REPO="${1:-$(gh repo view --json nameWithOwner -q .nameWithOwner)}"
WORKFLOW_NAME="${2:-auto-upgrade}"

WORKFLOW_ID=$(
   gh api "repos/${REPO}/actions/workflows" --paginate |
      jq -r --arg name "${WORKFLOW_NAME}" '.workflows[] | select(.name == $name) | .id'
)

if [[ -z "${WORKFLOW_ID}" ]]; then
   echo "Workflow '${WORKFLOW_NAME}' not found in ${REPO}" >&2
   exit 1
fi

mapfile -t RUN_IDS < <(
   gh api "repos/${REPO}/actions/workflows/${WORKFLOW_ID}/runs" --paginate |
      jq -r '.workflow_runs[].id'
)

if [[ ${#RUN_IDS[@]} -eq 0 ]]; then
   echo "No workflow runs found for '${WORKFLOW_NAME}' in ${REPO}"
   exit 0
fi

for run_id in "${RUN_IDS[@]}"; do
   echo "Deleting Run ID ${run_id}"
   gh api "repos/${REPO}/actions/runs/${run_id}" -X DELETE >/dev/null
done
