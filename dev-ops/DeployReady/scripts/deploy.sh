#!/bin/bash
set -euo pipefail
export HOME=/root

IMAGE="$1"
NAME=kora-api

# Replace the running container with the given image
start() {
  docker rm -f "$NAME" >/dev/null 2>&1 || true
  docker run -d --name "$NAME" --restart unless-stopped \
      -e PORT=3000 -p "80:3000" \
      --log-driver awslogs \
      --log-opt awslogs-region=eu-north-1 \
      --log-opt awslogs-group=/kora/api \
      --log-opt awslogs-stream="${1##*:}" \
      "$1"
      }

# Try /health up to 10 times
healthy() {
  for i in {1..10}; do
    curl -fsS --max-time 5 http://localhost/health && return 0
    sleep 3
  done
  return 1
}

# Remember the current image
PREVIOUS=$(docker inspect --format '{{.Config.Image}}' "$NAME" 2>/dev/null || true)

aws ecr get-login-password --region eu-north-1 | docker login --username AWS --password-stdin "${IMAGE%%/*}"
docker pull "$IMAGE"

if start "$IMAGE" && healthy; then
  echo "Deployed $IMAGE"
  exit 0
fi

echo "Health check failed"
docker logs --tail 50 "$NAME" || true
if [ -n "$PREVIOUS" ]; then
  start "$PREVIOUS"
  healthy && echo "Rolled back to $PREVIOUS"
fi
exit 1