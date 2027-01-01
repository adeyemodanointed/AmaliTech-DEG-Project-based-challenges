#!/bin/bash
if curl -fsS --max-time 5 http://localhost/health >/dev/null; then VALUE=1; else VALUE=0; fi
aws cloudwatch put-metric-data --region eu-north-1 --namespace Kora --metric-name Healthy --value "$VALUE"
