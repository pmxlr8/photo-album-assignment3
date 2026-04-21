#!/bin/bash
# =============================================================================
# shutdown.sh — Tear down expensive resources to avoid charges
# =============================================================================
# This script deletes the expensive, always-on resources:
#   1. OpenSearch domain (~$1.40/day)
#   2. CodePipelines (x2, ~$2/month)
#   3. CodeBuild project
#   4. CloudFormation stack (duplicate resources)
#   5. Artifacts bucket
#
# Kept (free at rest):
#   - Lambda functions (code intact)
#   - API Gateway
#   - Lex bot
#   - Both S3 buckets (photos + frontend)
#   - IAM roles
#
# Usage:
#   chmod +x shutdown.sh
#   ./shutdown.sh
# =============================================================================

set -e

REGION="us-east-1"
ARTIFACTS_BUCKET="pm4084-codepipeline-artifacts"

echo "=============================================================="
echo "  AI PHOTO ALBUM — SHUTDOWN (saves money)"
echo "=============================================================="

read -p "Are you sure you want to delete OpenSearch and pipelines? (yes/no) " CONFIRM
if [ "$CONFIRM" != "yes" ]; then
    echo "Aborted."
    exit 1
fi

echo ""
echo "[1/5] Deleting OpenSearch domain..."
aws opensearch delete-domain --domain-name photos --region "$REGION" >/dev/null 2>&1 && \
    echo "  OpenSearch domain deletion initiated." || echo "  (already gone)"

echo ""
echo "[2/5] Deleting CodePipelines..."
aws codepipeline delete-pipeline --name photo-album-backend-pipeline --region "$REGION" 2>/dev/null && echo "  Backend pipeline deleted." || echo "  Backend pipeline: (already gone)"
aws codepipeline delete-pipeline --name photo-album-frontend-pipeline --region "$REGION" 2>/dev/null && echo "  Frontend pipeline deleted." || echo "  Frontend pipeline: (already gone)"

echo ""
echo "[3/5] Deleting CodeBuild project..."
aws codebuild delete-project --name photo-album-backend-build --region "$REGION" 2>/dev/null && echo "  CodeBuild project deleted." || echo "  (already gone)"

echo ""
echo "[4/5] Deleting CloudFormation stack..."
aws cloudformation delete-stack --stack-name photo-album-stack --region "$REGION" 2>/dev/null && \
    echo "  Stack deletion initiated." || echo "  (already gone)"

echo ""
echo "[5/5] Deleting artifacts bucket..."
aws s3 rb "s3://${ARTIFACTS_BUCKET}" --force --region "$REGION" 2>/dev/null && \
    echo "  Artifacts bucket deleted." || echo "  (already gone)"

echo ""
echo "=============================================================="
echo "  SHUTDOWN COMPLETE"
echo "=============================================================="
echo "  Monthly cost should now be ~$0"
echo "  To bring everything back up, run: ./resurrect.sh"
echo "=============================================================="
