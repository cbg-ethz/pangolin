#!/bin/bash

scriptdir=/cluster/project/pangolin/processes/rsv/pangolin/pangolin_src
. ${scriptdir}/config/server.conf

status=${clusterdir_old}/${clusterdir}/status
vilocadir=${remote_viloca_basedir}/${viloca_processing}


eval "$(/cluster/project/pangolin/resources/miniconda3/bin/conda shell.bash hook)"

#
# Input validator
#
validateBatchName() {
        if [[ "$1" =~ ^(20[0-9][0-9][0-1][0-9][0-3][0-9]_[[:alnum:]-]{4,})$ ]]; then
                return;
        else
                echo "bad batchname ${1}"
                exit 1;
        fi
}

validateTags() {
        local IFS="$1"
        for b in $2; do
                validateBatchName "${b}"
        done
}

#
# sync helper
#
checksyncoutput() {
    local new="${status}/sync${1}_new"
    local last="${status}/sync${1}_last"

    if [[ "${2}" =~ Total:\ +([[:digit:]]+)\ +directories,\ +([[:digit:]]+)\ +files,.*?New:\ +([[:digit:]]+)\ +files, ]]; then
        echo "Newfiles downloaded"
        echo -e "${BASH_REMATCH[2]}\n${BASH_REMATCH[1]}" > ${last}
        flock -x -o ${last} -c "sleep 1"
        echo "${BASH_REMATCH[3]}" > ${new}
    else
        echo "No files to sync found"
        touch ${last}
    fi 2>&1
}


RXJOB='Job <([[:digit:]]+)> is submitted'
# Generic job.
# Job <129052039> is submitted to queue <light.5d>.

now=$(date '+%Y%m%d')
lastmonth=$(date '+%Y%m' --date='-1 month')
thismonth=$(date '+%Y%m')
twoweeksago=$(date '+%Y%m%d' --date='-2 weeks')
year=$(date '+%Y')
lastyear=$(date '+%Y%m' --date='-1 year')

if [[ "$1" == "--limited" ]]; then
        shift
        case "$1" in
                rsync|df)
                        # sub-commands allowed in limited mode.
                ;;
                *)
                        echo "sub-command ${1} not allowed in limited mode" >&2
                        exit 2
                ;;
        esac
fi

case "$1" in
        rsync)
                # rsync daemon : see ${SSH_ORIGINAL_COMMAND}
                rsync --server --daemon --config "${clusterdir_old}/${clusterdir}/${sourcefiles_location}/config/rsyncd.conf" .
        ;;
        logrotate)
                # rotate logs
                ~/log/rotate
        ;;
        addsamples)
                ##########################
                # Addsamples function refactored Version 2
                ##########################
                get_value_from_fgcz_conf() (
                        # function with () instead of {} opens a subshel, this ensures that if we source fgcz.cong, the environment of where we call the function from is not changed
                        # Call as:
                        # excluded_samples=$(get_value_from_fgcz_conf "exclude_samples")
                        # Returns: sample1,sample2
                    local _variable_name="$1"
                    source "${clusterdir_old}/${clusterdir}/${sourcefiles_location}/config/fgcz.conf"
                    if [[ -v "${_variable_name}" ]]; then
                        echo "${!_variable_name}" # the ! retruns the value of the name
                        exit 0 # look up how to standard exit
                    fi
                    echo "ERROR: Variable '${_variable_name}' is not defined in fgcz.conf" >&2
                    exit 1
                )
                filter_samples() {
                    echo "filter_samples"
                    #USAGE:
                    #sort -u "${samples_dir}"/samples.*.tsv | filter_samples "${excluded_samples}" "${shared_workdir}/samples.tsv"
                    local excluded_samples="$1"
                    local output_file="$2"

                    if [[ -n "${excluded_samples}" ]]; then
                        local excluded_samples_pattern="${excluded_samples//,/|}"
                        grep -vE "^(${excluded_samples_pattern})[[:space:]]" > "${output_file}"
                    else
                        cat > "${output_file}"
                        
                    fi
                }
                create_all_subtype_specific_filtered_samples_files() {
                    # USAGE:
                    # sort -u "${clusterdir_old}/${clusterdir}/${sampleset}"/samples.*.tsv | create_all_samples_files "samples.tsv"
                    local _samples_filename="$1"
                    local main_output_file="${clusterdir_old}/${clusterdir}/${working}/${_samples_filename}"
                    local excluded_samples
                    local excluded_samples_subtype
                    local subtype_output_file
                    local subtype
                    
                    # Apply global sample exclusions
                    excluded_samples=$(get_value_from_fgcz_conf "exclude_samples")
                    # filter_samples get the inputstream and writes the main output file
                    filter_samples "${excluded_samples}" "${main_output_file}"

                    # Apply subtype-specific sample exclusions
                    for subtype in "${virus_subtypes[@]}"; do
                        excluded_samples_subtype=$(get_value_from_fgcz_conf "exclude_samples_${subtype,,}")
                        subtype_output_file="${clusterdir_old}/${clusterdir}/${subtype}/${working}/${_samples_filename}"
                        #here the input stream comes from "${main_output_file}" and filteres every subtype specific sample list "${excluded_samples_subtype}"
                        filter_samples "${excluded_samples_subtype}" "${subtype_output_file}" < "${main_output_file}"

                    done
                }
                case "$2" in
                    --recent)
                        echo "Generating sample lists for months: ${lastmonth}, ${thismonth}"
                        sort -u "${clusterdir_old}/${clusterdir}/${sampleset}"/samples.{${lastmonth},${thismonth}}*.tsv | create_all_subtype_specific_filtered_samples_files "samples.recent.tsv"
                    ;;

                    --all)
                        # TODO: rename to --season once carillon.sh is adapted
                        echo "Generating sample lists starting: ${virus_startdate}"
                        for samples_file in "${clusterdir_old}/${clusterdir}/${sampleset}"/samples.[0-9]*.tsv; do

                            filename=$(basename "${samples_file}")
                            sample_date="${filename:8:8}"

                            if [[ "${sample_date}" -ge "${virus_startdate}" ]]; then
                                cat "${samples_file}"
                            fi
                        done | sort -u | create_all_subtype_specific_filtered_samples_files "samples.recent.tsv"
                    ;;

                    --year)
                        echo "Generating sample lists for year: ${year}"
                        sort -u "${clusterdir_old}/${clusterdir}/${sampleset}"/samples.${year}*.tsv | create_all_subtype_specific_filtered_samples_files "samples.recent.tsv"
                    ;;

                    *)
                        echo "ERROR: Unknown parameter ${2}" >&2
                        exit 2
                    ;;
                esac
                # removing section that creates samples.tsv becasue this samples.tsv file is not used in the automation
                # Generate sample lists containing all available batches
                #echo "Generating sample lists for all available batches"
                #sort -u "${clusterdir_old}/${clusterdir}/${sampleset}"/samples.*.tsv | create_all_subtype_specific_filtered_samples_files "samples.tsv"
        ;;
        vpipe)
                declare -A job
                list=('seq' 'seqqa' 'snv' 'snvqa' 'hugemem' 'hugememqa')
                shorah=1
                hold=
                tag=
                aviti=0
                while [[ -n $2 ]]; do
                        case "$2" in
                                --no-shorah)
                                        shorah=0
                                ;;
                                --hold)
					# use --hold to put on hold for analysis
					hold='--hold'
                                ;;
                                --tag)
                                        shift
                                        if [[ ! "${2}" =~ ^[[:alnum:]]+$ ]]; then
                                                # if it's not just letters and number, test if it is a list of valid batches
                                                validateTags ';' "$2"
                                        fi
                                        tag="${2%;}"
                                ;;
                                --recent)
#                                        # TODO switch between full cohort and only recent
#                                         #recent="..."
                                ;;
                                --aviti)
                                        aviti=1
                                        shorah=0
                                ;;
                        esac
                        shift
                done
                # start first job
                cd ${clusterdir_old}/${clusterdir}/${working}/
                if (( aviti )); then
                        echo "Processing Aviti"
			job['seq']="$(sed "s/@TAG@/<${tag}>/g" ${clusterdir_old}/${clusterdir}/${working_vpipe}/vpipe_rsv_aviti_main.sbatch | sbatch --parsable ${hold} --job-name="rsv_main_AVITI-vpipe-<${tag}>-cons")"
                else
                        job['seq']="$(sed "s/@TAG@/<${tag}>/g" ${clusterdir_old}/${clusterdir}/${working_vpipe}/vpipe_rsv_main.sbatch | sbatch --parsable ${hold} --job-name="rsv_main-vpipe-<${tag}>-cons")"
                fi
                if [[ -n "${job['seq']}" ]]; then
                        # schedule a gatherqa in each subvariant no mater what happens
                        subtypes_list=("${virus_subtypes[@]}")
                        
                        for virus_subtype in "${subtypes_list[@]}"; do
                                cd "${clusterdir_old}/${clusterdir}/${virus_subtype}/${working}/"
                                job['seqqa']="$(sbatch --parsable  ${hold} --job-name="rsv-qa-<${tag}>" --dependency="afterany:${job['seq']}" ${clusterdir_old}/${clusterdir}/${working_vpipe}/qa-launcher)"
                        done

                        cd ${clusterdir_old}/${clusterdir}/${working}/     
                fi >&2
                # write job chain list
                for v in "${list[@]}"; do
                        printf "%s\t%s\n" "${v}" "${job[$v]}"
                done
        ;;
        
        job)
                if [[ $2 =~ ^([[:digit:]]+)$ ]]; then
                        read output other < <(sacct -j "$2" --format State --noheader)
                        echo "${output}"
                else
                        squeue
                fi

        ;;
        purgelogs)
                find ${clusterdir_old}/${clusterdir}/${working}/cluster_logs/ -type f -mtime +28 -name '*.log' -print0 | xargs -0 rm --
        ;;
        
        completion)
                if [[ $2 =~ ^([[:digit:]]+)$ ]]; then
                        gawk '$0~/^\[.*\]$/{date=$0};$0~/^[[:digit:]]+ of [[:digit:]]+ steps \([[:digit:].]+%\) done$/{print $0 "\t" date}' "${clusterdir_old}/${clusterdir}/${working}/slurm-${2}.out"
                fi
        ;;
        df)
                #df ${clusterdir_old}/${clusterdir} ${SCRATCH}
                lquota -2 ${clusterdir_old}/${clusterdir}
                lquota -2 ${SCRATCH}
        ;;
	sortsamples)
		cd ${clusterdir_old}/${clusterdir}/
                sortsamples_statusdir=${status}/sortsamples
		mkdir -p $sortsamples_statusdir
		summary=""
		recent=""
		shrtrecent=""
		force="${sort_force}"
		while [[ -n $2 ]]; do
			case "$2" in
				--summary)
					summary='--summary'
				;;
				--force)
					force='--force'
				;;
				--recent)
					recent="--recent=${lastmonth}"
					shrtrecent="-r ${lastmonth}"
				;;
                                --year)
                                        recent="--recent=${year}"
                                        shrtrecent="-r ${year}"
                                ;;
				--all)
					recent="--recent=${virus_startdate}"
					shrtrecent="-r ${virus_startdate}"
				;;
				*)
					echo "Unkown parameter ${2}" > /dev/stderr
					exit 2
				;;
			esac
			shift
		done
		fail=0
		if  (( ${lab[fgcz]} == 1 )); then
                        echo "Start sortsamples"
			. <(grep '^google_sheet_patches=' ${clusterdir_old}/${clusterdir}/${sourcefiles_location}/config/fgcz.conf)
 
			(( google_sheet_patches )) && ${clusterdir_old}/${clusterdir}/${sourcefiles_location}/google_sheet_patches.py
 			#${clusterdir}/sort_samples_bfabric_tsv.py -c ${clusterdir}/config/fgcz.conf --no-fastqc --protocols=${clusterdir_old}/${clusterdir}/${working}/${protocolyaml}  --libkit-override=${clusterdir_old}/${clusterdir}/${sampleset}/patch.fgcz-libkit.tsv ${force} ${recent} && bash ${clusterdir}/movedatafiles.sh || fail=1
          		${clusterdir_old}/${clusterdir}/${sourcefiles_location}/sort_samples_bfabric_tsv_aviti.py -c ${clusterdir_old}/${clusterdir}/${sourcefiles_location}/config/fgcz.conf --no-fastqc --protocols=${clusterdir_old}/${clusterdir}/${working_vpipe}/${protocolyaml}  --libkit-override=${clusterdir_old}/${clusterdir}/${sampleset}/patch.fgcz-libkit.tsv ${force} ${recent} && bash ${clusterdir_old}/${clusterdir}/${sourcefiles_location}/movedatafiles.sh || fail=1
                        #${clusterdir_old}/${clusterdir_old}/${clusterdir}/${sourcefiles_location}/sort_samples_bfabric_tsv_aviti.py -c ${clusterdir_old}/${clusterdir_old}/${clusterdir}/${sourcefiles_location}/config/fgcz.conf --no-fastqc --protocols=${clusterdir_old}/${clusterdir_old}/${clusterdir}/pangolin/${working}/${protocolyaml}  --libkit-override=${clusterdir_old}/${clusterdir_old}/${clusterdir}/${sampleset}/patch.fgcz-libkit.tsv ${force} ${recent} && bash ${clusterdir_old}/${clusterdir_old}/${clusterdir}/pangolin/movedatafiles.sh || fail=1
		else
			echo "Skipping  fgcz / skipping batman.sh sortsamples as per configuration."
		fi
		(( fail == 0 )) &&  touch ${sortsamples_statusdir}/sortsamples_success || touch ${sortsamples_statusdir}/sortsamples_fail
		
                original_directory=$(pwd) 
                for subtype in "${virus_subtypes[@]}"; do
                    echo "Sortsamples linking vpipe input files to $subtype vpipe_input directory"
                #Local and readonly can only be applied inside bash functions, however, this is a branch of a case statement
                    source_directory="${clusterdir_old}/${clusterdir}/${sampleset}"
                    destination_directory="${clusterdir_old}/${clusterdir}/${subtype}/${sampleset}"

                    cd "$source_directory"

                    echo "Source directory:      ${source_directory}"
                    echo "Destination directory: ${destination_directory}"

                    # Create directory structure
                    # cd "$source_directory" - das verändert den kontext, sollte man nicht machen sonst wird das nächste in dem dir ausgführt
                    # create directory including all missing parent directories
                    find . -type d -exec mkdir -p ${destination_directory}/{} \;
                
                    # Symlink all files -s: symlink -f: foce overwirites existing symlinks (without -f ln -s would fail if the link already exists)
                    find . -type f -exec ln -sf ${source_directory}/{} ${destination_directory}/{} \;
                done 
                cd ${original_directory}
	;;
        scanmissingsamples)
                sample_list=$2
                # load exclusion lists from fgcz.conf if present
                . <(
                        grep -E '^(exclude_samples|exclude_samples_rsva|exclude_samples_rsvb)=' \
                        "${clusterdir_old}/${clusterdir}/${sourcefiles_location}/config/fgcz.conf" \
                        || true
                )
                # convert comma-separated exclusion variables into bash arrays
                IFS=',' read -r -a excluded_samples <<< "${exclude_samples:-}"
                IFS=',' read -r -a excluded_samples_rsva <<< "${exclude_samples_rsva:-}"
                IFS=',' read -r -a excluded_samples_rsvb <<< "${exclude_samples_rsvb:-}"
                # helper: check if a sample name exists inside a given list
                sample_in_list() {
                        local sample_name="$1"
                        shift
                        local item
                        for item in "$@"; do
                                item="${item#"${item%%[![:space:]]*}"}"
                                item="${item%"${item##*[![:space:]]}"}"
                                if [[ -n "$item" && "$sample_name" == "$item" ]]; then
                                        return 0
                                fi
                        done
                        return 1
                }
                # iterate over sample list file
                while IFS=$'\t' read -r sample batch other; do
                        [[ $sample =~ $rxsample ]] || continue

                        # global exclude
                        sample_in_list "$sample" "${excluded_samples[@]}" && continue

                        # initialize per-sample variables that may be disabled by subtype exclusion
                        # initialize per-sample subtype checks (1 = required, 0 = ignore)
                        check_rsva=1
                        check_rsvb=1

                        # disable subtype checks if sample is listed in subtype exclusion list
                        sample_in_list "$sample" "${excluded_samples_rsva[@]}" && check_rsva=0
                        sample_in_list "$sample" "${excluded_samples_rsvb[@]}" && check_rsvb=0

                        # skip sample if all subtype checks are disabled/ampty
                        if (( !check_rsva && !check_rsvb )); then
                                continue
                        fi

                        # print sample identifier
                        echo -n "${sample}/${batch}"

                        missing=0 # flag to track missing outputs

                        # check presence of subtype-specific V-pipe outputs
                        if (( check_rsva )) && [[ ! -e ${clusterdir_old}/${clusterdir}/RSVA/vpipe_output/${sample}/${batch}/variants/SNVs/snvs.vcf ]]; then
                                echo "${sample} missing in RSVA"
                                missing=1
                        fi

                        if (( check_rsvb )) && [[ ! -e ${clusterdir_old}/${clusterdir}/RSVB/vpipe_output/${sample}/${batch}/variants/SNVs/snvs.vcf ]]; then
                                echo "${sample} missing in RSVB"
                                missing=1
                        fi

                        # report result for this sample
                        if (( !missing )); then
                                echo ' -  .' # all required subtype outputs exist
                        else
                                echo -e "\r+${batch/_/:}\t!${sample}\e[K" # report missing sample
                                true
                                exit 0 # stop early if a missing sample is detected
                        fi
                done < "$sample_list"
                exit 1
        ;;
        listsampleset)
                case "$2" in
                        --recent)
                                ls -tr ${clusterdir_old}/${clusterdir}/${sampleset}/samples.20*.tsv | tail -n 12
                        ;;
                        --all)
                                ls ${clusterdir_old}/${clusterdir}/${sampleset}/samples.20*.tsv
                        ;;
                        *)
                                echo "Unkown parameter ${2}" > /dev/stderr
                                exit 2
                        ;;
                esac
        ;;
        list_batch_samples)
                validateBatchName "$2"
                cat ${clusterdir_old}/${clusterdir}/${sampleset}/samples.${2}.tsv
        ;;
        get_vpipe_commit)
                cd ${vpipe_code}
                branch=$(git status | head -n 1 | sed -e 's/ On branch //')
                commit=$(git log -n 1 ${branch} | head -n 1)
                echo "Branch: ${branch}\n${commit}"
        ;;
        rsv_vpipe_out_to_tsv)
                conda activate rsv_downstream_analysis

                cd ${downstream_analysis_dir}/
                remote_downstream_analysis_statusdir=${status}/downstream_analysis #this will be on euler
                mkdir -p ${remote_downstream_analysis_statusdir} 

                ### 3. define the relevant folders per fragment and run the scrip per fragment
                v_subtype=(RSVA RSVB) 
                process_fail=0  
                for vir in "${v_subtype[@]}"; do
                        echo "Processing Virus: $vir"

                        vpipe_dir=${clusterdir_old}/${clusterdir}/$vir/${working} 
                        ### Creating the input strings necessary for the downstream analysis
                        path_to_vcf="${clusterdir_old}/${clusterdir}/$vir/vpipe_output/*/*/variants/SNVs/snvs.vcf"        # input path example string: samples/sample_name*/batch*/variants/SNVs/snvs.vcf
                        path_to_annotated_vcf="${clusterdir_old}/${clusterdir}/$vir/vpipe_output/*/*/variants/SNVs/snvs_annotated.vcf"
                        path_to_coverage="${clusterdir_old}/${clusterdir}/$vir/vpipe_output/*/*/alignments/coverage.tsv.gz"       #/cluster/project/pangolin/rsv_pipeline/working/samples/*/*/alignments/coverage.tsv.gz
                        path_to_samples_tsv="${clusterdir_old}/${clusterdir}/$vir/${working}/samples.recent.tsv"
                        path_to_output="${clusterdir_old}/${clusterdir}/$vir/${working}"        # output from timeline.py will be input for downstream analysis --timeline_tsv
                        path_to_config="${clusterdir_old}/${clusterdir}/${working_vpipe}/${configfile}"
        
	        	if [[ $vir == "RSVA" ]]; then
	        		reference="EPI_ISL_412866"
	        		virus_strings=${rsva_match}
                                fname_genbank_file=${rsva_genbank_file}
	        	else
	        		reference="EPI_ISL_1653999"
	        		virus_strings=${rsvb_match}
                                fname_genbank_file=${rsvb_genbank_file}
	        	fi

                        ### run the timeline.py each time when there are newsamples
                        detect_command=$(${rsv_git_repo_folder}/timeline.py --path_to_samples_tsv "$path_to_samples_tsv" --path_to_output "$path_to_output" 2>/dev/null)
                        exit_code=$?
	        	echo "Timeline creation. Exit code: $exit_code"

                        ####### Annotate the vcf files
                        ### run the annotate_vcf.py with the genbank reference (path defined in server.conf)
                        detect_command_ann=$(${rsv_git_repo_folder}/annotate_vcf.py --input_dir "$path_to_vcf" --fname_genbank_file "$fname_genbank_file" --chrom_name "$reference" 2>/dev/null)
                        exit_code_ann=$?
	        	echo "Annotated vcf files. Exit code: $exit_code_ann"

                        # Check the result of the command and create the appropriate status file
                        if [[ $exit_code -ne 0 ]] ; then
                                #echo "Command failed."
	        		echo "detect_command: $detect_command"
                                touch "${remote_downstream_analysis_statusdir}/timeline_tsv_${vir}_fail"
                                echo "Could not create timeline.tsv file, will skip downstream processing"
                                process_fail=$((process_fail + 1))
                                continue 
                        elif [[ $exit_code_ann -ne 0 ]] ; then
                                #echo "Command failed."
	                        echo "detect_command: $detect_command_ann"
                                touch "${remote_downstream_analysis_statusdir}/annotate_vcf_${vir}_fail"
                                echo "Could not annotate vcf files, will skip downstream processing"
                                process_fail=$((process_fail + 1))
                                continue 
                        else
                                echo "Successfully  annotated vcf files and created timeline.tsv. Proceeding with .tsv file creation."
                                touch "${remote_downstream_analysis_statusdir}/timeline_tsv_${vir}_success"
                                touch "${remote_downstream_analysis_statusdir}/annotate_vcf_${vir}_success"

                                ### 4. continue with downstream only if timeline is produced
                                path_to_timeline=$path_to_output/timeline.tsv
                                #the command which runs the analysis: the input of the command is a specific path with wildcard so it take all the files with the speicifc path strucutre
                                detect_command=$(${rsv_git_repo_folder}/make_mutation_tsv_annotated.py --vpipe_dir $vpipe_dir --path_to_vcf "$path_to_annotated_vcf" --timeline_tsv "$path_to_timeline" --path_to_coverage "$path_to_coverage" --reference $reference --config $path_to_config --virus_string "$virus_strings" 2>/dev/null)
	        		exit_code=$?
                                echo "Downstream analysis:"
	        		echo "Exit code: $exit_code"
        
                                # Check the result of the command and create the appropriate status file
                                if [[ $exit_code -eq 0 ]]; then
                                        echo "Downstream analysis succeeded. .tsv file has been created."
                                        touch "${remote_downstream_analysis_statusdir}/rsv_downstream_analysis_${vir}_success"
                                else
                                        echo "Downstream analysis for a variant failed."
                                        touch "${remote_downstream_analysis_statusdir}/rsv_downstream_analysis_${vir}_fail"
                                        process_fail=$((process_fail + 1))
                                fi
                        fi      
                done
                # to track the whole process in one file:
                if [[ "$process_fail" == "0" ]] ; then
                        echo "Downstream analysis succeeded."
                        touch "${remote_downstream_analysis_statusdir}/rsv_downstream_analysis_success"            
                else
                        echo "Downstream analysis failed."
	        	touch "${remote_downstream_analysis_statusdir}/rsv_downstream_analysis_fail"
                fi             
        ;;
        *)
                echo "Unkown sub-command ${1}" > /dev/stderr
                exit 2
        ;;
esac
