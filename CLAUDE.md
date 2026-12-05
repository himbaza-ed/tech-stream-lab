# tech-stream-lab

The "Self-Healing" system. TechStream wants to cut Mean Time To Resolution with a system
that detects anomalies and fixes them before an engineer is woken.

Brief: <https://github.com/AmaliTech-Training-Academy/DevOps-Labs/blob/main/AI%20for%20devops/TechStream.md>

## State of this repo

**Built:** the root Terraform skeleton only — `providers.tf`, `variables.tf`, `versions.tf`,
`terraform.tfvars.example`, and an empty `modules/` directory. No resources exist.

**Not built yet — everything the brief asks for:**

- An application to monitor (the brief suggests a deliberately buggy web server)
- **Golden Signals monitoring** — latency, traffic, errors, saturation — dashboarded in
  CloudWatch or Prometheus/Grafana
- A **chaos script** that spikes CPU or forces HTTP 500s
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
- The repo root holds only `providers.tf`, `variables.tf`, `versions.tf` and module calls.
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
