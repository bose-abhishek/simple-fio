#=========================================================
# Creating the fio job file from config
#---------------------------------------------------------
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# Mixed workloads (rw=randrw | rw,readwrite) require rwmixread to be set; fail early if not.
require_rwmixread_for_mixed_workload || exit 1

pfile=prefill.fio
prefill=$(get_config prefill)
iter=1

bs_range=()
wl_range=()

# Multiple workloads / block sizes may be separated by spaces.
for wl in $(get_config rw);
do
        wl_range+=($wl)
done

for bs in $(get_config bs);
do
        bs_range+=($bs)
done

file=job.fio
echo "[global]" > ${file}
echo "ioengine=libaio" >> ${file}
grep "^direct" config.file >> ${file}
grep "^numjobs" config.file >> ${file}
grep "^size" config.file >> ${file}

unit=$(get_config unit)
volume_mode=$(get_config volumemode)

if [[ ${unit} == "vm" ]]; then
	echo "directory=/mnt/" >> ${file}
	prefill=false
elif [[ ${volume_mode} =~ "Block" && ${unit} == "pod" ]]; then
        echo "filename=/dev/rbd" >> ${file}
elif [[ ${volume_mode} =~ "Filesystem" && ${unit} == "pod" ]]; then
        echo "directory=/mnt/" >> ${file}
        prefill=false
else
        echo "Job file not configured properly as volume mode in config file is not set properly."
fi

echo "" >> ${file}

if [[ $prefill == "true" ]]; then
	cp ${file} ${pfile}
	echo -e "[fio_test] \ntime_based=0 \nrw=write \nbs=256K \niodepth=1 \ncreate_on_open=1 \nfsync_on_close=1 \ngroup_reporting" >> ${pfile}
fi

echo -e "[fio_test]" >> ${file}
echo "rw=\${RW}" >> ${file}
echo "bs=\${BS}" >> ${file}
grep "^rwmixread" config.file >> ${file}
grep "^time_based" config.file >> ${file}
grep "^ramp_time" config.file >> ${file}
grep "^runtime" config.file >> ${file}
grep "^iodepth" config.file >> ${file}
grep "^rate_iops" config.file >> ${file}

# Workload-specific fio options: 
# write: fsync_on_close/create_on_open (from Benchmark Operator)
# random: randrepeat/allrandrepeat (from ODF QE CI job file)
# are applied per-workload at runtime by the client/prefill pods.
#-------------------------------------------------------------------------------

grep "^log_avg_msec" config.file >> ${file}
echo -e "write_iops_log=iops" >> ${file}
echo -e "write_lat_log=latency" >> ${file}
echo "group_reporting" >> ${file}
iter=$(($iter+1))
#
#--------------------------------------------------------

server=$(get_config server)
sample=$(get_config sample)
num_of_wl=${#wl_range[@]}
num_of_bs=${#bs_range[@]}
#export num_of_wl=${num_of_wl}
#export num_of_bs=${num_of_bs}

job_info=job_info.txt
> $job_info
echo "prefill=${prefill}" >> $job_info
echo "sample=${sample}" >> $job_info
echo "server=${server}" >> $job_info
echo "num_of_wl=${num_of_wl}" >> $job_info
echo "num_of_bs=${num_of_bs}" >> $job_info
echo "wl=\"${wl_range[@]}\"" >> $job_info
echo "bs=\"${bs_range[@]}\"" >> $job_info
