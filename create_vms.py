#!/usr/bin/env python3
"""Create KubeVirt VirtualMachines for the fio test (dependencies in requirements.txt)."""
import sys

import jinja2
import yaml
from kubernetes import client, config
from kubernetes.client.rest import ApiException
from kubernetes.config.config_exception import ConfigException

NAMESPACE = "simple-fio"
TEMPLATE_FILE = "fedora.yaml.j2"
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

    sc_name = get_config("storageclass")
    if not sc_name:
        sys.exit(f"ERROR: 'storageclass' is not set in {CONFIG_FILE}")
    access_mode = get_config("accessmode") or "ReadWriteOnce"
    volume_mode = get_config("volumemode") or "Block"

    try:
        with open(TEMPLATE_FILE) as fh:
            template = jinja2.Template(fh.read())
    except OSError as exc:
        sys.exit(f"ERROR: could not read {TEMPLATE_FILE}: {exc}")

    api = client.CustomObjectsApi()

    for i in range(num):
        suffix = "%03d" % i
        vm_name = f"fedora{suffix}"
        data = {
            "vm_name": vm_name,
            "dv_name": f"dv-fedora{suffix}",
            "sc_name": sc_name,
            "access_mode": access_mode,
            "volume_mode": volume_mode,
        }
        body = yaml.safe_load(template.render(data))
        try:
            api.create_namespaced_custom_object(
                group="kubevirt.io",
                version="v1",
                namespace=NAMESPACE,
                plural="virtualmachines",
                body=body,
            )
            print(f"Created VirtualMachine {vm_name}")
        except ApiException as exc:
            if exc.status == 409:
                print(f"VirtualMachine {vm_name} already exists, skipping")
            else:
                sys.exit(f"ERROR creating VirtualMachine {vm_name}: {exc}")


if __name__ == "__main__":
    main()


# for vmi in $(oc get vmi -oname -n simple-fio); do oc -n simple-fio delete $vmi; done
# for vm in $(oc get vm -oname -n simple-fio); do oc -n simple-fio delete $vm; done
# oc get dv,pvc,pod,vm,vmi -n simple-fio
