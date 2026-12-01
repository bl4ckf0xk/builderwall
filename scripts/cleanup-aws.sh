#!/usr/bin/env bash
set -euo pipefail

# Clean up all AWS resources created by deploying BuilderWall with AWS Amplify Gen 3.
#
# What this removes:
#   1. The Amplify Gen 3 app (environments, deployments, backend Postgres DBs, auth users,
#      and best-effort environment IAM roles) via `aws amplifygen3 app delete`.
#   2. CloudWatch Logs log groups under `/aws/amplifygen3/<app>/` (kept by `app delete`).
#   3. Any leftover IAM roles belonging specifically to this app's environments if
#      best-effort role cleanup during `app delete` missed them.
#
# Local files (amplify.jsonc, migrations/, source code) are preserved.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

APP_NAME=""
REGION=""
PROFILE=""
ASSUME_YES=false
DRY_RUN=false

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

Options:
  --app <name>        Amplify Gen 3 app name (default: read from amplify.jsonc, else "builderwall")
  --region <region>   AWS region override (default: AWS CLI configured region)
  --profile <profile> AWS CLI profile to use
  --dry-run           Show what would be deleted without making changes
  -y, --yes           Skip confirmation prompt
  -h, --help          Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --app)
      if [[ $# -lt 2 || -z "${2:-}" ]]; then
        echo "Error: --app requires a non-empty value." >&2
        exit 1
      fi
      APP_NAME="$2"
      shift 2
      ;;
    --region)
      if [[ $# -lt 2 || -z "${2:-}" ]]; then
        echo "Error: --region requires a non-empty value." >&2
        exit 1
      fi
      REGION="$2"
      shift 2
      ;;
    --profile)
      if [[ $# -lt 2 || -z "${2:-}" ]]; then
        echo "Error: --profile requires a non-empty value." >&2
        exit 1
      fi
      PROFILE="$2"
      shift 2
      ;;
    --dry-run)
      DRY_RUN=true
      shift
      ;;
    -y|--yes)
      ASSUME_YES=true
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

# Helper: strip // and /* */ comments from JSONC safely (preserving string literals)
parse_jsonc_info() {
  node -e '
    const fs = require("fs");
    const raw = fs.readFileSync(process.argv[1], "utf8");
    const stripped = raw.replace(
      /"(?:\\.|[^"\\])*"|\/\/[^\r\n]*|\/\*[\s\S]*?\*\//g,
      (match) => (match.startsWith("\"") ? match : "")
    );
    try {
      const cfg = JSON.parse(stripped);
      const name = typeof cfg.name === "string" ? cfg.name : "";
      const envs = cfg.env && typeof cfg.env === "object" ? Object.keys(cfg.env) : [];
      console.log(JSON.stringify({ name, envs }));
    } catch {
      console.log(JSON.stringify({ name: "", envs: [] }));
    }
  ' "$1"
}

CONFIG_ENVS_JSON="[]"
if [[ -f "${PROJECT_ROOT}/amplify.jsonc" ]] && command -v node >/dev/null 2>&1; then
  PARSED_JSONC="$(parse_jsonc_info "${PROJECT_ROOT}/amplify.jsonc")"
  if [[ -z "${APP_NAME}" ]]; then
    APP_NAME="$(node -e 'const d = JSON.parse(process.argv[1]); if (d.name) process.stdout.write(d.name);' "${PARSED_JSONC}")"
  fi
  CONFIG_ENVS_JSON="$(node -e 'const d = JSON.parse(process.argv[1]); process.stdout.write(JSON.stringify(d.envs || []));' "${PARSED_JSONC}")"
fi
APP_NAME="${APP_NAME:-builderwall}"

if ! [[ "${APP_NAME}" =~ ^[a-zA-Z0-9._-]+$ ]]; then
  echo "Error: Invalid app name '${APP_NAME}'." >&2
  exit 1
fi

AWS_ARGS=(--no-cli-pager)
if [[ -n "${REGION}" ]]; then
  AWS_ARGS+=(--region "${REGION}")
fi
if [[ -n "${PROFILE}" ]]; then
  AWS_ARGS+=(--profile "${PROFILE}")
fi

if ! command -v aws >/dev/null 2>&1; then
  echo "Error: AWS CLI ('aws') is not installed or not in PATH." >&2
  exit 1
fi

# Verify AWS credentials and print target account/region
ACCOUNT_ID="$(aws "${AWS_ARGS[@]}" sts get-caller-identity --query Account --output text)"
EFFECTIVE_REGION="${REGION:-$(aws "${AWS_ARGS[@]}" configure get region || true)}"
EFFECTIVE_REGION="${EFFECTIVE_REGION:-default}"

echo "============================================================"
echo "AWS Amplify Gen 3 Full Cleanup"
echo "  App Name:    ${APP_NAME}"
echo "  AWS Account: ${ACCOUNT_ID}"
echo "  AWS Region:  ${EFFECTIVE_REGION}"
echo "  Dry Run:     ${DRY_RUN}"
echo "============================================================"
echo ""
echo "This will permanently delete:"
echo "  - Amplify Gen 3 app '${APP_NAME}' (all environments, deployments, Postgres DBs & auth users)"
echo "  - CloudWatch Logs groups under '/aws/amplifygen3/${APP_NAME}/'"
echo "  - Any leftover IAM roles belonging exclusively to '${APP_NAME}'"
echo ""

if [[ "${DRY_RUN}" == false && "${ASSUME_YES}" == false ]]; then
  read -r -p "Type '${APP_NAME}' to confirm permanent deletion: " CONFIRM
  if [[ "${CONFIRM}" != "${APP_NAME}" ]]; then
    echo "Aborted."
    exit 1
  fi
fi

# Inspect app metadata before deletion to record exact IAM role ARNs & environment names
APP_GET_JSON="$(aws "${AWS_ARGS[@]}" amplifygen3 app get --app "${APP_NAME}" --output json 2>/dev/null || echo "{}")"

# 1. Delete Amplify Gen 3 App (deletes environments, deployments, backend DBs, auth users, and best-effort IAM roles)
echo ""
echo "[1/4] Deleting Amplify Gen 3 app '${APP_NAME}'..."
if [[ "${DRY_RUN}" == true ]]; then
  echo "  [dry-run] aws ${AWS_ARGS[*]} amplifygen3 app delete --app ${APP_NAME} --yes"
else
  aws "${AWS_ARGS[@]}" amplifygen3 app delete --app "${APP_NAME}" --yes
fi

# 2. Delete CloudWatch Logs groups (explicitly kept by `aws amplifygen3 app delete`)
# Trailing slash prevents prefix collisions with apps like `${APP_NAME}-v2`
echo ""
echo "[2/4] Cleaning up CloudWatch Log Groups under '/aws/amplifygen3/${APP_NAME}/'..."
LOG_GROUP_PREFIX="/aws/amplifygen3/${APP_NAME}/"
LOG_GROUPS="$(aws "${AWS_ARGS[@]}" logs describe-log-groups \
  --log-group-name-prefix "${LOG_GROUP_PREFIX}" \
  --query 'logGroups[].logGroupName' \
  --output text || true)"

if [[ -z "${LOG_GROUPS}" || "${LOG_GROUPS}" == "None" ]]; then
  echo "  No CloudWatch Log Groups found with prefix '${LOG_GROUP_PREFIX}'."
else
  for lg in ${LOG_GROUPS}; do
    if [[ "${DRY_RUN}" == true ]]; then
      echo "  [dry-run] Would delete log group: ${lg}"
    else
      echo "  Deleting log group: ${lg}"
      aws "${AWS_ARGS[@]}" logs delete-log-group --log-group-name "${lg}"
    fi
  done
fi

# 3. Clean up any leftover IAM roles strictly belonging to this app (never substring-matching `${APP_NAME}-other`)
echo ""
echo "[3/4] Checking for leftover IAM roles for '${APP_NAME}'..."
ALL_ROLES_JSON="$(aws "${AWS_ARGS[@]}" iam list-roles --output json 2>/dev/null || echo '{"Roles":[]}')"

LEFTOVER_ROLES=""
if command -v node >/dev/null 2>&1; then
  LEFTOVER_ROLES="$(node -e '
    const appName = process.argv[1];
    const region = process.argv[2];
    const configEnvs = JSON.parse(process.argv[3] || "[]");
    const appMeta = JSON.parse(process.argv[4] || "{}");
    const rolesDoc = JSON.parse(process.argv[5] || "{\"Roles\":[]}");

    const explicitRoleNames = new Set();
    const envNames = new Set(["production", "preview", ...configEnvs]);

    // Walk `app get` JSON for any explicit IAM role ARNs and environment names
    (function walk(val) {
      if (!val) return;
      if (typeof val === "string") {
        const m = val.match(/^arn:aws[a-z-]*:iam::\d+:role\/(?:.*\/)?([^/]+)$/);
        if (m) explicitRoleNames.add(m[1]);
        return;
      }
      if (Array.isArray(val)) {
        for (const item of val) walk(item);
        return;
      }
      if (typeof val === "object") {
        if (typeof val.Name === "string") envNames.add(val.Name);
        if (typeof val.name === "string" && val.name !== appName) envNames.add(val.name);
        for (const v of Object.values(val)) walk(v);
      }
    })(appMeta);

    const esc = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
    const envAlt = Array.from(envNames).map(esc).join("|");
    const regPart = region && region !== "default" ? `(?:${esc(region)}-)?` : "(?:[a-z]{2}-[a-z]+-\\d+-)?";
    const exactPattern = new RegExp(
      `^amplifygen3-${regPart}${esc(appName)}(?:-(?:${envAlt}))?(?:-(?:role|exec|service|ssr|compute))?$`
    );

    const matched = [];
    for (const r of rolesDoc.Roles || []) {
      const name = r.RoleName;
      if (explicitRoleNames.has(name) || exactPattern.test(name)) {
        matched.push(name);
      }
    }
    process.stdout.write(matched.join("\n"));
  ' "${APP_NAME}" "${EFFECTIVE_REGION}" "${CONFIG_ENVS_JSON}" "${APP_GET_JSON}" "${ALL_ROLES_JSON}")"
fi

if [[ -z "${LEFTOVER_ROLES}" ]]; then
  echo "  No leftover IAM roles found."
else
  while IFS= read -r role; do
    [[ -z "${role}" ]] && continue
    if [[ "${DRY_RUN}" == true ]]; then
      echo "  [dry-run] Would detach policies and delete IAM role: ${role}"
      continue
    fi
    echo "  Cleaning up IAM role: ${role}"

    INSTANCE_PROFILES="$(aws "${AWS_ARGS[@]}" iam list-instance-profiles-for-role \
      --role-name "${role}" \
      --query 'InstanceProfiles[].InstanceProfileName' \
      --output text || true)"
    if [[ -n "${INSTANCE_PROFILES}" && "${INSTANCE_PROFILES}" != "None" ]]; then
      for profile_name in ${INSTANCE_PROFILES}; do
        aws "${AWS_ARGS[@]}" iam remove-role-from-instance-profile \
          --instance-profile-name "${profile_name}" \
          --role-name "${role}"
      done
    fi

    ATTACHED_POLICIES="$(aws "${AWS_ARGS[@]}" iam list-attached-role-policies \
      --role-name "${role}" \
      --query 'AttachedPolicies[].PolicyArn' \
      --output text || true)"
    if [[ -n "${ATTACHED_POLICIES}" && "${ATTACHED_POLICIES}" != "None" ]]; then
      for policy_arn in ${ATTACHED_POLICIES}; do
        aws "${AWS_ARGS[@]}" iam detach-role-policy \
          --role-name "${role}" \
          --policy-arn "${policy_arn}"
      done
    fi

    INLINE_POLICIES="$(aws "${AWS_ARGS[@]}" iam list-role-policies \
      --role-name "${role}" \
      --query 'PolicyNames[]' \
      --output text || true)"
    if [[ -n "${INLINE_POLICIES}" && "${INLINE_POLICIES}" != "None" ]]; then
      for policy_name in ${INLINE_POLICIES}; do
        aws "${AWS_ARGS[@]}" iam delete-role-policy \
          --role-name "${role}" \
          --policy-name "${policy_name}"
      done
    fi

    aws "${AWS_ARGS[@]}" iam delete-role --role-name "${role}"
    echo "  Deleted IAM role: ${role}"
  done <<< "${LEFTOVER_ROLES}"
fi

# 4. Verify cleanup
echo ""
echo "[4/4] Verifying remaining Amplify Gen 3 apps..."
if [[ "${DRY_RUN}" == true ]]; then
  echo "  [dry-run] Skipping verification."
else
  aws "${AWS_ARGS[@]}" amplifygen3 app list || true
fi

echo ""
echo "Cleanup complete. Note: Backend Postgres databases are deleted asynchronously in the background (may take a few minutes)."
