#!/bin/bash
# =============================================================================
# resurrect.sh — Spin up the Photo Album infrastructure
# =============================================================================
# This script brings back the deleted resources after we shut them down
# to save money. Keeps the existing Lambdas, API Gateway, Lex bot,
# S3 buckets, and IAM roles that are still alive.
#
# It recreates:
#   1. OpenSearch domain "photos"
#   2. Maps Lambda IAM role to OpenSearch all_access
#   3. Updates Lambda code with new OpenSearch endpoint
#   4. Redeploys both Lambdas
#   5. Recreates CodePipelines (P1 backend, P2 frontend)
#   6. Redeploys CloudFormation stack
#
# Usage:
#   chmod +x resurrect.sh
#   ./resurrect.sh
# =============================================================================

set -e  # Exit on any error

# ----- Configuration -----
ACCOUNT_ID="032474760977"
REGION="us-east-1"
PREFIX="pm4084-photo-album"
CF_PREFIX="pm4084-cf-photo-album"
OS_DOMAIN="photos"
OS_MASTER_USER="admin"
OS_MASTER_PASS="Admin@12345"
LAMBDA_ROLE_ARN="arn:aws:iam::${ACCOUNT_ID}:role/pm4084-lambda-role"
ARTIFACTS_BUCKET="pm4084-codepipeline-artifacts"
GITHUB_CONNECTION_ARN=""  # Will be set below

# Project root (detect the parent of this script's dir)
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"

echo "=============================================================="
echo "  AI PHOTO ALBUM — RESURRECTION SCRIPT"
echo "=============================================================="
echo "  Region:       $REGION"
echo "  Account:      $ACCOUNT_ID"
echo "  Project root: $PROJECT_ROOT"
echo "=============================================================="
echo ""

# =============================================================================
# STEP 1: Create OpenSearch domain
# =============================================================================
echo "[1/6] Creating OpenSearch domain '$OS_DOMAIN' (this takes ~10-15 min)..."

if aws opensearch describe-domain --domain-name "$OS_DOMAIN" --region "$REGION" >/dev/null 2>&1; then
    echo "  OpenSearch domain already exists — skipping creation"
else
    aws opensearch create-domain \
        --domain-name "$OS_DOMAIN" \
        --engine-version OpenSearch_2.11 \
        --cluster-config '{"InstanceType":"t3.small.search","InstanceCount":1}' \
        --ebs-options '{"EBSEnabled":true,"VolumeType":"gp3","VolumeSize":10}' \
        --access-policies "{\"Version\":\"2012-10-17\",\"Statement\":[{\"Effect\":\"Allow\",\"Principal\":{\"AWS\":\"*\"},\"Action\":\"es:*\",\"Resource\":\"arn:aws:es:${REGION}:${ACCOUNT_ID}:domain/${OS_DOMAIN}/*\"}]}" \
        --node-to-node-encryption-options '{"Enabled":true}' \
        --encryption-at-rest-options '{"Enabled":true}' \
        --domain-endpoint-options '{"EnforceHTTPS":true}' \
        --advanced-security-options "{\"Enabled\":true,\"InternalUserDatabaseEnabled\":true,\"MasterUserOptions\":{\"MasterUserName\":\"${OS_MASTER_USER}\",\"MasterUserPassword\":\"${OS_MASTER_PASS}\"}}" \
        --region "$REGION" >/dev/null
    echo "  OpenSearch creation initiated."
fi

echo "  Waiting for OpenSearch to become active (this takes ~10-15 min)..."
while true; do
    STATUS=$(aws opensearch describe-domain --domain-name "$OS_DOMAIN" --region "$REGION" --query "DomainStatus.Processing" --output text 2>/dev/null || echo "true")
    if [ "$STATUS" = "False" ]; then
        break
    fi
    echo "    ... still provisioning (sleeping 30s)"
    sleep 30
done

OS_ENDPOINT=$(aws opensearch describe-domain --domain-name "$OS_DOMAIN" --region "$REGION" --query "DomainStatus.Endpoint" --output text)
echo "  OpenSearch endpoint: $OS_ENDPOINT"
echo ""

# =============================================================================
# STEP 2: Map Lambda IAM role to OpenSearch all_access
# =============================================================================
echo "[2/6] Mapping Lambda IAM role to OpenSearch all_access role..."

curl -s -u "${OS_MASTER_USER}:${OS_MASTER_PASS}" \
    -X PUT "https://${OS_ENDPOINT}/_plugins/_security/api/rolesmapping/all_access" \
    -H "Content-Type: application/json" \
    -d "{
        \"backend_roles\": [\"${LAMBDA_ROLE_ARN}\"],
        \"users\": [\"${OS_MASTER_USER}\"]
    }" > /dev/null
echo "  Role mapping configured."
echo ""

# =============================================================================
# STEP 3: Update Lambda source code with new OpenSearch endpoint
# =============================================================================
echo "[3/6] Updating Lambda source code with OpenSearch endpoint..."

# sed in-place on macOS (-i '') and Linux (-i) differ — handle both
sed_inplace() {
    if [[ "$OSTYPE" == "darwin"* ]]; then
        sed -i '' "$@"
    else
        sed -i "$@"
    fi
}

# Replace whatever current OPENSEARCH_HOST is with the new endpoint
for lambda_dir in "$PROJECT_ROOT/lambda-functions/index-photos" "$PROJECT_ROOT/lambda-functions/search-photos"; do
    LAMBDA_FILE="$lambda_dir/lambda_function.py"
    sed_inplace "s|^OPENSEARCH_HOST = .*|OPENSEARCH_HOST = '${OS_ENDPOINT}'|" "$LAMBDA_FILE"
    echo "  Updated: $LAMBDA_FILE"
done
echo ""

# =============================================================================
# STEP 4: Package and redeploy both Lambdas
# =============================================================================
echo "[4/6] Packaging and redeploying Lambdas..."

for fn in index-photos search-photos; do
    echo "  Packaging $fn..."
    cd "$PROJECT_ROOT/lambda-functions/$fn"
    pip install -r requirements.txt -t . --quiet >/dev/null 2>&1 || true
    rm -f "/tmp/${fn}.zip"
    zip -r "/tmp/${fn}.zip" . -q
    echo "  Deploying $fn..."
    aws lambda update-function-code \
        --function-name "$fn" \
        --zip-file "fileb:///tmp/${fn}.zip" \
        --region "$REGION" \
        --query "LastModified" --output text
done
echo ""

# =============================================================================
# STEP 5: Recreate CodePipelines
# =============================================================================
echo "[5/6] Setting up CodePipelines..."

# Create artifact bucket if missing
if ! aws s3api head-bucket --bucket "$ARTIFACTS_BUCKET" --region "$REGION" 2>/dev/null; then
    aws s3 mb "s3://$ARTIFACTS_BUCKET" --region "$REGION" >/dev/null
    echo "  Created artifacts bucket."
fi

# Look up existing CodeStar connection (created earlier and authorized manually)
GITHUB_CONNECTION_ARN=$(aws codestar-connections list-connections \
    --provider-type GitHub \
    --region "$REGION" \
    --query "Connections[?ConnectionName=='pm4084-github-connection'].ConnectionArn | [0]" \
    --output text 2>/dev/null || echo "None")

if [ "$GITHUB_CONNECTION_ARN" = "None" ] || [ -z "$GITHUB_CONNECTION_ARN" ]; then
    echo "  Creating new CodeStar GitHub connection..."
    GITHUB_CONNECTION_ARN=$(aws codestar-connections create-connection \
        --provider-type GitHub \
        --connection-name pm4084-github-connection \
        --region "$REGION" \
        --query "ConnectionArn" --output text)
    echo ""
    echo "  !!! MANUAL STEP REQUIRED !!!"
    echo "  Go to: AWS Console > Developer Tools > Settings > Connections"
    echo "  Click 'pm4084-github-connection' and 'Update pending connection'"
    echo "  Authorize it with your GitHub account."
    echo ""
    read -p "  Press ENTER when done..."
fi
echo "  GitHub connection: $GITHUB_CONNECTION_ARN"

# Recreate CodeBuild project if missing
if ! aws codebuild batch-get-projects --names photo-album-backend-build --region "$REGION" --query "projects[0].name" --output text 2>/dev/null | grep -q "photo-album-backend-build"; then
    aws codebuild create-project \
        --name photo-album-backend-build \
        --source '{"type":"CODEPIPELINE"}' \
        --artifacts '{"type":"CODEPIPELINE"}' \
        --environment '{"type":"LINUX_CONTAINER","image":"aws/codebuild/amazonlinux2-x86_64-standard:5.0","computeType":"BUILD_GENERAL1_SMALL"}' \
        --service-role "arn:aws:iam::${ACCOUNT_ID}:role/pm4084-codebuild-role" \
        --region "$REGION" >/dev/null
    echo "  CodeBuild project created."
fi

# Pipeline P1: backend
cat > /tmp/pipeline-backend.json <<EOF
{
  "pipeline": {
    "name": "photo-album-backend-pipeline",
    "roleArn": "arn:aws:iam::${ACCOUNT_ID}:role/pm4084-codepipeline-role",
    "artifactStore": {"type": "S3", "location": "${ARTIFACTS_BUCKET}"},
    "stages": [
      {
        "name": "Source",
        "actions": [{
          "name": "SourceAction",
          "actionTypeId": {"category":"Source","owner":"AWS","provider":"CodeStarSourceConnection","version":"1"},
          "configuration": {
            "ConnectionArn": "${GITHUB_CONNECTION_ARN}",
            "FullRepositoryId": "pmxlr8/photo-album-assignment3",
            "BranchName": "main"
          },
          "outputArtifacts": [{"name": "SourceOutput"}]
        }]
      },
      {
        "name": "Build",
        "actions": [{
          "name": "BuildAction",
          "actionTypeId": {"category":"Build","owner":"AWS","provider":"CodeBuild","version":"1"},
          "configuration": {"ProjectName": "photo-album-backend-build"},
          "inputArtifacts": [{"name": "SourceOutput"}],
          "outputArtifacts": [{"name": "BuildOutput"}]
        }]
      }
    ]
  }
}
EOF

# Pipeline P2: frontend
cat > /tmp/pipeline-frontend.json <<EOF
{
  "pipeline": {
    "name": "photo-album-frontend-pipeline",
    "roleArn": "arn:aws:iam::${ACCOUNT_ID}:role/pm4084-codepipeline-role",
    "artifactStore": {"type": "S3", "location": "${ARTIFACTS_BUCKET}"},
    "stages": [
      {
        "name": "Source",
        "actions": [{
          "name": "SourceAction",
          "actionTypeId": {"category":"Source","owner":"AWS","provider":"CodeStarSourceConnection","version":"1"},
          "configuration": {
            "ConnectionArn": "${GITHUB_CONNECTION_ARN}",
            "FullRepositoryId": "pmxlr8/photo-album-assignment3",
            "BranchName": "main"
          },
          "outputArtifacts": [{"name": "SourceOutput"}]
        }]
      },
      {
        "name": "Deploy",
        "actions": [{
          "name": "DeployAction",
          "actionTypeId": {"category":"Deploy","owner":"AWS","provider":"S3","version":"1"},
          "configuration": {
            "BucketName": "${PREFIX}-frontend",
            "Extract": "true"
          },
          "inputArtifacts": [{"name": "SourceOutput"}]
        }]
      }
    ]
  }
}
EOF

# Create or update pipelines
for pname in photo-album-backend-pipeline photo-album-frontend-pipeline; do
    pfile="/tmp/pipeline-${pname#photo-album-}"
    pfile="${pfile%-pipeline}.json"
    # Map pname -> file
    case "$pname" in
        *backend*) pfile="/tmp/pipeline-backend.json" ;;
        *frontend*) pfile="/tmp/pipeline-frontend.json" ;;
    esac

    if aws codepipeline get-pipeline --name "$pname" --region "$REGION" >/dev/null 2>&1; then
        aws codepipeline update-pipeline --cli-input-json "file://${pfile}" --region "$REGION" >/dev/null
        echo "  Updated pipeline: $pname"
    else
        aws codepipeline create-pipeline --cli-input-json "file://${pfile}" --region "$REGION" >/dev/null
        echo "  Created pipeline: $pname"
    fi
done
echo ""

# =============================================================================
# STEP 6: Redeploy CloudFormation stack
# =============================================================================
echo "[6/6] Deploying CloudFormation stack..."

CF_TEMPLATE="$PROJECT_ROOT/other-scripts/cloudformation-template.yaml"

if aws cloudformation describe-stacks --stack-name photo-album-stack --region "$REGION" >/dev/null 2>&1; then
    echo "  Stack 'photo-album-stack' already exists — skipping creation"
else
    aws cloudformation create-stack \
        --stack-name photo-album-stack \
        --template-body "file://${CF_TEMPLATE}" \
        --capabilities CAPABILITY_NAMED_IAM \
        --region "$REGION" >/dev/null
    echo "  Waiting for stack creation..."
    aws cloudformation wait stack-create-complete --stack-name photo-album-stack --region "$REGION"
    echo "  Stack created successfully."
fi

echo ""
echo "=============================================================="
echo "  RESURRECTION COMPLETE"
echo "=============================================================="
echo ""
echo "  OpenSearch endpoint: ${OS_ENDPOINT}"
echo ""
echo "  Frontend URL:  http://${PREFIX}-frontend.s3-website-${REGION}.amazonaws.com"
echo "  API URL:       https://xvdo2v8616.execute-api.${REGION}.amazonaws.com/v1"
echo ""
echo "  CloudFormation stack outputs:"
aws cloudformation describe-stacks --stack-name photo-album-stack --region "$REGION" \
    --query "Stacks[0].Outputs" --output table 2>/dev/null || echo "  (none)"
echo ""
echo "  Ready for end-to-end testing!"
echo "=============================================================="
