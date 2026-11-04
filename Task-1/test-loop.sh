#!/usr/bin/env bash
# Continuous loop to verify timestamp changes and zero-downtime
URL=${1:-"http://localhost:8080"}

echo "Monitoring $URL every second... Press Ctrl+C to stop."
count=1
while true; do
  time_now=$(date +"%H:%M:%S")
  response=$(curl -s --connect-timeout 2 "$URL")
  if [ $? -eq 0 ] && [ -n "$response" ]; then
    echo "[$time_now] [#$count] Success: $response"
  else
    echo "[$time_now] [#$count] Failed to connect"
  fi
  count=$((count + 1))
  sleep 1
done

