#==========================================================
# Creating and setting up the namespace
# ---------------------------------------------------------
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

namespace="$(get_config namespace)"
export namespace
if oc get project "${namespace}" >/dev/null 2>&1
then
        oc project ${namespace} > /dev/null 2>&1
else
        echo "Creating project ${namespace}"
        oc create namespace ${namespace}
        oc project ${namespace} > /dev/null 2>&1
fi
unit=$(get_config unit)
if [ "$unit" == "vm" ]; then
        echo "Checking required python packages for the VM path..."

        command -v python3 >/dev/null 2>&1 || { echo "ERROR: python3 not found" >&2; exit 1; }
        python3 -m pip --version >/dev/null 2>&1 || { echo "ERROR: pip for python3 not found (install python3-pip)" >&2; exit 1; }

        requirements_file="requirements.txt"
        [ -f "$requirements_file" ] || { echo "ERROR: $requirements_file not found" >&2; exit 1; }

        # Silence pip's "running as root" warning when this script runs as root.
        export PIP_ROOT_USER_ACTION=ignore

        # Modules imported by create_vms.py / create_svcs.py. Import names differ
        # from the pip package names in requirements.txt (Jinja2 -> jinja2,
        # PyYAML -> yaml), so presence is checked by import name.
        required_mods="jinja2 kubernetes yaml"

        missing=""
        for mod in $required_mods; do
                if python3 -c "import $mod" >/dev/null 2>&1; then
                        echo "  [ok]      $mod"
                else
                        echo "  [missing] $mod"
                        missing="$missing $mod"
                fi
        done

        if [ -n "$missing" ]; then
                echo "Missing python modules:${missing}. Installing from ${requirements_file} ..."
                # Non-interactive, bounded flags so the install never prompts or
                # hangs. Works whether this script runs as root or a normal user.
                pip_flags="--no-input --disable-pip-version-check --timeout 60 --retries 3"
                [ "$(id -u)" -ne 0 ] && pip_flags="$pip_flags --user"

                # Normal install first; fall back to --break-system-packages for
                # PEP 668 "externally managed" environments (newer distros).
                if ! python3 -m pip install $pip_flags -r "$requirements_file"; then
                        echo "Retrying install for externally-managed environment ..."
                        if ! python3 -m pip install $pip_flags --break-system-packages -r "$requirements_file"; then
                                echo "ERROR: failed to install required python packages" >&2
                                exit 1
                        fi
                fi

                # Verify every required module imports now.
                for mod in $required_mods; do
                        python3 -c "import $mod" >/dev/null 2>&1 || {
                                echo "ERROR: python module '$mod' still not importable after install" >&2
                                exit 1
                        }
                done
        fi
        echo "All required python packages are available."
fi


#============================
# Check fio storage pod is up
#----------------------------
if ! oc get pvc fio-data-pvc >/dev/null 2>&1;
then
	storage_class=$(get_config storageclass)
        export storage_class=${storage_class}
        envsubst < fio-data-pvc.yaml | oc create -f -
        #oc create -f fio-data-pvc.yaml
fi
if ! oc get pod fio-storage >/dev/null 2>&1;
        then
        envsubst '${namespace}' < fio-storage.yaml | oc apply -f -
fi
#=================================================================================
# fio-storage anchors the shared RWO fio-data-pvc on its node; wait for it to be
# scheduled/Ready so the podAffinity on the other consumers can co-locate with it.
#---------------------------------------------------------------------------------
oc wait pod/fio-storage --for=condition=Ready --timeout=5m
if ! oc get pod fio-visualizer >/dev/null 2>&1;
        then
        envsubst '${namespace}' < fio-visualizer.yaml | oc apply -f -
fi
