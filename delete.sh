#!/bin/bash

# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

namespace=$(get_config namespace)
export namespace
platform=$(get_config platform)
unit=$(get_config unit)

delete_test () {

        oc project ${namespace} > /dev/null 2>&1

        oc delete pod fio-client --ignore-not-found=true

        oc delete pod fio-prefill --ignore-not-found=true

	if oc get cm 2> /dev/null | grep -q prefill; then
		for cm in $(oc get cm -oname | grep prefill); do oc delete $cm; done
	fi
}

delete_setup () {

        oc project ${namespace} > /dev/null 2>&1
        
        if oc get cm 2>/dev/null | grep -q fio; then
                for cm in $(oc get cm -oname | grep fio); do oc delete $cm; done
        fi
        
        if oc get pods 2>/dev/null | grep -q fio-server; then
                for pod in $(oc get pods -oname | grep fio-server); do oc delete $pod; done
        fi
        
        oc delete pod fio-client --ignore-not-found=true
        
        oc delete pod fio-prefill --ignore-not-found=true
        
        if oc get pvc -oname 2>/dev/null | grep -q fio-pv-claim; then
                for pvc in $(oc get pvc -oname | grep fio-pv-claim); do oc delete $pvc; done
        fi
}

nuke_project () {
	envsubst '${namespace}' < fio-storage.yaml | oc delete -f -
	oc project default > /dev/null 2>&1
	oc delete ns "${namespace}"
}

delete_test_main () {
if [ $platform == "bm" ]; then
        delete_test
elif [ $platform == "hcp" ]; then
        for consumer in $(cat hcp_consumers.lst)
        do
                oc config use $consumer
                delete_test
        done
fi
}

delete_setup_main () {
delete_test_main
if [ $unit == "vm" ]; then
	for vmi in $(oc get vmi -oname -n "${namespace}"); do oc -n "${namespace}" delete $vmi; done
	for vm in $(oc get vm -oname -n "${namespace}"); do oc -n "${namespace}" delete $vm; done
	for svc in $(oc get svc -oname -l app=simple-fio -n "${namespace}"); do oc -n "${namespace}" delete $svc; done
fi

if [ $platform == "bm" ]; then
        delete_setup
elif [ $platform == "hcp" ]; then
        for consumer in $(cat hcp_consumers.lst)
        do
                oc config use $consumer
                delete_setup
        done

fi
}

delete_project_main () {
delete_setup_main
nuke_project
}


usage () {
	cat << EOF
This script is for deleting resources.
Usage:
--test: Delete all the test related config and fio client pod.
--setup: Delete all the fio server pods and VMs.
--project: Delete and clear the simple-fio project including all test data stored in fio-storage volume.
--help: Print this help message.
EOF
}

if [ $# -eq 0 ]; then
    usage
    exit 1
fi

case $1 in
        -h|--help)
            usage
            exit 0
            ;;
        --test)
		delete_test_main
		exit 0
            ;;
        --setup)
		delete_setup_main
		exit 0
            ;;
        --project)
		delete_project_main
		exit 0
            ;;
        *)
            echo "Unknown option: $1"
            usage
            exit 1
            ;;
    esac

