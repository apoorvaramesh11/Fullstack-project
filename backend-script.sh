#!/bin/bash
set -e

LOG_FILE="/var/log/backend-setup.log"
exec > >(tee -a "$LOG_FILE") 2>&1

echo "🚀 Starting Backend Setup... [$(date)]"

# Wait for ALL apt locks to be released
wait_for_apt() {
  echo "[$(date)] Checking apt locks..."
  while fuser /var/lib/dpkg/lock-frontend >/dev/null 2>&1 || \
        fuser /var/lib/dpkg/lock >/dev/null 2>&1 || \
        fuser /var/lib/apt/lists/lock >/dev/null 2>&1 || \
        fuser /var/cache/apt/archives/lock >/dev/null 2>&1; do
    echo "[$(date)] Waiting for apt lock to release..."
    sleep 5
  done
  echo "[$(date)] Apt lock released. Proceeding..."
}

wait_for_apt
echo "[$(date)] Updating package list..."
apt-get update -y

wait_for_apt
echo "[$(date)] Installing dependencies..."
apt-get install -y ca-certificates curl gnupg lsb-release unzip

# Install AWS SSM Agent
echo "[$(date)] Installing AWS SSM Agent..."
curl -fsSL "https://s3.ap-southeast-1.amazonaws.com/amazon-ssm-ap-southeast-1/latest/debian_amd64/amazon-ssm-agent.deb" -o amazon-ssm-agent.deb
dpkg -i amazon-ssm-agent.deb
systemctl enable amazon-ssm-agent
systemctl start amazon-ssm-agent
echo "[$(date)] SSM Agent status: $(systemctl is-active amazon-ssm-agent)"
rm -f amazon-ssm-agent.deb

wait_for_apt
echo "[$(date)] Adding Docker GPG key..."
install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/debian/gpg | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
chmod a+r /etc/apt/keyrings/docker.gpg

echo "[$(date)] Adding Docker repository..."
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/debian $(lsb_release -cs) stable" | tee /etc/apt/sources.list.d/docker.list > /dev/null

wait_for_apt
echo "[$(date)] Installing Docker..."
apt-get update -y
apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin

echo "[$(date)] Starting Docker service..."
systemctl start docker
systemctl enable docker
sleep 20

echo "[$(date)] Docker version: $(docker --version)"
echo "[$(date)] Docker status: $(systemctl is-active docker)"

# Install AWS CLI
echo "[$(date)] Installing AWS CLI..."
curl "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o "awscliv2.zip"
unzip -q awscliv2.zip
./aws/install
rm -rf awscliv2.zip aws/
echo "[$(date)] AWS CLI version: $(aws --version)"

# Fetch .env from AWS Secrets Manager
echo "[$(date)] Fetching .env from Secrets Manager..."
aws secretsmanager get-secret-value \
  --secret-id vf-backend-env \
  --region ap-southeast-1 \
  --query SecretString \
  --output text > /root/.env
echo "[$(date)] ✅ .env fetched from Secrets Manager"

# Login to ECR
echo "[$(date)] Logging into ECR..."
aws ecr get-login-password --region ap-southeast-1 | docker login --username AWS --password-stdin 634512763740.dkr.ecr.ap-southeast-1.amazonaws.com

# Pull backend image
echo "[$(date)] Pulling backend image from ECR..."
docker pull 634512763740.dkr.ecr.ap-southeast-1.amazonaws.com/vf-backend:latest

# Remove old container
echo "[$(date)] Removing old container if exists..."
docker rm -f vf-backend || true

# Run container
echo "[$(date)] Starting backend container..."
docker run -d \
  --name vf-backend \
  --restart always \
  -p 5000:5000 \
  --env-file /root/.env \
  634512763740.dkr.ecr.ap-southeast-1.amazonaws.com/vf-backend:latest

echo "[$(date)] Running containers:"
docker ps

echo "✅ Backend Started Successfully [$(date)]"

