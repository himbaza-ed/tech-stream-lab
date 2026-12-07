# devopsguru

Turns on Amazon DevOps Guru for the stack, by tag.

DevOps Guru analyses a "resource collection". This module defines it as **every resource tagged
`DevOps-Guru-<project>` = `<project>`**. The root module builds that tag with
`module.devopsguru.boundary_tag` and merges it into the `tags` it passes to every other module,
so the ALB, ASG, instances and remediation Lambda are inside the boundary, and nothing else in
the shared account is.

DevOps Guru only accepts tag keys beginning with `DevOps-Guru-`, hence the prefix.

| Input | Description |
|---|---|
| `name` | Project name: forms the tag key and value |

| Output | Description |
|---|---|
| `boundary_tag` | The `{ key = value }` tag the root merges into every module's tags |

## Notes

- **Cost:** DevOps Guru bills per analysed resource-hour. Destroy the stack when the drill is done.
- **It needs time.** After it is enabled it must learn the stack's normal behaviour before it can
  call something anomalous, and insights can lag an anomaly. Run the chaos script once, let it
  settle, enable and wait, then run it again. See `docs/chaos-drill-runbook.md`.
- **Shared account:** this resource manages DevOps Guru's tag-based resource collection for the
  account and region. If another team already uses DevOps Guru here, check before applying that
  you will not overwrite their collection.
