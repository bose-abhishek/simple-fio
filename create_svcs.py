#!/usr/bin/env python3
"""Create a ClusterIP Service per fio VM (dependencies in requirements.txt)."""
import sys

import jinja2
import yaml
from kubernetes import client, config
from kubernetes.client.rest import ApiException
from kubernetes.config.config_exception import ConfigException

NAMESPACE = "simple-fio"  # default; overridden from config.file at runtime
TEMPLATE_FILE = "vm-svc.yaml.j2"
CONFIG_FILE = "config.file"


def get_config(key, file_path=CONFIG_FILE):
    """Return the value of an uncommented 'key=value' entry, or None if absent."""
    try:
        with open(file_path) as fh:
            for raw in fh:
                line = raw.strip()
                if line.startswith(f"{key}="):
                    return line.split("=", 1)[1].strip()
    except OSError as exc:
        sys.exit(f"ERROR: could not read {file_path}: {exc}")
    return None


def list_vm_names(api):
    """Return the names of all VirtualMachines in the namespace.

    The VM set is the single source of truth: Services are created to match whatever
    create_vms.py produced, so the two scripts stay consistent regardless of the
    naming prefix or resumable-serial indexing.
    """
    try:
        vms = api.list_namespaced_custom_object(
            group="kubevirt.io",
            version="v1",
            namespace=NAMESPACE,
            plural="virtualmachines",
        )
    except ApiException as exc:
        sys.exit(f"ERROR listing VirtualMachines: {exc}")
    return [
        item["metadata"]["name"]
        for item in vms.get("items", [])
        if item.get("metadata", {}).get("name")
    ]


def main():
    global NAMESPACE
    NAMESPACE = get_config("namespace") or NAMESPACE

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
    api = client.CustomObjectsApi()

    vm_names = list_vm_names(api)
    if not vm_names:
        print(f"No VirtualMachines found in namespace '{NAMESPACE}', nothing to do")
        return

    for vm_name in vm_names:
        body = yaml.safe_load(
            template.render({"vm_name": vm_name, "namespace": NAMESPACE})
        )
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
