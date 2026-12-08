#!/usr/bin/env python3
"""Create a ClusterIP Service per fio VM (dependencies in requirements.txt)."""
import sys

import jinja2
import yaml
from kubernetes import client, config
from kubernetes.client.rest import ApiException
from kubernetes.config.config_exception import ConfigException

NAMESPACE = "simple-fio"
TEMPLATE_FILE = "vm-svc.yaml.j2"


def parse_count(argv):
    """Validate and return the VM count from the command line."""
    if len(argv) != 2:
        sys.exit(f"Usage: {argv[0]} <number_of_vms>")
    try:
        count = int(argv[1])
    except ValueError:
        sys.exit(f"ERROR: number_of_vms must be an integer, got '{argv[1]}'")
    if count < 1:
        sys.exit("ERROR: number_of_vms must be >= 1")
    return count


def main():
    num = parse_count(sys.argv)

    # cp /root/mno/kubeconfig ~/.kube/
    try:
        config.load_kube_config()
    except (ConfigException, FileNotFoundError) as exc:
        sys.exit(f"ERROR: could not load kubeconfig: {exc}")

    try:
        with open(TEMPLATE_FILE) as fh:
            template = jinja2.Template(fh.read())
    except OSError as exc:
        sys.exit(f"ERROR: could not read {TEMPLATE_FILE}: {exc}")

    v1 = client.CoreV1Api()

    for i in range(num):
        suffix = "%03d" % i
        vm_name = f"fedora{suffix}"
        body = yaml.safe_load(template.render({"vm_name": vm_name}))
        try:
            v1.create_namespaced_service(body=body, namespace=NAMESPACE)
            print(f"Created Service for {vm_name}")
        except ApiException as exc:
            if exc.status == 409:
                print(f"Service for {vm_name} already exists, skipping")
            else:
                sys.exit(f"ERROR creating Service for {vm_name}: {exc}")


if __name__ == "__main__":
    main()


# for vmi in $(oc get vmi -oname -n simple-fio); do oc -n simple-fio delete $vmi; done
# for vm in $(oc get vm -oname -n simple-fio); do oc -n simple-fio delete $vm; done
# oc get dv,pvc,pod,vm,vmi -n simple-fio
