#!/usr/bin/env python3
"""Chaos script: inject faults into the TechStream web servers and generate traffic.

Standard library only. Needs the load balancer address and the chaos token:

    export ALB_DNS_NAME=$(terraform -chdir=terraform output -raw alb_dns_name)
    export CHAOS_TOKEN=<the chaos_token from terraform.tfvars>

    python scripts/chaos.py errors --rate 0.9 --duration 300   # force HTTP 500s
    python scripts/chaos.py cpu --seconds 180                  # spike CPU
    python scripts/chaos.py latency --ms 1500 --duration 300
    python scripts/chaos.py status                             # faults per instance
    python scripts/chaos.py reset                              # clear everything

Why it calls the endpoint many times: faults live on one instance, and the load
balancer picks the instance for each call. The script keeps calling until it has
reached at least --instances instances and no new one has shown up for a while (so instances
added by the scale-out are covered), or gives up after --attempts calls.

Why `errors` and `latency` then send traffic: the error-rate alarm needs requests
to measure. The script sends --rps requests a second to /work for --duration
seconds and prints the share that failed. Use --no-traffic to inject only.
Ctrl-C stops the traffic; the injected faults stay until they expire, the
remediation restarts the service, or you run `reset`.
"""

import argparse
import json
import os
import sys
import time
import urllib.error
import urllib.request


def call(base, path, token, method="GET", timeout=10):
    """One request. Returns (status, parsed JSON or None); status 0 means no response."""
    req = urllib.request.Request(base + path, method=method, data=b"" if method == "POST" else None)
    if token:
        req.add_header("X-Chaos-Token", token)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            status, body = resp.status, resp.read()
    except urllib.error.HTTPError as err:
        status, body = err.code, err.read()
    except (urllib.error.URLError, TimeoutError, OSError):
        return 0, None
    try:
        return status, json.loads(body)
    except ValueError:
        return status, None


SETTLE_CALLS = 15


def reach_every_instance(base, token, path, method, expected, attempts):
    """Call `path` until every instance has answered. Returns {host: body}.

    `expected` is a floor, not a ceiling: after reaching it the script keeps going
    until SETTLE_CALLS calls in a row show no new host, so instances added by the
    remediation's scale-out are not missed.
    """
    seen = {}
    quiet = 0
    for _ in range(attempts):
        status, body = call(base, path, token, method)
        if status == 403:
            sys.exit("403 from the server: the chaos token is wrong.")
        if status == 200 and body and "host" in body:
            new = body["host"] not in seen
            seen[body["host"]] = body
            quiet = 0 if new else quiet + 1
            if len(seen) >= expected and quiet >= SETTLE_CALLS:
                break
        else:
            quiet += 1
        time.sleep(0.1)
    return seen


def inject(args, path):
    seen = reach_every_instance(args.base, args.token, path, "POST", args.instances, args.attempts)
    for host, body in sorted(seen.items()):
        print(f"  {host}: {json.dumps({k: v for k, v in body.items() if k != 'host'})}")
    if len(seen) < args.instances:
        print(f"WARNING: reached {len(seen)} of {args.instances} instances in {args.attempts} calls. "
              "Raise --attempts, or pass --instances if the group is smaller.")
    if not seen:
        sys.exit("No instance answered. Is the ALB address right and the stack healthy?")


def send_traffic(args):
    print(f"Sending ~{args.rps} requests/s to /work for {args.duration}s (Ctrl-C to stop)...")
    total = failed = 0
    start = last_report = time.time()
    interval = 1.0 / args.rps
    try:
        while time.time() - start < args.duration:
            tick = time.time()
            status, _ = call(args.base, "/work", None)
            total += 1
            failed += status == 0 or status >= 500
            if time.time() - last_report >= 10:
                print(f"  {int(time.time() - start):>4}s  {total} sent, {failed} failed ({100 * failed / total:.0f}%)")
                last_report = time.time()
            time.sleep(max(0.0, interval - (time.time() - tick)))
    except KeyboardInterrupt:
        print("\nStopped.")
    if total:
        print(f"Done: {total} requests, {failed} failed ({100 * failed / total:.1f}%).")


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--alb", default=os.environ.get("ALB_DNS_NAME"), help="load balancer DNS name (env ALB_DNS_NAME)")
    parser.add_argument("--token", default=os.environ.get("CHAOS_TOKEN"), help="chaos token (env CHAOS_TOKEN)")
    parser.add_argument("--instances", type=int, default=2, help="minimum number of instances to reach (default 2); it keeps going until no new instance shows up")
    parser.add_argument("--attempts", type=int, default=60, help="max calls spent reaching every instance (default 60)")
    sub = parser.add_subparsers(dest="cmd", required=True)

    def traffic_options(p):
        p.add_argument("--duration", type=int, default=300, help="seconds the fault lasts, and traffic is sent (default 300)")
        p.add_argument("--rps", type=float, default=5, help="requests per second of traffic (default 5)")
        p.add_argument("--no-traffic", action="store_true", help="inject the fault but send no traffic")

    errors = sub.add_parser("errors", help="answer a fraction of requests with HTTP 500")
    errors.add_argument("--rate", type=float, default=0.9, help="fraction of requests to fail, 0-1 (default 0.9)")
    traffic_options(errors)

    latency = sub.add_parser("latency", help="delay every request")
    latency.add_argument("--ms", type=int, default=1500, help="delay in milliseconds (default 1500)")
    traffic_options(latency)

    cpu = sub.add_parser("cpu", help="burn CPU")
    cpu.add_argument("--seconds", type=int, default=180, help="how long to burn (default 180)")
    cpu.add_argument("--workers", type=int, default=2, help="busy processes per instance (default 2)")

    sub.add_parser("status", help="show the faults on each instance")
    sub.add_parser("reset", help="clear every fault on every instance")

    args = parser.parse_args()
    if not args.alb:
        parser.error("set --alb or ALB_DNS_NAME")
    if not args.token:
        parser.error("set --token or CHAOS_TOKEN")
    args.base = args.alb if args.alb.startswith("http") else f"http://{args.alb}"
    args.base = args.base.rstrip("/")

    if args.cmd == "errors":
        print(f"Forcing HTTP 500 on {args.rate:.0%} of requests for {args.duration}s:")
        inject(args, f"/chaos/errors?rate={args.rate}&duration={args.duration}")
        if not args.no_traffic:
            send_traffic(args)
    elif args.cmd == "latency":
        print(f"Adding {args.ms} ms to every request for {args.duration}s:")
        inject(args, f"/chaos/latency?ms={args.ms}&duration={args.duration}")
        if not args.no_traffic:
            send_traffic(args)
    elif args.cmd == "cpu":
        print(f"Burning CPU on each instance for {args.seconds}s:")
        inject(args, f"/chaos/cpu?seconds={args.seconds}&workers={args.workers}")
        print("Watch CPUUtilization on the dashboard (one-minute metrics).")
    elif args.cmd == "status":
        seen = reach_every_instance(args.base, args.token, "/chaos/status", "GET", args.instances, args.attempts)
        for host, body in sorted(seen.items()):
            print(f"  {json.dumps(body)}")
    elif args.cmd == "reset":
        print("Clearing faults:")
        inject(args, "/chaos/reset")


if __name__ == "__main__":
    main()
