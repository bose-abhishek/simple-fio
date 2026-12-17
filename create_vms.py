#!/usr/bin/env python3
"""Create KubeVirt VirtualMachines for the fio test (dependencies in requirements.txt)."""
import re
import sys

import jinja2
import yaml
from kubernetes import client, config
from kubernetes.client.rest import ApiException
from kubernetes.config.config_exception import ConfigException

NAMESPACE = "simple-fio"  # default; overridden from config.file at runtime
TEMPLATE_FILE = "fedora.yaml.j2"
CONFIG_FILE = "config.file"
DEFAULT_PREFIX = "vm"
# RFC 1123 label: lowercase alphanumeric and '-', must start/end alphanumeric.
PREFIX_RE = re.compile(r"^[a-z]([-a-z0-9]*[a-z0-9])?$")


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


def parse_args(argv):
    """Validate and return (vm_count, snapshot_name) from the command line.

    The snapshot name is optional: when given (and non-empty), each VM's disk is
    cloned from that VolumeSnapshot; otherwise VMs are created from the image URL.
    """
    if len(argv) not in (2, 3):
        sys.exit(f"Usage: {argv[0]} <number_of_vms> [snapshot_name]")
    try:
        count = int(argv[1])
    except ValueError:
        sys.exit(f"ERROR: number_of_vms must be an integer, got '{argv[1]}'")
    if count < 1:
        sys.exit("ERROR: number_of_vms must be >= 1")
    snapshot_name = argv[2].strip() if len(argv) == 3 else ""
    return count, snapshot_name


def resolve_prefix():
    """Return the configured VM-name prefix, validated as an RFC 1123 label."""
    prefix = (get_config("vm_name_prefix") or DEFAULT_PREFIX).strip().lower()
    if not PREFIX_RE.match(prefix):
        sys.exit(
            f"ERROR: vm_name_prefix '{prefix}' is not a valid name. Use lowercase "
            "letters, digits and '-', starting with a letter (e.g. 'vm', 'rhel')."
        )
    return prefix


def next_start_index(api, prefix):
    """Return the next free serial index for VMs with this prefix (resumable serial).

    Numbering is per-prefix: only existing VMs named '<prefix><digits>' are counted,
    so switching prefixes starts a fresh sequence from 000.
    """
    pattern = re.compile(rf"^{re.escape(prefix)}(\d+)$")
    try:
        existing = api.list_namespaced_custom_object(
            group="kubevirt.io",
            version="v1",
            namespace=NAMESPACE,
            plural="virtualmachines",
        )
    except ApiException as exc:
        sys.exit(f"ERROR listing existing VirtualMachines: {exc}")

    indices = []
    for item in existing.get("items", []):
        name = item.get("metadata", {}).get("name", "")
        match = pattern.match(name)
        if match:
            indices.append(int(match.group(1)))
    return max(indices) + 1 if indices else 0


def main():
    global NAMESPACE
    num, snapshot_name = parse_args(sys.argv)

    NAMESPACE = get_config("namespace") or NAMESPACE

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
    prefix = resolve_prefix()

    # HTTP fallback source: required only when not cloning from a snapshot.
    image_url = get_config("image_url")
    if not snapshot_name and not image_url:
        sys.exit(
            f"ERROR: no snapshot name given and 'image_url' is not set in "
            f"{CONFIG_FILE}; cannot determine a VM disk source"
        )

    try:
        with open(TEMPLATE_FILE) as fh:
            template = jinja2.Template(fh.read())
    except OSError as exc:
        sys.exit(f"ERROR: could not read {TEMPLATE_FILE}: {exc}")

    api = client.CustomObjectsApi()

    start = next_start_index(api, prefix)
    for i in range(start, start + num):
        suffix = "%03d" % i
        vm_name = f"{prefix}{suffix}"
        data = {
            "vm_name": vm_name,
            "dv_name": f"dv-{prefix}{suffix}",
            "sc_name": sc_name,
            "access_mode": access_mode,
            "volume_mode": volume_mode,
            "namespace": NAMESPACE,
            "snapshot_name": snapshot_name,
            "image_url": image_url,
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
