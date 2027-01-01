# Monitoring and Observability

| Question | Where to look |
| --- | --- |
| Did the last deployment work? | The GitHub Actions tab |
| Is the app healthy now? | `/health`, or the `kora-api-health` alarm in CloudWatch |
| Why did it fail? | The `/kora/api` log group in CloudWatch |
| How much memory is it using? How long has it been up? | `/metrics` |

## Logs

The container sends its output to **CloudWatch Logs** using Docker's `awslogs` driver.

- **Log group:** `/kora/api` in `eu-north-1`
- **Streams:** one per release, named after the Git commit ID
- **Retention:** 14 days

Each deployment removes the old container and its local logs, so keeping them in CloudWatch means a failed release can still be investigated afterwards.

Follow the logs live from AWS CloudShell:

```bash
aws logs tail /kora/api --follow --region eu-north-1
```

Or on the server:

```bash
sudo docker logs --tail 50 kora-api
```

## Health checks

**During a deployment**, the deploy script tries `/health` up to 10 times. If it never succeeds, the previous version is restored and the workflow fails.

**At all other times**, a systemd timer on the server checks `/health` every minute and sends the result to CloudWatch as the metric `Kora / Healthy`: `1` for healthy, `0` for unhealthy. The files are in [`monitoring/`](monitoring/).

## Alarm

The CloudWatch alarm `kora-api-health` sends an email through SNS when the app has been unhealthy for **3 minutes in a row**, and another when it recovers. Waiting for 3 minutes avoids false alarms during the short restart in each deployment.

**Missing data counts as unhealthy.** If the whole server goes down, it cannot report a `0`, so silence has to trigger the alarm too.

### Testing the alarm

I stopped the container with `sudo docker stop kora-api` and received the alarm email. After I started it again with `sudo docker start kora-api`, I received the recovery email.

![Alarm email](docs/images/alarm-email.png)

### Why the check runs on the server

I first tried an external Route 53 health check. Route 53 publishes its metrics only in `us-east-1`, and my AWS organization's policy blocked me from creating the notification topic there. The server-based check works entirely in `eu-north-1`.

The trade-off is that it cannot detect a problem between users and the server, such as a wrong firewall rule. An external uptime check would cover that.

## How to spot a problem

### A failed deployment

1. The workflow run is red in the GitHub Actions tab.
2. The last step of the `deploy` job shows `Health check failed`, the container's logs, and `Rolled back to ...` if the previous version was restored.
3. On the server, `sudo docker ps` shows which commit is live.

### A crash

1. Docker restarts the container automatically after a crash.
2. If the app stays down, the alarm email arrives after about 3 minutes.
3. The stream for that release in `/kora/api` shows the error. Repeated `Server running on port 3000` lines in one stream mean the app keeps restarting.

A crash that Docker fixes within a minute or two may not trigger the alarm, but it will show in the logs.

### Rising error rates

This is the main gap. The app does not log individual requests, and the brief says not to change its logic, so there is no true error rate to measure. The signals available today are:

- failed checks in the `Kora / Healthy` metric
- error messages and repeated restarts in the logs
- rising `memory_mb`, or an `uptime_seconds` that keeps resetting, in `/metrics`

The next step would be a reverse proxy such as Nginx in front of the app. Its access logs would record the status code of every request, and CloudWatch could count the 5xx responses and raise an alarm, without any change to the app.
