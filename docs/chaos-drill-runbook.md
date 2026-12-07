# Chaos drill runbook

Proves the loop end to end: fault, alarm, automatic fix, then DevOps Guru's view of it.
Run it after `terraform apply` (from `terraform/`). All commands run from the repo root.

## 0. Setup

```sh
export ALB_DNS_NAME=$(terraform -chdir=terraform output -raw alb_dns_name)
export CHAOS_TOKEN=<chaos_token from terraform.tfvars>
curl http://$ALB_DNS_NAME/health          # expect {"status": "ok"} once the ASG instances are healthy
```

Open the `dashboard_url` output. Give the instances a few minutes after the apply: they install
the CloudWatch agent on first boot.

## 1. First chaos run: watch it heal

```sh
python scripts/chaos.py errors --rate 0.9 --duration 600
```

This sets 90% HTTP 500s on both instances, then sends 5 requests a second.

What you should see, roughly in this order:

1. **Errors** panel: error rate jumps above the 5% line.
2. After two consecutive minutes, the alarm `<project>-error-rate` goes to `ALARM`.
3. EventBridge invokes `<project>-remediate`. Its log group `/aws/lambda/<project>-remediate`
   shows the restart command ID and the scale-out (`from 2 to 3`).
4. `techstream-app` restarts on each instance, which clears the in-memory faults: the error rate
   falls and the alarm returns to `OK`. The **Scale** panel shows desired capacity at 3.

Capture the dashboard and the Lambda log for the submission.

If the error rate does not fall, check `python scripts/chaos.py status`: faults on an instance
that was *added* by the scale-out do not exist, so only the old ones matter. If they persist, the
restart did not run: look at the Lambda log and the SSM Run Command history.

## 2. Reset between runs

```sh
python scripts/chaos.py reset
```

The ASG stays at the scaled-out size. Put it back with the console, or (this is an AWS call, so
run it deliberately): `aws autoscaling set-desired-capacity --auto-scaling-group-name <asg_name> --desired-capacity 2`.

Other faults to try: `python scripts/chaos.py cpu --seconds 180` (watch CPU saturation) and
`python scripts/chaos.py latency --ms 1500` (watch p99 latency).

## 3. Second chaos run: DevOps Guru

DevOps Guru was enabled by the apply. Let it observe normal behaviour for a while first (the
run in step 1 is *not* normal, so leave a quiet period after it, and allow up to a couple of
hours after enabling). Then:

```sh
python scripts/chaos.py errors --rate 0.9 --duration 600
```

## 4. Export the insight

Insights can appear well after the anomaly. When one shows in the DevOps Guru console:

```sh
pip install boto3
python scripts/export_devops_guru_insights.py --region <region> --output docs/devops-guru-insight.json
```

The JSON holds each insight with its anomalies, the events DevOps Guru correlated with them, and
its recommendations. That file is the brief's "insight showing the anomaly correlation".

## 5. Tear down

```sh
terraform -chdir=terraform destroy
```
