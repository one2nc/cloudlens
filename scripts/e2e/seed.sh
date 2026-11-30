#!/usr/bin/env bash
# Seeds LocalStack with a fixed set of fixtures that scripts/e2e/smoke.sh asserts on.
# Safe to re-run: every resource is looked up before it is created.
set -euo pipefail

source "$(dirname "$0")/env.sh"
require aws zip curl

awsl() { aws --endpoint-url "$E2E_ENDPOINT" --region "$E2E_REGION" --output text "$@"; }

log() { printf '  %-10s %s\n' "$1" "$2"; }

seed_s3() {
  local b
  for b in cl-e2e-assets cl-e2e-logs; do
    if ! awsl s3api head-bucket --bucket "$b" >/dev/null 2>&1; then
      awsl s3api create-bucket --bucket "$b" >/dev/null
    fi
  done
  printf 'hello from cloudlens e2e\n' | awsl s3 cp - s3://cl-e2e-assets/docs/readme.txt >/dev/null
  printf '{"ok":true}\n' | awsl s3 cp - s3://cl-e2e-assets/config.json >/dev/null
  log s3 "cl-e2e-assets (2 objects), cl-e2e-logs"
}

seed_network() {
  VPC_ID=$(awsl ec2 describe-vpcs --filters Name=tag:Name,Values=cl-e2e-vpc --query 'Vpcs[0].VpcId')
  if [[ "$VPC_ID" == "None" || -z "$VPC_ID" ]]; then
    VPC_ID=$(awsl ec2 create-vpc --cidr-block 10.42.0.0/16 \
      --tag-specifications 'ResourceType=vpc,Tags=[{Key=Name,Value=cl-e2e-vpc}]' --query 'Vpc.VpcId')
  fi

  SUBNET_ID=$(awsl ec2 describe-subnets --filters Name=tag:Name,Values=cl-e2e-subnet --query 'Subnets[0].SubnetId')
  if [[ "$SUBNET_ID" == "None" || -z "$SUBNET_ID" ]]; then
    SUBNET_ID=$(awsl ec2 create-subnet --vpc-id "$VPC_ID" --cidr-block 10.42.1.0/24 \
      --availability-zone "${E2E_REGION}a" \
      --tag-specifications 'ResourceType=subnet,Tags=[{Key=Name,Value=cl-e2e-subnet}]' --query 'Subnet.SubnetId')
  fi

  SG_ID=$(awsl ec2 describe-security-groups --filters Name=group-name,Values=cl-e2e-web-sg --query 'SecurityGroups[0].GroupId')
  if [[ "$SG_ID" == "None" || -z "$SG_ID" ]]; then
    SG_ID=$(awsl ec2 create-security-group --group-name cl-e2e-web-sg --description "cloudlens e2e web" \
      --vpc-id "$VPC_ID" --query 'GroupId')
  fi
  log network "$VPC_ID, $SUBNET_ID, $SG_ID"
}

seed_ec2() {
  local name count
  for name in cl-e2e-web-1 cl-e2e-worker-1; do
    count=$(awsl ec2 describe-instances --filters "Name=tag:Name,Values=$name" \
      "Name=instance-state-name,Values=pending,running,stopped" --query 'length(Reservations[].Instances[])')
    if [[ "$count" == "0" ]]; then
      awsl ec2 run-instances --image-id ami-df5de72bdb3b --instance-type t3.micro --count 1 \
        --subnet-id "$SUBNET_ID" --security-group-ids "$SG_ID" \
        --tag-specifications "ResourceType=instance,Tags=[{Key=Name,Value=$name}]" >/dev/null
    fi
  done
  INSTANCE_ID=$(awsl ec2 describe-instances --filters Name=tag:Name,Values=cl-e2e-web-1 \
    --query 'Reservations[0].Instances[0].InstanceId')

  if [[ "$(awsl ec2 describe-images --owners self --filters Name=name,Values=cl-e2e-image --query 'length(Images)')" == "0" ]]; then
    awsl ec2 create-image --instance-id "$INSTANCE_ID" --name cl-e2e-image >/dev/null
  fi
  log ec2 "cl-e2e-web-1, cl-e2e-worker-1, image cl-e2e-image"
}

seed_ebs() {
  local vol
  vol=$(awsl ec2 describe-volumes --filters Name=tag:Name,Values=cl-e2e-data --query 'Volumes[0].VolumeId')
  if [[ "$vol" == "None" || -z "$vol" ]]; then
    vol=$(awsl ec2 create-volume --size 8 --availability-zone "${E2E_REGION}a" \
      --tag-specifications 'ResourceType=volume,Tags=[{Key=Name,Value=cl-e2e-data}]' --query 'VolumeId')
  fi
  if [[ "$(awsl ec2 describe-snapshots --owner-ids self --filters Name=description,Values=cl-e2e-snapshot --query 'length(Snapshots)')" == "0" ]]; then
    awsl ec2 create-snapshot --volume-id "$vol" --description cl-e2e-snapshot >/dev/null
  fi
  log ebs "$vol, snapshot cl-e2e-snapshot"
}

seed_sqs() {
  # Created one second apart, in non-alphabetical order, so sorting by Name and
  # by Created give different results.
  local q created=0
  for q in cl-e2e-orders cl-e2e-billing cl-e2e-zeta-events; do
    if ! awsl sqs get-queue-url --queue-name "$q" >/dev/null 2>&1; then
      [[ $created == 1 ]] && sleep 1.1
      awsl sqs create-queue --queue-name "$q" >/dev/null
      created=1
    fi
  done
  if ! awsl sqs get-queue-url --queue-name cl-e2e-jobs.fifo >/dev/null 2>&1; then
    [[ $created == 1 ]] && sleep 1.1
    awsl sqs create-queue --queue-name cl-e2e-jobs.fifo --attributes FifoQueue=true >/dev/null
  fi
  local url
  url=$(awsl sqs get-queue-url --queue-name cl-e2e-orders --query QueueUrl)
  if [[ "$(awsl sqs get-queue-attributes --queue-url "$url" --attribute-names ApproximateNumberOfMessages \
      --query Attributes.ApproximateNumberOfMessages)" == "0" ]]; then
    awsl sqs send-message --queue-url "$url" --message-body '{"order":1}' >/dev/null
    awsl sqs send-message --queue-url "$url" --message-body '{"order":2}' >/dev/null
  fi
  log sqs "cl-e2e-orders, cl-e2e-billing, cl-e2e-zeta-events, cl-e2e-jobs.fifo"
}

seed_iam() {
  local trust='{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"lambda.amazonaws.com"},"Action":"sts:AssumeRole"}]}'
  awsl iam get-user --user-name cl-e2e-alice >/dev/null 2>&1 || awsl iam create-user --user-name cl-e2e-alice >/dev/null
  awsl iam get-user --user-name cl-e2e-bob >/dev/null 2>&1 || awsl iam create-user --user-name cl-e2e-bob >/dev/null
  awsl iam get-group --group-name cl-e2e-devs >/dev/null 2>&1 || awsl iam create-group --group-name cl-e2e-devs >/dev/null
  awsl iam add-user-to-group --group-name cl-e2e-devs --user-name cl-e2e-alice
  awsl iam attach-group-policy --group-name cl-e2e-devs --policy-arn arn:aws:iam::aws:policy/ReadOnlyAccess
  awsl iam attach-user-policy --user-name cl-e2e-bob --policy-arn arn:aws:iam::aws:policy/AmazonS3ReadOnlyAccess
  if ! awsl iam get-role --role-name cl-e2e-lambda-role >/dev/null 2>&1; then
    awsl iam create-role --role-name cl-e2e-lambda-role --assume-role-policy-document "$trust" >/dev/null
  fi
  awsl iam attach-role-policy --role-name cl-e2e-lambda-role \
    --policy-arn arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole
  log iam "users cl-e2e-alice/bob, group cl-e2e-devs, role cl-e2e-lambda-role"
}

seed_lambda() {
  if ! awsl lambda get-function --function-name cl-e2e-hello >/dev/null 2>&1; then
    local tmp
    tmp=$(mktemp -d)
    printf 'def handler(event, context):\n    return {"ok": True}\n' >"$tmp/index.py"
    (cd "$tmp" && zip -q fn.zip index.py)
    awsl lambda create-function --function-name cl-e2e-hello --runtime python3.9 \
      --handler index.handler --role "arn:aws:iam::000000000000:role/cl-e2e-lambda-role" \
      --zip-file "fileb://$tmp/fn.zip" >/dev/null
    rm -rf "$tmp"
  fi
  log lambda "cl-e2e-hello"
}

echo "Seeding LocalStack at $E2E_ENDPOINT ($E2E_REGION)"
seed_s3
seed_network
seed_ec2
seed_ebs
seed_sqs
seed_iam
seed_lambda
echo "Seed complete."
