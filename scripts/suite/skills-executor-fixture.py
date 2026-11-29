#!/usr/bin/env python3
"""docker, as skills-executor.test.sh needs it: Compose up, ps and logs, and the executor probe run
in the HiveSkills container. The probe reads each credential as HiveSkills's reader does and gets
the answers Magnus 4.0.0 gives (services/control-api/src/routes/hiveskills.ts): authorize() first
(503 HIVESKILLS_UNCONFIGURED, 401, 403 for a missing link or grant), then the target (403 outside
the grant), then the job (404 never admitted); GET targets/TARGET names the registry. A suite
Magnus reads its own environment files (FIXTURE/magnus-config: on another host); an external one, FIXTURE/external-grants.json and
FIXTURE/external-links.json. Flags in FIXTURE: magnus-down (502 without a Magnus error),
magnus-unconfigured, magnus-refuses, jobs-down (the jobs route alone answers 500), crash-in-probe, logs-fail, foreign-owner (a host path the
container user does not own), hiveskills-targets (HiveSkills's enabled targets), hiveskills-log."""
import hashlib
import json
import os
import stat
import sys

FIXTURE = os.environ["FIXTURE"]
CLIENT = "hiveskills-magnus-executor"


def flag(name):
    return os.path.exists(os.path.join(FIXTURE, name))


def read(name, default=""):
    path = os.path.join(FIXTURE, name)
    return open(path, encoding="utf-8").read() if os.path.exists(path) else default


def value(path, key):
    found = None
    with open(path, encoding="utf-8") as lines:
        for line in lines:
            if line.startswith(key + "="):
                found = line[len(key) + 1:].rstrip("\n")
                if len(found) >= 2 and found[0] == found[-1] == "'":
                    found = found[1:-1]
    return found


def answer(status, code=None, message=None, **extra):
    return {"status": status, "code": code, "message": message, **extra}


args = sys.argv[1:]
if args[0] == "inspect":
    print("healthy")
    sys.exit(0)
if args[0] != "compose":
    sys.exit(9)
compose = args[2]
config = os.path.join(os.path.dirname(compose), "config")
rest = args[3:]
if rest[0] == "up":
    with open(os.path.join(FIXTURE, "recreated"), "a", encoding="utf-8") as recreated:
        recreated.write(rest[-1] + "\n")
    sys.exit(0)
if rest[0] == "ps":
    print("container-" + rest[-1])
    sys.exit(0)
if rest[0] == "logs":
    if flag("logs-fail"):
        sys.exit(1)
    sys.stdout.write(read("hiveskills-log"))
    sys.exit(0)
if rest[0] != "exec" or rest[1:4] != ["-T", "hiveskills", "node"]:
    sys.exit(9)
if flag("crash-in-probe"):
    sys.exit(1)
probe = json.load(sys.stdin)


def secret(container_path, minimum):
    """HiveSkills's readProtectedSecret, with the container user as the file's owner."""
    if not container_path.startswith("/config/"):
        raise ValueError("not a regular owner-only file of the HiveSkills user")
    host = os.path.join(config, "hiveskills", container_path[len("/config/"):])
    try:
        info = os.lstat(host)
    except OSError:
        raise ValueError("not a regular owner-only file of the HiveSkills user")
    owner = info.st_uid + 1 if read("foreign-owner").strip() == host else info.st_uid
    if not stat.S_ISREG(info.st_mode) or info.st_mode & 0o077 or owner != os.getuid():
        raise ValueError("not a regular owner-only file of the HiveSkills user")
    text = open(host, encoding="utf-8").read().strip()
    if len(text) < minimum or "\n" in text or "\r" in text:
        raise ValueError("not one credential line")
    return text


# A suite Magnus on its own host keeps its files there (FIXTURE/magnus-config names them).
magnus_config = read("magnus-config").strip() or config
suite = os.path.exists(os.path.join(magnus_config, "magnus.env"))
if suite:
    grants = json.loads(value(os.path.join(magnus_config, "magnus.env"), "MAGNUS_HIVESKILLS_DEPLOYMENTS_JSON") or "{}")
    lists = [json.loads(value(os.path.join(magnus_config, name), "MAGNUS_OATHWEAVE_IDENTITIES_JSON") or "[]") for name in ("magnus.env", "magnus-gateway.env")]
    links = [entry for entry in lists[0] if all(entry in other for other in lists[1:])]
else:
    grants = json.loads(read("external-grants.json", "{}"))
    links = json.loads(read("external-links.json", "[]"))


def ask(kind, credential, target):
    if flag("magnus-down"):
        return answer(502), answer(502)
    if flag("magnus-unconfigured"):
        refused = answer(503, "HIVESKILLS_UNCONFIGURED", "Invalid Skills executor configuration")
        return refused, refused
    registry = None
    if kind == "static":
        digest = hashlib.sha256(credential.encode()).hexdigest()
        registry = next((name for name, grant in grants.items() if grant.get("tokenSha256") == digest), None)
        if registry is None:
            refused = answer(401, "UNAUTHORIZED", "Endpoint-scoped Skills credential required")
            return refused, refused
    else:
        linked = [entry for entry in links if entry.get("subject") == CLIENT and entry.get("role") == "HIVESKILLS_SERVICE"]
        if not linked or flag("magnus-refuses"):
            refused = answer(403, "FORBIDDEN", "This service identity has no HiveSkills executor link or permission")
            return refused, refused
        registry = linked[0]["localUserId"]
        if registry not in grants:
            refused = answer(403, "FORBIDDEN", "This service identity has no HiveSkills executor grant")
            return refused, refused
    if target in grants[registry].get("targets", {}):
        if flag("jobs-down"):
            return (answer(200, registryId=registry, target=target),
                    answer(500, "INTERNAL_ERROR", "An unexpected error occurred"))
        return (answer(200, registryId=registry, target=target),
                answer(404, "NOT_FOUND", "Job has not been admitted"))
    outside = answer(403, "FORBIDDEN", "Target is outside this registry executor grant")
    return outside, outside


def answers(kind, credential):
    result = {}
    for target in targets:
        target_answer, job_answer = ask(kind, credential, target)
        result[target] = {"target": target_answer, "job": job_answer}
    return result


targets = list(probe.get("targets") or [])
if probe.get("discover"):
    targets += [name for name in read("hiveskills-targets").split() if name not in targets]
targets = targets[:8]
result = {"targets": targets, "static": None, "token": None}
if probe.get("useStatic"):
    try:
        result["static"] = {"answers": answers("static", secret(probe["executor"]["credentialFile"], 32))}
    except ValueError as error:
        result["static"] = {"error": str(error)}
if probe.get("oathweave"):
    settings = probe["oathweave"]
    try:
        client_secret = secret(settings["clientSecretFile"], 16)
        environment = os.path.join(config, "oathweave.env")
        declared = json.loads(value(environment, "IAM_MACHINE_CLIENT_SECRETS") or "{}").get(CLIENT)
        policy = json.loads(value(environment, "IAM_MACHINE_CLIENT_POLICIES") or "{}").get(CLIENT) or {}
        if declared == client_secret and policy.get("issuer") == "browser":
            result["token"] = {"answers": answers("token", "issued")}
        else:
            result["token"] = {"error": "Oathweave issued no token (401)"}
    except ValueError as error:
        result["token"] = {"error": "client secret " + str(error)}
print(json.dumps(result))
