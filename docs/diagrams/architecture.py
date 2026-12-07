"""TechStream architecture diagram, drawn with the official AWS icons.

Renders docs/diagrams/architecture.png. Needs Graphviz (`dot` on PATH) and the
`diagrams` package. From the repo root:

    pip install diagrams
    python docs/diagrams/architecture.py

Every node is a resource the Terraform builds; keep it in step with the modules.
"""

from pathlib import Path

from diagrams import Cluster, Diagram, Edge
from diagrams.aws.compute import EC2, AutoScaling, Lambda
from diagrams.aws.integration import Eventbridge
from diagrams.aws.management import Cloudwatch, CloudwatchAlarm, CloudwatchLogs, SystemsManager
from diagrams.aws.ml import Sagemaker
from diagrams.aws.network import ALB, InternetGateway
from diagrams.aws.security import IAM
from diagrams.onprem.client import User

OUT = Path(__file__).with_name("architecture")

graph_attr = {
    "fontsize": "22",
    "fontname": "Helvetica",
    "pad": "0.6",
    "nodesep": "0.7",
    "ranksep": "1.0",
    "splines": "spline",
    "labelloc": "t",
}
cluster_attr = {"fontsize": "14", "fontname": "Helvetica-Bold", "margin": "18"}
node_attr = {"fontsize": "12", "fontname": "Helvetica"}

VPC = {**cluster_attr, "bgcolor": "#EEF5FB", "pencolor": "#147EBA"}
SUBNET = {**cluster_attr, "bgcolor": "#F7FBFE", "pencolor": "#7AA7C7", "style": "dashed"}
MONITOR = {**cluster_attr, "bgcolor": "#FFF6E9", "pencolor": "#ED7100"}
HEAL = {**cluster_attr, "bgcolor": "#FDEEF3", "pencolor": "#C7255C"}

data = Edge(color="#147EBA")
telemetry = Edge(color="#ED7100", style="dotted")
heal = Edge(color="#C7255C")

with Diagram(
    "TechStream: self-healing monitoring stack",
    filename=str(OUT),
    outformat="png",
    show=False,
    direction="LR",
    graph_attr=graph_attr,
    node_attr=node_attr,
):
    user = User("Browser / chaos script\n(allowed_ingress_cidrs only)")

    with Cluster("VPC 10.50.0.0/16 (2 AZs, no NAT)", graph_attr=VPC):
        igw = InternetGateway("Internet gateway")
        alb = ALB("Application Load Balancer\nHTTP :80, /health check")

        with Cluster("Public subnets (one per AZ)", graph_attr=SUBNET):
            with Cluster("Auto Scaling Group  min 2 / max 4", graph_attr=SUBNET):
                web = [
                    EC2("web server\ntechstream-app :8080"),
                    EC2("web server\ntechstream-app :8080"),
                ]
        asg = AutoScaling("ASG group metrics")

    role = IAM("Instance role\nCloudWatchAgent + SSM")

    with Cluster("Golden Signals sources (CloudWatch)", graph_attr=MONITOR):
        alb_metrics = Cloudwatch("AWS/ApplicationELB\nlatency, traffic, 5xx")
        agent_metrics = Cloudwatch("CWAgent\nmemory, disk\n+ EC2 CPU")
        logs = CloudwatchLogs("Log group /<name>/app\nJSON request log")

    with Cluster("Detect, remediate, analyse", graph_attr=HEAL):
        dashboard = Cloudwatch("Golden Signals\ndashboard")
        alarm = CloudwatchAlarm("Alarm\nerror rate > 5%")
        rule = Eventbridge("EventBridge rule")
        fix = Lambda("Remediation\nrestart / scale out")
        ssm = SystemsManager("SSM Run Command")
        guru = Sagemaker("DevOps Guru\ninsight export")

    user >> data >> igw >> data >> alb
    for node in web:
        alb >> data >> node
        node >> telemetry >> agent_metrics
        node >> telemetry >> logs
        role - Edge(color="#9D9D9D", style="dotted") - node
    alb >> telemetry >> alb_metrics
    asg >> telemetry >> alb_metrics

    alb_metrics >> heal >> dashboard
    agent_metrics >> heal >> dashboard
    alb_metrics >> heal >> alarm >> heal >> rule >> heal >> fix
    fix >> heal >> asg
    fix >> heal >> ssm >> heal >> web[0]
    alb_metrics >> heal >> guru
