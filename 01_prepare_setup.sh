#!/bin/bash
set -euo pipefail

# Validate required tools and files
command -v oc >/dev/null 2>&1 || { echo "ERROR: oc command not found" >&2; exit 1; }
[[ -f "config.file" ]] || { echo "ERROR: config.file not found" >&2; exit 1; }

# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

/bin/bash create_job_file.sh
namespace=$(get_config namespace)
export namespace
server=$(get_config server)
storage=$(get_config "storage(Gi)")
storage_class=$(get_config storageclass)
volume_mode=$(get_config volumemode)
access_mode=$(get_config accessmode)
platform=$(get_config platform)
unit=$(get_config unit)

#export sample=${sample}
export storage=${storage}
#export storage_type=${storage_type}
#export prefill=${prefill}

pfile=prefill.fio
job_info=job_info.txt
server_ip=server_ip.txt

setup () {
	/bin/bash preflight_check.sh

	/bin/bash delete.sh --test

	namespace=${namespace}
	> $server_ip
	
	if [[ "$unit" == "vm" ]]; then
		#if ! oc get hco -A >/dev/null 2>&1; then
        		create_vms
		#else 
		#	echo "Openshift Virtualization is not installed or configured properly"
		#	exit 
		#fi


		#for ((i=0;i<$server;i++));
		#do
			serverIP=$(oc get svc -l app=simple-fio -ojsonpath='{.items[*].spec.clusterIP}')
			echo "$serverIP" >> "$server_ip"
		#done

	elif [ $unit == "pod" ]; then
		for ((i=0;i<$server;i++));
		do
		export srv=${i}
		sc=${storage_class}
		export sc=${sc}
		export volume_mode
		export access_mode
		envsubst < pvc.yaml | oc create -f -
		sleep 20
		if [[ ${volume_mode} =~ "Block" ]]; then
			envsubst < blk-server.yaml | oc create -f -
		elif [[ ${volume_mode} =~ "Filesystem" ]]; then
			envsubst < fs-server.yaml | oc create -f -
		fi

		oc wait pod --for=condition=Ready -l app=fio-server --timeout=1h > /dev/null
		pod=`echo fio-server${i}`

		serverIP=`oc get pod ${pod} -n ${namespace} --template '{{.status.podIP}}'`
		echo $serverIP >> $server_ip
	done
	oc get pvc
	fi
	oc create configmap fio-server-ip --from-file=${server_ip}
	sleep 10

	prefill=$(get_config prefill)

	if [[ $prefill == "true" ]]; then
		oc create configmap fio-prefill-job --from-file=${pfile}
		oc create configmap fio-prefill-info --from-file=${job_info}
		envsubst '${namespace}' < prefill.yaml | oc create -f -
	#	oc wait pod --for=condition=Ready -l app=fio-prefill --timeout=1h > /dev/null
	fi
}

create_vms () {
#oc create ns migration-vms > /dev/null
#oc project migration-vms 2> /dev/null

numOfVms=$(get_config server)

# Values used to render create_dv.yaml / create_snapshot.yaml via envsubst.
# (namespace is already exported at the top of the script.)
export sc=${storage_class}
export volume_mode=${volume_mode}
export access_mode=${access_mode}
export master_dv_size=$(get_config master_dv_size)
export image_url=$(get_config image_url)
export vm_name_prefix=$(get_config vm_name_prefix)
vm_name_prefix=${vm_name_prefix:-vm}

dv_name="${vm_name_prefix}-master-dv"
snap_name="${vm_name_prefix}-master-dv-snapshot"

# Only snapshot a PVC whose StorageClass provisioner has a matching
# VolumeSnapshotClass driver. If one exists, clone every VM from the snapshot
# (fast); otherwise fall back to creating each VM directly from the image URL.
snapshot_class=$(resolve_snapshot_class "$sc" || true)

if [ -n "$snapshot_class" ]; then
	export snapshot_class
	echo "$(date): Using snapshot-clone mode (storageclass '$sc' -> volumesnapshotclass '$snapshot_class')"

	# Create master DataVolume and its snapshot, which form the base of VM disks.
	if [ -z "$(oc -n "${namespace}" get dv "$dv_name" -oname 2> /dev/null)" ]; then
		envsubst < create_dv.yaml | oc -n "${namespace}" apply -f -
	fi
	oc -n "${namespace}" wait --for=condition=Ready "dv/${dv_name}" --timeout=10m; sleep 10

	if ! oc -n "${namespace}" get volumesnapshot "$snap_name" -oname &> /dev/null; then
		envsubst < create_snapshot.yaml | oc -n "${namespace}" apply -f -
	fi
	oc -n "${namespace}" wait --for=jsonpath='{.status.readyToUse}'=true --timeout=10m "volumesnapshot/${snap_name}"; sleep 10

	snapshot_arg="$snap_name"
else
	provisioner=$(oc get storageclass "$sc" -o jsonpath='{.provisioner}' 2>/dev/null)
	echo "$(date): WARNING: no VolumeSnapshotClass matches storageclass '$sc' (provisioner '${provisioner:-unknown}'); falling back to creating VMs directly from ${image_url}" >&2
	snapshot_arg=""
fi

# Create VMs (mention number of VMs). An empty snapshot arg selects HTTP mode.
python3 create_vms.py "${numOfVms}" "${snapshot_arg}"
python3 create_svcs.py
echo "$(date): All VM creation started"
sleep 30
while true;
do
	if [ "$(oc get vm -ojson | jq -r .items[].status.printableStatus | sort | tail -n1)" != "Running" ];
	then
		echo "$(date): waiting for all VMs to be in running state"
		sleep 60
	else
		echo "$(date): All VMs are in Running state"
		break;
	fi
done

# To check all prime PVCs have been deleted before proceeding with the migration.
echo "Waiting for prime PVCs to be deleted..."
timeout=600  # 10 minutes timeout
elapsed=0
while [ $elapsed -lt $timeout ]; do
	if ! oc get pvc -oname 2>/dev/null | grep -q prime; then
		echo "All prime PVCs have been deleted."
		break
	fi
	echo "Prime PVCs still exist, waiting... (${elapsed}s/${timeout}s)"
	sleep 30
	elapsed=$((elapsed + 30))
done

if [ $elapsed -ge $timeout ]; then
	echo "ERROR: Timeout waiting for prime PVCs to be deleted" >&2
	exit 1
fi
}


if [ $platform == "bm" ]; then
	setup
elif [ $platform == "hcp" ]; then
	# Switch to the main / base / provider cluster
	oc config use admin
	for consumer in $(cat hcp_consumers.lst)
	do
		oc config use $consumer
		setup
		#oc get pods
	done

fi
rm -f ${server_ip} ${pfile} ${job_info}
#---------------
# End of script
#---------------
