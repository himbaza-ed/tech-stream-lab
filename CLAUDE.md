# tech-stream-lab

The "Self-Healing" system. TechStream wants to cut Mean Time To Resolution with a system
that detects anomalies and fixes them before an engineer is woken.

Brief: <https://github.com/AmaliTech-Training-Academy/DevOps-Labs/blob/main/AI%20for%20devops/TechStream.md>

## State of this repo

**Built (foundation, on branch `foundation-vpc-webapp`; `fmt` and `validate` pass, never planned or applied):**

- Root wiring: `providers.tf`, `variables.tf`, `versions.tf`, `main.tf`, `outputs.tf`,
  `terraform.tfvars.example`.
- `modules/vpc/` — VPC, two **public** subnets, internet gateway, public route table, default
  security group stripped of rules. **No NAT gateway and no private subnets**, deliberately
  (cost); instances sit in public subnets and security groups keep them closed.
- `modules/webapp/` — the app to monitor: ASG (min 2, desired 2, max 4) behind an internet-facing
  ALB, Amazon Linux 2023, CloudWatch agent (memory + disk, aggregated by `AutoScalingGroupName`),
  app log shipped to a log group. The buggy server is `modules/webapp/files/app.py` (stdlib
  Python, systemd unit `techstream-app`). Outputs: `alb_dns_name`, `asg_name`,
  `log_group_name`, plus `alb_arn_suffix`, `target_group_arn_suffix`, `service_name` for the
  alarms and remediation.

**Facts later work must respect:**

- **Tags on ASG instances:** `default_tags` do not reach instances the ASG launches. The root
  passes `Project`/`CostCenter` into each module's `tags`, and `webapp` applies them to the launch
  template and ASG tags. Remediation code must scope by these tags.
- **Fault injection:** `app.py` has `POST /chaos/errors|latency|cpu|reset` and
  `GET /chaos/status`, gated by the `X-Chaos-Token` header (root variable `chaos_token`). State is
  **per instance, in memory**, so the chaos script must hit the ALB repeatedly to cover every
  instance; restarting `techstream-app` clears it. `/health` is exempt from injection, on
  purpose: chaos should surface as 5xx for the alarm, not as the ALB replacing instances.
- **`desired_capacity` is `ignore_changes`**, because scaling out is the remediation. No
  target-tracking policy exists, deliberately. Nothing scales back in.
- `allowed_ingress_cidrs` and `chaos_token` have **no defaults**; the example file holds
  `CHANGE-ME` placeholders that fail validation until replaced.
- The ALB is HTTP only (no domain or certificate).
- **Untested on real instances:** user data, the agent config and the systemd unit have only been
  validated by `terraform validate`. `app.py` has been run locally (Python 3.12 on Windows) and
  every endpoint exercised: auth, 500 injection, latency, CPU burn, reset, expiry. The first
  apply is the real test of the rest.
- `.terraform.lock.hcl` is not committed, matching finCorp-lab.

**Not built yet:**

- **Golden Signals dashboard** — latency, traffic, errors, saturation — in CloudWatch
  (metrics sources are listed in `modules/webapp/README.md`)
- A **chaos script** that drives the `/chaos/*` endpoints (CPU spike or forced HTTP 500s)
- A **CloudWatch alarm** firing when error rate exceeds 5%
- An **EventBridge rule** connected to that alarm
- A **Lambda function or SSM Run Command** that restarts the service or scales the ASG out
- **Amazon DevOps Guru** enabled on the stack, with an exported insight showing the anomaly
  correlation after the chaos script runs a second time

## The three labs

This repo is one of three AmaliTech DevOps labs, all owned by `himbaza-ed`, all Terraform with modules:

| Repo | Lab |
|---|---|
| `finCorp-lab` | Immutable artifact pipeline + cross-region DR |
| `tech-stream-lab` | Self-healing monitoring and remediation |
| `the-Cost-Detective-audit-lab` | FinOps audit and cost controls |

The briefs are public and are the **source of truth**:
<https://github.com/AmaliTech-Training-Academy/DevOps-Labs>

**Read this repo's brief before building anything.** Do not build from a paraphrase or a
summary in a prompt. A previous orchestration run built three modules from a prompt-author's
description instead of the brief, and missed requirements the brief states explicitly.

## AWS

- The account is a **shared sandbox that also holds other people's services.**
- Every resource carries `Project` and `CostCenter` tags via `default_tags` in the root `providers.tf`.
- Anything destructive must be **scoped by tag**. Never delete, stop, or modify resources
  broadly, and never act on untagged resources or resources tagged for another project.
- Never run `terraform plan`, `terraform apply`, or any AWS API call without explicit
  approval from the repo owner in the current conversation.

## Terraform conventions

- Modules live under `modules/<name>/`, each self-contained:
  `main.tf`, `variables.tf`, `outputs.tf`, `versions.tf`, `README.md`.
- The `terraform {}` block goes in `versions.tf`, never in `main.tf`.
- `required_version >= 1.5`, AWS provider `~> 5.0`.
- The repo root holds only `providers.tf`, `variables.tf`, `versions.tf`, `outputs.tf` and module calls
  (in `main.tf`).
- `*.tfvars` is gitignored; `terraform.tfvars.example` is committed and documents the inputs.
- Prefer hardcoding a security-critical setting over exposing it as a variable someone can
  set wrong (for example `storage_encrypted`, `publicly_accessible`, ECR tag immutability).
- `.gitattributes` enforces LF endings. Do not commit line-ending-only changes.

## Working in parallel

When work is split across multiple agents (Orca orchestration):

- **Each worker owns exactly one directory.** It must not touch root `.tf` files, the README,
  or another worker's module. This is what lets the branches merge without conflicts.
- **Never run `terraform init` in parallel.** `TF_PLUGIN_CACHE_DIR` is shared and is not
  concurrency-safe. Run `fmt` and `validate` serially, after merging.
- Deterministic checks (`terraform fmt -check`, `terraform validate`) belong in CI, not in a
  scheduled agent run. They need no judgment and an agent only adds non-determinism.

## Commits

- Commit as the repo owner only.
- **No `Co-Authored-By` trailer, no "Generated with Claude Code" line, no AI attribution anywhere** —
  not in commit messages, PR descriptions, or file headers.
