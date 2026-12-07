#!/usr/bin/env python3
"""Export Amazon DevOps Guru insights, with their anomalies and correlated events, to JSON.

This is the brief's "export the DevOps Guru insight showing the anomaly correlation".
Run it after the second chaos run, once DevOps Guru has had time to report (an
insight can take from several minutes to an hour after the anomaly starts).

    pip install boto3
    python scripts/export_devops_guru_insights.py --region us-east-1 \\
        --output docs/devops-guru-insight.json

Read-only: it only calls List/Describe APIs. It uses your normal AWS credentials.
"""

import argparse
import json
from datetime import datetime, timedelta, timezone

import boto3


def paged(fn, key, **kwargs):
    """Collect every item from a NextToken-paginated Describe/List call."""
    items, token = [], None
    while True:
        response = fn(**kwargs, **({"NextToken": token} if token else {}))
        items.extend(response.get(key, []))
        token = response.get("NextToken")
        if not token:
            return items


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--region", required=True, help="region the stack is deployed in")
    parser.add_argument("--hours", type=int, default=24, help="look back this many hours (default 24)")
    parser.add_argument("--output", default="devops-guru-insight.json", help="file to write")
    args = parser.parse_args()

    guru = boto3.client("devops-guru", region_name=args.region)
    now = datetime.now(timezone.utc)
    window = {"FromTime": now - timedelta(hours=args.hours), "ToTime": now}

    # "Any" covers ongoing and closed insights that started in the window.
    summaries = paged(
        guru.list_insights, "ReactiveInsights",
        StatusFilter={"Any": {"Type": "REACTIVE", "StartTimeRange": window}},
    )
    if not summaries:
        print("No insights in that window yet. DevOps Guru can lag the anomaly; try again later.")

    insights = []
    for summary in summaries:
        insight_id = summary["Id"]
        detail = guru.describe_insight(Id=insight_id)["ReactiveInsight"]
        insights.append({
            "insight": detail,
            "anomalies": paged(guru.list_anomalies_for_insight, "ReactiveAnomalies", InsightId=insight_id),
            # Events DevOps Guru correlated with the anomaly: deployments, config changes, etc.
            "events": paged(guru.list_events, "Events", Filters={"InsightId": insight_id}),
            "recommendations": paged(guru.list_recommendations, "Recommendations", InsightId=insight_id),
        })

    with open(args.output, "w", encoding="utf-8") as fh:
        json.dump({"exported_at": now.isoformat(), "region": args.region, "insights": insights},
                  fh, indent=2, default=str)
    print(f"Wrote {len(insights)} insight(s) to {args.output}")


if __name__ == "__main__":
    main()
