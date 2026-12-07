"""Self-healing remediation, invoked by EventBridge when the error-rate alarm fires.

Environment:
  ASG_NAME      Auto Scaling Group to remediate
  SERVICE_NAME  systemd unit to restart on each instance
  ACTIONS       comma-separated subset of: restart, scale_out
  SCALE_STEP    instances to add on scale_out

It only ever touches the one ASG it is configured with. The IAM role adds a second
fence: SSM commands are allowed only on instances tagged with this project.
"""

import json
import os

import boto3

ASG_NAME = os.environ["ASG_NAME"]
SERVICE_NAME = os.environ["SERVICE_NAME"]
ACTIONS = [a.strip() for a in os.environ.get("ACTIONS", "restart").split(",") if a.strip()]
SCALE_STEP = int(os.environ.get("SCALE_STEP", "1"))

autoscaling = boto3.client("autoscaling")
ssm = boto3.client("ssm")


def _group():
    groups = autoscaling.describe_auto_scaling_groups(AutoScalingGroupNames=[ASG_NAME])["AutoScalingGroups"]
    if not groups:
        raise RuntimeError(f"Auto Scaling Group {ASG_NAME} not found")
    return groups[0]


def handler(event, context):
    detail = event.get("detail", {})
    state = detail.get("state", {}).get("value")
    print(json.dumps({"alarm": detail.get("alarmName"), "state": state, "actions": ACTIONS}))

    # The rule only matches ALARM, but never act on anything else.
    if state != "ALARM":
        return {"skipped": f"state is {state}"}

    group = _group()
    in_service = [i["InstanceId"] for i in group["Instances"] if i["LifecycleState"] == "InService"]
    result = {"asg": ASG_NAME, "in_service": in_service}

    # Each action runs on its own: if the restart fails (for example an instance
    # that is InService in the ASG but not yet registered with SSM), the scale-out
    # still happens. Failures are re-raised at the end so they are not silent.
    failures = []

    if "restart" in ACTIONS:
        try:
            if in_service:
                response = ssm.send_command(
                    InstanceIds=in_service[:50],
                    DocumentName="AWS-RunShellScript",
                    Comment=f"self-healing: restart {SERVICE_NAME}",
                    Parameters={"commands": [f"systemctl restart {SERVICE_NAME}"]},
                    # Half the fleet at a time, so a restart does not take every instance down at once.
                    MaxConcurrency="50%",
                    MaxErrors="100%",
                )
                result["restart_command_id"] = response["Command"]["CommandId"]
            else:
                result["restart"] = "no in-service instances"
        except Exception as exc:
            failures.append(f"restart: {exc!r}")
            result["restart_error"] = repr(exc)

    if "scale_out" in ACTIONS:
        try:
            desired = group["DesiredCapacity"]
            target = min(desired + SCALE_STEP, group["MaxSize"])
            if target > desired:
                autoscaling.set_desired_capacity(
                    AutoScalingGroupName=ASG_NAME, DesiredCapacity=target, HonorCooldown=False
                )
                result["scaled_out"] = {"from": desired, "to": target}
            else:
                result["scale_out"] = f"already at max size {group['MaxSize']}"
        except Exception as exc:
            failures.append(f"scale_out: {exc!r}")
            result["scale_out_error"] = repr(exc)

    print(json.dumps(result))
    if failures:
        raise RuntimeError("; ".join(failures))
    return result
