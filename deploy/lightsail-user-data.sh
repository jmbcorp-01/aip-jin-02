#!/bin/bash
# Lightsail 첫 부팅 스크립트: Docker 설치, 배포 폴더 준비. 코드·웹 파일은 GitHub Actions(deploy.yml)가 올린다.
set -euxo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y docker.io docker-compose-v2 rsync
systemctl enable --now docker
usermod -aG docker ubuntu
mkdir -p /opt/noddot && chown ubuntu:ubuntu /opt/noddot
# 2GB 메모리라 Docker 빌드 여유용 스왑 2GB
if [ ! -f /swapfile ]; then
  fallocate -l 2G /swapfile && chmod 600 /swapfile && mkswap /swapfile && swapon /swapfile
  echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi
