#!/bin/bash
# bamboo.sh
# shellcheck disable=SC2196

set -o pipefail

# Description:

# A shell script to command a build ala Jenkins

# Because there are pre-make steps that need to occur due to the use
# of the GNU Autotools, this script simplifies the build activation by
# consolidating the build steps.

# Jenkins will checkout sst-sqe containing this files and the deps
# and test trees, from the githup repository prior to invocation of this
# script. Plow through the build, exiting if something goes wrong.

echo "************************ BAMBOO.SH STARTING ************************"
echo ' '
pwd
df -h .
echo ' '

#-------------------------------------------------------------------------
# Function: TimeoutEx
# Description:
#   Purpose:
#       This function is a wrapper Around the TimeoutEx.sh which will execute
#       a command with a timeout
#   Input:
#       $@: Variable number of parameters depending upon module command operation
#   Output: Any output from the command being run.
#   Return value: The return value of the command being run or !=0 to indicate
#   a timeout or error.
TimeoutEx() {
    local retval=0
    $SST_ROOT/../sqe/test/utilities/TimeoutEx.sh $@ || retval=$?
    return $retval
}

cloneRepo() {
    local repo="$1"
    local commit_hash_varname="$2"
    local specific_branch="$3"
    local default_branch="$4"
    local clone_loc="$5"
    local timeout="$6"

    local commit_hash
    commit_hash="${!commit_hash_varname}"

    # Filter out blobs.  Required blobs will be pulled as needed.
    echo " "
    echo "     TimeoutEx -t ${timeout} git clone --quiet --filter=blob:none ${repo} ${clone_loc}"
    date
    TimeoutEx -t "${timeout}" git clone --quiet --filter=blob:none "${repo}" "${clone_loc}"
    retVal=$?
    if [ $retVal -ne 0 ]; then
        echo "\"git clone --quiet --filter=blob:none ${repo} ${clone_loc}\" FAILED."
        exit 1
    fi
    date
    echo " "
    echo " The ${clone_loc} Repo has been cloned."
    ls -l
    pushd "${clone_loc}"

    commit_hash=$(get_commit_hash "${specific_branch}" "${default_branch}" "${commit_hash}")
    if [ -z "${commit_hash}" ]; then
        echo "Couldn't figure out commit hash"
        exit 1
    fi

    echo "     Desired ${clone_loc} commit_hash is ${commit_hash}"
    git reset --hard "${commit_hash}"
    retVal=$?
    if [ $retVal -ne 0 ] ; then
        echo "\"git reset --hard ${commit_hash} \" FAILED.  retVal = ${retVal}"
        exit 1
    fi

    if [[ "${SST_TEST_MERGE}" == "true" ]]; then
        echo "Going to test result of merging branch into upstream/devel"
        git remote add upstream https://github.com/sstsimulator/${clone_loc}.git
        git fetch upstream
        git merge --no-commit upstream/${default_branch}
        retVal=$?
        if [[ $retVal -ne 0 ]] ; then
            echo "\"git merge --no-commit upstream/${default_branch}\" FAILED.  retVal = $retVal"
            exit 1
        fi
    elif [[ "${SST_TEST_MERGE}" == "false" ]]; then
        echo "Going to test branch as-is without merging into upstream/devel"
    else
        echo "Invalid value for SST_TEST_MERGE (${SST_TEST_MERGE}), must be 'true' or 'false'"
        exit 1
    fi

    git log -n 1
    ls -l
    popd

    eval "${commit_hash_varname}=${commit_hash}"
}

cloneOtherRepos() {
    ##  Check out other repositories except second time on Make Dist test

    if [ ! -d ../../distTestDir ] ; then
        echo "PWD $LINENO = `pwd`"

        # Each repository has a default branch that may not be the branch present when
        # cloned without `-b`.  In the event a specific branch or commit hash hasn't
        # been specified, the commit hash from the tip of the default branch will be
        # used.
        #
        # It is intentional that SST_*_HASH is passed as the literal name of
        # the variable to be read and not the contents, as `cloneRepo` will
        # set that variable and thus requires the name.

        local timeout
        timeout=300

        cloneRepo \
            "${SST_COREREPO}" \
            SST_CORE_HASH \
            "${SST_COREBRANCH}" \
            devel \
            sst-core \
            $timeout
        cloneRepo \
            "${SST_ELEMENTSREPO}" \
            SST_ELEMENTS_HASH \
            "${SST_ELEMENTSBRANCH}" \
            devel \
            sst-elements \
            $timeout
        cloneRepo \
            "${SST_MACROREPO}" \
            SST_MACRO_HASH \
            "${SST_MACROBRANCH}" \
            devel \
            sst-macro \
            $timeout
        cloneRepo \
            "${SST_HGCCREPO}" \
            SST_HGCC_HASH \
            "${SST_HGCCBRANCH}" \
            devel \
            sst-hgcc \
            $timeout
        cloneRepo \
            "${SST_EXTERNALELEMENTREPO}" \
            SST_EXTERNALELEMENT_HASH \
            "${SST_EXTERNALELEMENTBRANCH}" \
            master \
            sst-external-element \
            $timeout
        cloneRepo \
            "${SST_JUNOREPO}" \
            SST_JUNO_HASH \
            "${SST_JUNOBRANCH}" \
            master \
            juno \
            $timeout

        # Link the deps and test directories to the trunk
        echo " Creating Symbolic Links to the sqe directories (deps & test)"
        ls -l
        ln -s `pwd`/../sqe/buildsys/deps .
        ln -s `pwd`/../sqe/test .
        ls -l
        # Define the path to the Elements Reference files
        export SST_REFERENCE_ELEMENTS=$SST_ROOT/sst-elements/src/sst/elements
    fi

    echo "#### FINISHED SETTING UP DIRECTORY STRUCTURE  ########"

    echo "#############################################################"
    echo "===== BAMBOO.SH PARAMETER SETUP INFORMATION ====="
    echo "  GitHub SQE Repository and HASH = $SST_SQEREPO ${SST_SQE_HASH}"
    echo "  GitHub CORE Repository and HASH = $SST_COREREPO ${SST_CORE_HASH}"
    echo "  GitHub ELEMENTS Repository and HASH = $SST_ELEMENTSREPO ${SST_ELEMENTS_HASH}"
    echo "  GitHub MACRO Repository and HASH = $SST_MACROREPO ${SST_MACRO_HASH}"
    echo "  GitHub HGCC Repository and HASH = $SST_HGCCREPO ${SST_HGCC_HASH}"
    echo "  GitHub EXTERNAL-ELEMENT Repository and HASH = $SST_EXTERNALELEMENTREPO ${SST_EXTERNALELEMENT_HASH}"
    echo "  GitHub JUNO Repository and HASH = $SST_JUNOREPO ${SST_JUNO_HASH}"
    echo "#############################################################"
}
#=========================================================================
#Functions
#=========================================================================

#-------------------------------------------------------------------------
# Function: dotests
# Description:
#   Purpose:
#       Based on build type and architecture, run tests
#   Input:
#       $1 (build type): kind of build to run tests for
#   Output: none
#   Return value: 0 if success
###-BEGIN-DOTESTS
dotests() {
    # Build type is available as SST_BUILD_TYPE global, if
    # needed to be selective about the tests that are run.

    # NOTE: Bamboo does a fresh checkout of code each time, so there
    # are no residuals left over from the last build. The directories
    # initialized here are ephemeral, and not kept in CM/SVN.

    #  Want to remove the external environment variables that have been added
    #  in bamboo to the LD_LIBRARY_PATH.
    #  For the tests, they should come from the sst wrapper not from bamboo.sh!
    #    May 2015 - is believed only CHDL and hybridsim tests require the
    #               SST_DEPS_INSTAL_xxxx `external element environment variables.

    #  Second parameter is compiler choice, if non-default.
    #  If it is Intel, Need a GCC library also

   echo "-- Number processors"
   if [ `uname` == "Darwin" ] ; then
       sysctl -n hw.ncpu
   else
       grep -c processor /proc/cpuinfo
   fi
   echo ' '
   echo "MR= $SST_MULTI_RANK_COUNT, MT= $SST_MULTI_THREAD_COUNT"

   ps -ef | grep omp | grep -v comp

   if [[ ${SST_TEST_WITH_NO_ELEMENTS_WRITE:+isSet} == isSet ]] ; then
       echo "#################################################### "
       echo ' '
       echo "     ENFORCING no write to elements by SQE tests"
       echo ' '
       echo "#################################################### "
       chmod -w -R $SST_ROOT/sst-elements/src/sst/elements
   fi
   echo "bamboo.sh: This directory is:"
   pwd
   echo "bamboo.sh: ls test/include"
   ls test/include
   echo "bamboo.sh: Sourcing test/include/testDefinitions.sh"
   . test/include/testDefinitions.sh
   echo "bamboo.sh: Done sourcing test/include/testDefinitions.sh"

   export JENKINS_PROJECT=`echo $WORKSPACE | awk -F'/' '{print $6}'`
   export BAMBOO_SCENARIO=$1

   echo " #####################################################"
   echo "parameter \$2 is $2  "
   echo " #####################################################"
   echo "SST_MULTI_THREAD_COUNT: ${SST_MULTI_THREAD_COUNT}"
   echo "SST_MULTI_RANK_COUNT: ${SST_MULTI_RANK_COUNT}"
    if [[ ${SST_MULTI_THREAD_COUNT:+isSet} == isSet ]] ||
       [[ ${SST_MULTI_RANK_COUNT:+isSet} == isSet ]] ; then
    #    This subroutine is in test/include/testDefinitions.sh
    #    (It is a subroutine, but testSubroutines is only sourced
    #        into test Suites, not bamboo.sh.
         multithread_multirank_patch_Suites
    fi
    #    The following is to include the map-by numa parameter
    export NUMA_PARAM=" "
    if [[ ${SST_MULTI_RANK_COUNT:+isSet} == isSet ]] && [ ${SST_MULTI_RANK_COUNT} -gt 1 ] ; then
           set_map-by_parameter
    fi
    #       Recover library path
    export LD_LIBRARY_PATH=$SAVE_LIBRARY_PATH
    export DYLD_LIBRARY_PATH=$LD_LIBRARY_PATH

    echo "     LD_LIBRARY_PATH includes:"
    echo $LD_LIBRARY_PATH | sed 's/:/\n/g'
    echo ' '

    # Initialize directory to hold testOutputs
    rm -Rf ${SST_TEST_OUTPUTS}
    mkdir -p ${SST_TEST_OUTPUTS}

    # Initialize directory to hold Bamboo-compatible XML test results
    rm -Rf ${SST_TEST_RESULTS}
    mkdir -p ${SST_TEST_RESULTS}

    # Initialize directory to hold temporary test input files
    rm -Rf ${SST_TEST_INPUTS_TEMP}
    mkdir -p ${SST_TEST_INPUTS_TEMP}

    # FOR TESTS WITHOUT CORE, WE USE THE ORIG BAMBOO TESTSUITE; OTHERWISE
    # LET THE NEW TESTFRAMEWORKS RUN, NORMALLY
    # Do we run the Macro Tests
    if [ $1 == "sst-macro_nosstcore_mac" ] ||
       [ $1 == "sst-macro_nosstcore_linux" ] ||
       [ $1 ==  sst_Macro_make_dist ] ; then

        ${SST_TEST_SUITES}/testSuite_macro.sh
        # We currently dont want to run any other tests
        return
    fi
    # FOR TESTS WITH CORE, WE SKIP ALL OTHER TESTS AND
    # LET THE NEW TESTFRAMEWORKS RUN
    if [ $1 == "sst-macro_withsstcore_mac" ] ||
       [ $1 == "sst-macro_withsstcore_linux" ] ; then

        # We currently dont want to run any other tests
        export SST_MULTI_RANK_COUNT=1
        export SST_MULTI_THREAD_COUNT=1
        return
    fi

    if [ $1 == "sst-hgcc_withsstcore_mac" ] ||
       [ $1 == "sst-hgcc_withsstcore_linux" ] ; then

        ${SST_TEST_SUITES}/testSuite_hgcc.sh
        return
    fi

##########################################################################3


    #   Enable the --output-config option in (most) tests
    #      (activated by Environment Variable)

    if [[ ${SST_TEST_OUTPUT_CONFIG:+isSet} == isSet ]] ; then
        echo ' '; echo "Generating \"--output-config\" test" ; echo ' '
        ./test/utilities/GenerateOutputConfigTest
    fi

### NOTE: $1 is set to sstmainline_config_all is set when doing a make dist test, we want to avoid this

    #
    #  Run only GPU test only
    #
    if [[ ($1 == "sstmainline_config_linux_with_cuda") || ($1 == "sstmainline_config_linux_with_cuda_no_mpi") ]]
    then
        ${SST_TEST_SUITES}/testSuite_gpgpu.sh
        return
    fi

    PATH=${PATH}:${SST_ROOT}/../sqe/test/utilities

}
###-END-DOTESTS

#-------------------------------------------------------------------------
# Function: setConvenienceVars
# Description:
#   Purpose:
#       set convenience vars
#   Input:
#       $1 (depsStr): selected dependencies
#   Output: string containing 'configure' parameters
#   Return value: none
setConvenienceVars() {
    # generate & load convenience variables
    echo "setConvenienceVars() : input = ($1), capturing to SST_deps_env.sh..."
    $SST_DEPS_BIN/sstDependencies.sh $1 queryEnv > $SST_BASE/SST_deps_env.sh
    . $SST_BASE/SST_deps_env.sh
    echo "setConvenienceVars() : SST_deps_env.sh file contents"
    echo "startfile-----"
    cat $SST_BASE/SST_deps_env.sh
    echo "endfile-------"
    echo "setConvenienceVars() : exported variables"
    export | egrep SST_DEPS_

    # Decide if we need to build core with a specific python
    if [[ ${SST_PYTHON_USER_SPECIFIED:+isSet} == isSet ]] ; then
        corebaseoptions="--prefix=$SST_CORE_INSTALL --with-python=$SST_PYTHON_CFG_EXE"
    else
        corebaseoptions="--prefix=$SST_CORE_INSTALL"
    fi

    elementsbaseoptions="--prefix=$SST_ELEMENTS_INSTALL --with-sst-core=$SST_CORE_INSTALL"
    hgccbaseoptions="--prefix=$SST_HGCC_INSTALL --with-sst-core=$SST_CORE_INSTALL --with-sst-elements=$SST_ELEMENTS_INSTALL --with-std=17 --enable-strict-tests"
    elementsbaseoptions="--prefix=$SST_ELEMENTS_INSTALL --with-sst-core=$SST_CORE_INSTALL"
    externalelementbaseoptions=""
    junobaseoptions=""
    echo "setConvenienceVars() : "
    echo "           corebaseoptions = $corebaseoptions"
    echo "       elementsbaseoptions = $elementsbaseoptions"
    echo "           hgccbaseoptions = $hgccbaseoptions"
    echo "          macrobaseoptions = $macrobaseoptions"
    echo "externalelementbaseoptions = $externalelementbaseoptions"
    echo "           junobaseoptions = $junobaseoptions"
}

# Singleton used for setting config line of a codebase when it should not be built.
NOBUILD="NOBUILD"

#-------------------------------------------------------------------------
# Function: getconfig
# Description:
#   Purpose:
#       Based on build config and architecture, generate 'configure'
#       parameters.
#   Input:
#       $1 (build configuration): name of build configuration
#       $2 (architecture): build platform architecture from uname
#       $3 (os): operating system name
#   Output: string containing 'configure' parameters
#   Return value: none
getconfig() {

    local depsStr=""
    local hgccConfigStr="${NOBUILD}"

    # Determine compilers
    local mpicc_compiler=`which mpicc`
    local mpicxx_compiler=`which mpicxx`

    if [[ ${CC:+isSet} = isSet ]]
    then
        local cc_compiler=$CC
    else
        local cc_compiler=`which gcc`
    fi

    if [[ ${CXX:+isSet} = isSet ]]
    then
        local cxx_compiler=$CXX
    else
        local cxx_compiler=`which g++`
    fi

    local cc_environment="CC=${cc_compiler} CXX=${cxx_compiler}"
    local mpi_environment="MPICC=${mpicc_compiler} MPICXX=${mpicxx_compiler}"

    # Build default dependencies: ramulator, GoblinHMCSim, DramSim3, no cuda
    # Other dependencies are loaded as modules
    local allDeps="-r default -G default -D default -A none"

    # Configure SST Elements with all dependencies except those requiring special handling. Pin is not support on Mac.

    case $1 in
        sstmainline_config|sstmainline_config_all|sstmainline_config_no_gem5)
            #-----------------------------------------------------------------
            # sstmainline_config
            #     This option used for configuring SST with supported stabledevel deps
            # sstmainline_config_all
            #     This option is used when calling bamboo a second time during a make dist test
            #-----------------------------------------------------------------
            export | egrep SST_DEPS_
            coreMiscEnv="${cc_environment} ${mpi_environment}"
            elementsMiscEnv="${cc_environment}"
            depsStr="$allDeps"
            setConvenienceVars "$depsStr"
            coreConfigStr="$corebaseoptions $coreMiscEnv"
            elementsConfigStr="$elementsbaseoptions --with-ramulator=$SST_DEPS_INSTALL_RAMULATOR --with-goblin-hmcsim=$SST_DEPS_INSTALL_GOBLIN_HMCSIM --with-dramsim3=$SST_DEPS_INSTALL_DRAMSIM3 --with-pin=$SST_DEPS_INSTALL_INTEL_PIN $elementsMiscEnv --with-otf2=$SST_DEPS_INSTALL_OTF2"
            macroConfigStr="${NOBUILD}"
            externalelementConfigStr="$externalelementbaseoptions"
            junoConfigStr="$junobaseoptions"
            ;;

        sstmainline_config_ramulator2)
            #-----------------------------------------------------------------
            # sstmainline_config_ramulator2
            #     This option used for configuring SST with ramulator2
            # sstmainline_config_all
            #     This option is used when calling bamboo a second time during a make dist test
            #-----------------------------------------------------------------
            export | egrep SST_DEPS_
            coreMiscEnv="${cc_environment} ${mpi_environment}"
            elementsMiscEnv="${cc_environment}"
            depsStr="-r none -R stabledevel -G default -D default -A none"
            setConvenienceVars "$depsStr"
            coreConfigStr="$corebaseoptions $coreMiscEnv"
            elementsConfigStr="$elementsbaseoptions --with-ramulator2=$SST_DEPS_INSTALL_RAMULATOR2 --with-goblin-hmcsim=$SST_DEPS_INSTALL_GOBLIN_HMCSIM --with-dramsim3=$SST_DEPS_INSTALL_DRAMSIM3 --with-pin=$SST_DEPS_INSTALL_INTEL_PIN $elementsMiscEnv --with-otf2=$SST_DEPS_INSTALL_OTF2"
            macroConfigStr="${NOBUILD}"
            externalelementConfigStr="$externalelementbaseoptions"
            junoConfigStr="$junobaseoptions"
            ;;

        sstmainline_coreonly_config)
            #-----------------------------------------------------------------
            # sstmainline_coreonly_config
            #     This option used for configuring SST with supported stabledevel deps
            #-----------------------------------------------------------------
            export | egrep SST_DEPS_
            coreMiscEnv="${cc_environment} ${mpi_environment}"
            elementsMiscEnv="${cc_environment}"
            depsStr="-r none" # Dependencies only needed for elements
            setConvenienceVars "$depsStr"
            coreConfigStr="$corebaseoptions $coreMiscEnv"
            elementsConfigStr="${NOBUILD}"
            macroConfigStr="${NOBUILD}"
            externalelementConfigStr="${NOBUILD}"
            junoConfigStr="${NOBUILD}"
            ;;

        sstmainline_coreonly_config_no_mpi)
            #-----------------------------------------------------------------
            # sstmainline_coreonly_config
            #     This option used for configuring SST with supported stabledevel deps
            #-----------------------------------------------------------------
            if [[ ${MPIHOME:+isSet} == isSet ]] ; then
                echo ' ' ; echo " Test is flawed!  MPI module is loaded!" ; echo ' '
                exit 1
            fi
            export | egrep SST_DEPS_
            coreMiscEnv="${cc_environment}"
            elementsMiscEnv="${cc_environment}"
            depsStr="-r none" # Dependencies only needed for elements
            setConvenienceVars "$depsStr"
            coreConfigStr="$corebaseoptions $coreMiscEnv --disable-mpi"
            elementsConfigStr="${NOBUILD}"
            macroConfigStr="${NOBUILD}"
            externalelementConfigStr="${NOBUILD}"
            junoConfigStr="${NOBUILD}"
            ;;

        sstmainline_config_linux_with_cuda)
            #-----------------------------------------------------------------
            # sstmainline_config_linux_with_cuda
            #     This option used for configuring SST with supported stabledevel deps,
            #     Intel PIN, Ariel, and Cuda
            #-----------------------------------------------------------------
            export | egrep SST_DEPS_
            export SST_WITH_CUDA=1
            coreMiscEnv="${cc_environment} ${mpi_environment}"
            elementsMiscEnv="${cc_environment}"
            depsStr="-r default -G default -D default -A 1.1"
            setConvenienceVars "$depsStr"
            coreConfigStr="$corebaseoptions $coreMiscEnv --disable-mem-pools"
            elementsConfigStr="$elementsbaseoptions --with-cuda=$CUDA_ROOT --with-gpgpusim=$SST_DEPS_INSTALL_GPGPUSIM --with-ramulator=$SST_DEPS_INSTALL_RAMULATOR --with-goblin-hmcsim=$SST_DEPS_INSTALL_GOBLIN_HMCSIM --with-dramsim3=$SST_DEPS_INSTALL_DRAMSIM3 --with-pin=$SST_DEPS_INSTALL_INTEL_PIN $elementsMiscEnv --with-otf2=$SST_DEPS_INSTALL_OTF2"
            macroConfigStr="${NOBUILD}"
            externalelementConfigStr="$externalelementbaseoptions"
            junoConfigStr="$junobaseoptions"
            # Must Setup the GPGPUSIM Environment
            echo "SETUP THE GPGPUSIM ENVIRONMENT"
            echo "==== ENV BEFORE GPGPUSIM ENV SETUP ==="
            env|sort
            echo ". ${SST_DEPS_INSTALL_GPGPUSIM}/setup_environment"
            . ${SST_DEPS_INSTALL_GPGPUSIM}/setup_environment
            echo "==== ENV AFTER  GPGPUSIM ENV SETUP ==="
            env|sort
            ;;
        sstmainline_config_linux_with_cuda_no_mpi)
            #-----------------------------------------------------------------
            # sstmainline_config_linux_with_cuda_no_mpi
            #     This option used for configuring SST with supported stabledevel deps,
            #     Intel PIN, Ariel, and Cuda
            #-----------------------------------------------------------------
            if [[ ${MPIHOME:+isSet} == isSet ]] ; then
                echo ' ' ; echo " Test is flawed!  MPI module is loaded!" ; echo ' '
                exit 1
            fi
            export | egrep SST_DEPS_
            coreMiscEnv="${cc_environment}"
            elementsMiscEnv="${cc_environment}"
            depsStr="-r default -G default -D default -A 1.1"
            setConvenienceVars "$depsStr"
            coreConfigStr="$corebaseoptions $coreMiscEnv --disable-mem-pools --disable-mpi"
            elementsConfigStr="$elementsbaseoptions --with-cuda=$CUDA_ROOT --with-gpgpusim=$SST_DEPS_INSTALL_GPGPUSIM --with-ramulator=$SST_DEPS_INSTALL_RAMULATOR --with-goblin-hmcsim=$SST_DEPS_INSTALL_GOBLIN_HMCSIM --with-dramsim3=$SST_DEPS_INSTALL_DRAMSIM3 --with-pin=$SST_DEPS_INSTALL_INTEL_PIN $elementsMiscEnv --with-otf2=$SST_DEPS_INSTALL_OTF2"
            macroConfigStr="${NOBUILD}"
            externalelementConfigStr="${NOBUILD}"
            junoConfigStr="${NOBUILD}"
            # Must Setup the GPGPUSIM Environment
            echo "SETUP THE GPGPUSIM ENVIRONMENT"
            echo "==== ENV BEFORE GPGPUSIM ENV SETUP ==="
            env|sort
            echo ". ${SST_DEPS_INSTALL_GPGPUSIM}/setup_environment"
            . ${SST_DEPS_INSTALL_GPGPUSIM}/setup_environment
            echo "==== ENV AFTER  GPGPUSIM ENV SETUP ==="
            env|sort
            ;;

        sstmainline_config_no_mpi)
            #-----------------------------------------------------------------
            # sstmainline_config
            #     This option used for configuring SST with MPI disabled
            #-----------------------------------------------------------------
            if [[ ${MPIHOME:+isSet} == isSet ]] ; then
                echo ' ' ; echo " Test is flawed!  MPI module is loaded!" ; echo ' '
                exit 1
            fi
            export | egrep SST_DEPS_
            coreMiscEnv="${cc_environment}"
            elementsMiscEnv="${cc_environment}"
            depsStr="$allDeps"
            setConvenienceVars "$depsStr"
            coreConfigStr="$corebaseoptions $coreMiscEnv --disable-mpi"
            elementsConfigStr="$elementsbaseoptions --with-ramulator=$SST_DEPS_INSTALL_RAMULATOR --with-goblin-hmcsim=$SST_DEPS_INSTALL_GOBLIN_HMCSIM --with-dramsim3=$SST_DEPS_INSTALL_DRAMSIM3 --with-pin=$SST_DEPS_INSTALL_INTEL_PIN $elementsMiscEnv --with-otf2=$SST_DEPS_INSTALL_OTF2"
            macroConfigStr="${NOBUILD}"
            externalelementConfigStr="$externalelementbaseoptions"
            junoConfigStr="$junobaseoptions"
            ;;

        sstmainline_config_clang_core_only)
            #-----------------------------------------------------------------
            # sstmainline_config_clang_core_only
            #     This option used for configuring SST with no deps to build the core with clang
            #-----------------------------------------------------------------
            depsStr="-r none"
            setConvenienceVars "$depsStr"
            coreConfigStr="$corebaseoptions"
            elementsConfigStr="$elementsbaseoptions"
            macroConfigStr="${NOBUILD}"
            externalelementConfigStr="$externalelementbaseoptions"
            junoConfigStr="$junobaseoptions"
            ;;
        sstmainline_config_macosx_no_gem5)
            #-----------------------------------------------------------------
            # sstmainline_config_macosx_no_gem5
            #     This option used for configuring SST with supported stabledevel deps
            #-----------------------------------------------------------------
            export | egrep SST_DEPS_
            coreMiscEnv="${cc_environment} ${mpi_environment}"
            elementsMiscEnv="${cc_environment}"
            depsStr="$allDeps"
            setConvenienceVars "$depsStr"
            coreConfigStr="$corebaseoptions $coreMiscEnv"
            elementsConfigStr="$elementsbaseoptions --with-ramulator=$SST_DEPS_INSTALL_RAMULATOR --with-goblin-hmcsim=$SST_DEPS_INSTALL_GOBLIN_HMCSIM --with-dramsim3=$SST_DEPS_INSTALL_DRAMSIM3 $elementsMiscEnv"
            macroConfigStr="${NOBUILD}"
            externalelementConfigStr="$externalelementbaseoptions"
            junoConfigStr="$junobaseoptions"
            ;;

        sst-macro_withsstcore_mac)
            #-----------------------------------------------------------------
            # macro_withsstcore
            #     This option used for configuring sst-core and sst-macro
            #     NOTE: sst-macro is built with sst-core integration
            #-----------------------------------------------------------------
            export | egrep SST_DEPS_
            miscEnv="${cc_environment} ${mpi_environment}"
            depsStr="-r none"
            setConvenienceVars "$depsStr"
            coreConfigStr="$corebaseoptions"
            elementsConfigStr="${NOBUILD}"
            macroConfigStr="--prefix=$SST_MACRO_INSTALL CC=`which clang` CXX=`which clang++` --with-pth=$PTH_HOME --disable-regex --with-sst-core=$SST_CORE_INSTALL"
            externalelementConfigStr="${NOBUILD}"
            junoConfigStr="${NOBUILD}"
            ;;

        sst-macro_nosstcore_mac)
            #-----------------------------------------------------------------
            # macro_nosstcore
            #     This option used for configuring sst-core and sst-macro
            #     NOTE: sst-macro is NOT built with sst-core integration (using standalone integration)
            #-----------------------------------------------------------------
            export | egrep SST_DEPS_
            miscEnv="${cc_environment} ${mpi_environment}"
            depsStr="-r none"
            setConvenienceVars "$depsStr"
            coreConfigStr="${NOBUILD}"
            elementsConfigStr="${NOBUILD}"
            macroConfigStr="--prefix=$SST_MACRO_INSTALL CC=`which clang` CXX=`which clang++` --with-pth=$PTH_HOME --disable-regex"
            externalelementConfigStr="${NOBUILD}"
            junoConfigStr="${NOBUILD}"
            ;;

        sst-macro_withsstcore_linux)
            #-----------------------------------------------------------------
            # macro_withsstcore
            #     This option used for configuring sst-core and sst-macro
            #     NOTE: sst-macro is built with sst-core integration
            #-----------------------------------------------------------------
            export | egrep SST_DEPS_
            miscEnv="${cc_environment} ${mpi_environment}"
            depsStr="-r none"
            setConvenienceVars "$depsStr"
            coreConfigStr="$corebaseoptions"
            elementsConfigStr="${NOBUILD}"
            macroConfigStr="--prefix=$SST_MACRO_INSTALL CC=`which gcc` CXX=`which g++` --disable-regex --disable-unordered-containers --with-sst-core=$SST_CORE_INSTALL"
            externalelementConfigStr="${NOBUILD}"
            junoConfigStr="${NOBUILD}"
            ;;

        sst-macro_nosstcore_linux)
            #-----------------------------------------------------------------
            # macro_nosstcore
            #     This option used for configuring sst-core and sst-macro
            #     NOTE: sst-macro is NOT built with sst-core integration (using standalone integration)
            #-----------------------------------------------------------------
            export | egrep SST_DEPS_
            miscEnv="${cc_environment} ${mpi_environment}"
            depsStr="-r none"
            setConvenienceVars "$depsStr"
            coreConfigStr="${NOBUILD}"
            elementsConfigStr="${NOBUILD}"
            macroConfigStr="--prefix=$SST_MACRO_INSTALL CC=`which gcc` CXX=`which g++` --disable-regex --disable-unordered-containers"
            externalelementConfigStr="${NOBUILD}"
            junoConfigStr="${NOBUILD}"
            ;;

        sst-hgcc_withsstcore_mac)
            #-----------------------------------------------------------------
            # hgcc_withsstcore
            #     Build sst-core, sst-elements, and sst-hgcc with LLVM/libTooling.
            #     MV2 tests are intentionally excluded from this scenario.
            #-----------------------------------------------------------------
            export | egrep SST_DEPS_
            depsStr="-r none"
            setConvenienceVars "$depsStr"
            coreConfigStr="$corebaseoptions"
            elementsConfigStr="$elementsbaseoptions"
            macroConfigStr="${NOBUILD}"
            if [[ -z "${LLVM_ROOT}" ]]; then
                LLVM_ROOT="$(brew --prefix llvm 2>/dev/null || echo /opt/homebrew/opt/llvm)"
            fi
            export LLVM_ROOT
            export PATH="${LLVM_ROOT}/bin:${PATH}"
            export FILECHECK="${FILECHECK:-${LLVM_ROOT}/bin/FileCheck}"
            if command -v xcrun >/dev/null 2>&1; then
                export SDKROOT="${SDKROOT:-$(xcrun --sdk macosx --show-sdk-path)}"
            fi
            hgccConfigStr="$hgccbaseoptions --with-clang=$LLVM_ROOT CC=`which clang` CXX=`which clang++`"
            externalelementConfigStr="${NOBUILD}"
            junoConfigStr="${NOBUILD}"
            ;;

        sst-hgcc_withsstcore_linux)
            #-----------------------------------------------------------------
            # hgcc_withsstcore
            #     Build sst-core, sst-elements, and sst-hgcc with LLVM/libTooling.
            #     MV2 tests are intentionally excluded from this scenario.
            #-----------------------------------------------------------------
            export | egrep SST_DEPS_
            depsStr="-r none"
            setConvenienceVars "$depsStr"
            coreConfigStr="$corebaseoptions"
            elementsConfigStr="$elementsbaseoptions"
            macroConfigStr="${NOBUILD}"
            if [[ -z "${LLVM_ROOT}" ]]; then
                if command -v llvm-config >/dev/null 2>&1; then
                    LLVM_ROOT="$(dirname "$(dirname "$(command -v llvm-config)")")"
                else
                    LLVM_ROOT="/usr/lib/llvm-22"
                fi
            fi
            export LLVM_ROOT
            export PATH="${LLVM_ROOT}/bin:${PATH}"
            export FILECHECK="${FILECHECK:-${LLVM_ROOT}/bin/FileCheck}"
            hgccConfigStr="$hgccbaseoptions --with-clang=$LLVM_ROOT CC=`which gcc` CXX=`which g++`"
            externalelementConfigStr="${NOBUILD}"
            junoConfigStr="${NOBUILD}"
            ;;

        sst_Macro_make_dist)
            #-----------------------------------------------------------------
            # sst_Macro_make_dist
            #      Do a "make dist"  (creating a tar file.)
            #      Then,  untar the created tar-file.
            #      Invoke bamboo.sh, (this file), to build sst from the tar.
            #            Yes, bamboo invoked from bamboo.
            #      Finally, run tests to validate the created sst.
            #-----------------------------------------------------------------
            depsStr="-r none"
            setConvenienceVars "$depsStr"
            coreConfigStr="$corebaseoptions"
            elementsConfigStr="${NOBUILD}"
            macroConfigStr="--prefix=$SST_MACRO_INSTALL CC=`which gcc` CXX=`which g++` --disable-regex --disable-unordered-containers --with-sst-core=$SST_CORE_INSTALL"
            externalelementConfigStr="${NOBUILD}"
            junoConfigStr="${NOBUILD}"
            ;;

        sstmainline_config_make_dist_test)
            #-----------------------------------------------------------------
            # sstmainline_config_make_dist_test
            #      Do a "make dist"  (creating a tar file.)
            #      Then,  untar the created tar-file.
            #      Invoke bamboo.sh, (this file), to build sst from the tar.
            #            Yes, bamboo invoked from bamboo.
            #      Finally, run tests to validate the created sst.
            #-----------------------------------------------------------------
            depsStr="-r none"
            setConvenienceVars "$depsStr"
            coreConfigStr="$corebaseoptions"
            elementsConfigStr="$elementsbaseoptions"
            macroConfigStr="${NOBUILD}"
            externalelementConfigStr="$externalelementbaseoptions"
            junoConfigStr="$junobaseoptions"
            ;;

        sstmainline_config_core_make_dist_test)
            #-----------------------------------------------------------------
            # sstmainline_config_core_make_dist_test
            #      Do a "make dist"  (creating a tar file.)
            #      Then,  untar the created tar-file.
            #      Invoke bamboo.sh, (this file), to build sst from the tar.
            #            Yes, bamboo invoked from bamboo.
            #      Finally, run tests to validate the created sst.
            #-----------------------------------------------------------------
            depsStr="-r none"
            setConvenienceVars "$depsStr"
            coreConfigStr="$corebaseoptions"
            elementsConfigStr="${NOBUILD}"
            macroConfigStr="${NOBUILD}"
            externalelementConfigStr="${NOBUILD}"
            junoConfigStr="${NOBUILD}"
            ;;

        *)
            echo ' ' ; echo "Unrecognized Scenario,  This is an error in the bamboo code"
            echo " UNRECOGNIZED:   ${1}"
            exit 1
            ;;
    esac

    export SST_SELECTED_DEPS="$depsStr"
    export SST_SELECTED_CORE_CONFIG="$coreConfigStr"
    export SST_SELECTED_ELEMENTS_CONFIG="$elementsConfigStr"
    export SST_SELECTED_MACRO_CONFIG="$macroConfigStr"
    export SST_SELECTED_HGCC_CONFIG="$hgccConfigStr"
    export SST_SELECTED_EXTERNALELEMENT_CONFIG="$externalelementConfigStr"
    export SST_SELECTED_JUNO_CONFIG="$junoConfigStr"


   if [[ ${SST_CORE_PREVIEW:+isSet} == isSet ]] ; then
      export SST_SELECTED_CORE_CONFIG="${SST_SELECTED_CORE_CONFIG} --enable-preview-build"
   fi
}

set_up_environment_modules() {
    # For some reason, .bashrc is not being run prior to
    # this script. Kludge initialization of modules.

    echo "Attempt to initialize the modules utility"

    locations=(/etc/profile.modules /etc/profile.d/modules.sh /opt/homebrew/opt/lmod/init/profile /usr/share/lmod/lmod/init/profile)

    for location in "${locations[@]}"; do
        if [ -r "${location}" ]; then
            # shellcheck disable=SC1090
            source "${location}"
            echo "bamboo.sh: loaded ${location}"
        fi
    done

    echo "Testing modules utility via ModuleEx..."
    echo "ModuleEx avail"
    ModuleEx avail >& /dev/null
    if [ $? -ne 0 ] ; then
        echo " ModuleEx avail Failed"
        exit 1
    fi
}

#-------------------------------------------------------------------------
# Function: linuxSetMPI
# Description:
#   Purpose: Performs selection and loading of Bost and MPI modules
#            for Linux
#   Input:
#      $1 - Bamboo Project
#      $2 - mpi request
#      $3   compiler (optional)
#   Output:
#   Return value:
linuxSetMPI() {

    set_up_environment_modules

   # build MPI selector
   if [[ "$2" =~ openmpi.* ]]
   then
       mpiStr="ompi-"$(expr "$2" : '.*openmpi-\([0-9]\(\.[0-9][0-9]*\)*\)')
   else
       mpiStr=${2}
   fi

   if [[ "${compiler}" == "default" ]]
   then
       desiredMPI="${2}"
   else
       desiredMPI="${2}_${4}"
       # load non-default compiler
       if   [[ "$3" =~ gcc.* ]]
       then
           ModuleEx load gcc/${4}
           echo "LOADED gcc/${4} compiler"
       elif [[ "$3" =~ intel.* ]]
       then
           ModuleEx load intel/${4}
           echo "LOADED intel/${4} compiler"
       fi
   fi

   echo "CHECK:  \$2: ${2}"
   echo "CHECK:  \$3: ${3}"
   echo "CHECK:  \$desiredMPI: ${desiredMPI}"
   gcc --version 2>&1 | grep ^g

   # load ccache
   echo "Try loading ccache/ccache-4.12"
   if ModuleEx load ccache/ccache-4.12; then
       echo "ccache module loaded"
   fi

   # Unconditionally set these as some test platforms have a system ccache
   export CCACHE_MAXSIZE=10G
   export CCACHE_NOHASHDIR=1
   export CCACHE_NODIRECT=1
   # specify OMPI compiler wrappers so we caputure the build for ccache
   export OMPI_CC=gcc
   export OMPI_CXX=g++

   # load MPI
   ModuleEx unload mpi # unload any default to avoid conflict error
   case $2 in
       none)
           echo "MPI requested as \"none\".    No MPI loaded"
           ;;
       *)
           echo "Try loading MPI module as-is: ${desiredMPI}"
           if ModuleEx load "${desiredMPI}"; then
               return 0
           fi
           # Not successful, try something else...
           echo "Try loading mpi/${desiredMPI}"
           if ! ModuleEx load "mpi/${desiredMPI}"
           then
               exit 1
           fi
           ;;
    esac
}


#-------------------------------------------------------------------------
# Function: ldModules_MacOS_Clang
# Description:
#   Purpose: Performs selection and loading of MPI and
#            other compiler specific modules for MacOS
#   Parameters:   name of Clang compiler such as (clang-700.1.76)
#                 Also need $2 passed along

ldModules_MacOS_Clang() {
    local ClangVersion=$1            #   example "clang-700.0.72" $2

    # Use MPI built with CLANG from Xcode
    ModuleEx unload mpi

    # Load other modules for $ClangVersion
    # PTH 2.0.7
    echo "bamboo.sh: Load PTH 2.0.7"
    ModuleEx load pth/pth-2.0.7

    # load MPI
    echo " ****** Loading MPI ********"
    echo "Request (\$2) is ${2}"
    case $2 in
        ompi_default)
            echo "OpenMPI 4.0.5 selected"
            ModuleEx add mpi/openmpi-4.0.5_$ClangVersion
            ;;
        none)
            echo  "No MPI loaded as requested"
            ;;
        *)
            echo "User Defined MPI request"
            echo "MPI option, loading users mpi/$2"
            ModuleEx load mpi/$2_$ClangVersion 2>catch.err
            if [ -s catch.err ]
            then
                cat catch.err
                exit 0
            fi
            ;;
    esac

    export CC="$(command -v clang)"
    export CXX="$(command -v clang++)"
    echo "    Modules loaded"
    ModuleEx list
    $CC --version
}

#-------------------------------------------------------------------------
# Function: darwinSetMPI
# Description:
#   Purpose: Performs selection and loading of MPI modules
#            for MacOS
#   Input:
#   Output:
#   Return value:
darwinSetMPI() {
    # Obtain Mac OS version (works only on MacOS!!!)
    macosVersionFull=`sw_vers -productVersion`
    echo "  ******************* macosVersionFull= $macosVersionFull "
    ###    macosVersion=${macosVersionFull%.*}
    macosVersion=`echo ${macosVersionFull} | awk -F. '{print $1 "." $2 }'`
    echo "  ******************* macosVersion= $macosVersion "

    # macports or hybrid clang/macports
    PATH="/opt/local/bin:/usr/local/bin:$PATH"
    export PATH

    # Point to aclocal per instructions from sourceforge on MacOSX installation
    export ACLOCAL_FLAGS="-I/opt/local/share/aclocal $ACLOCAL_FLAGS"
    echo "ACLOCAL_FLAGS=${ACLOCAL_FLAGS}"

    set_up_environment_modules

    # Initialize modules for Jenkins (taken from $HOME/.bashrc on Mac)
    echo "bamboo.sh: Loading Modules for MacOSX"
    ldModules_MacOS_Clang $compiler $2  # any Xcode

    echo "bamboo.sh: MacOS build."
    echo "bamboo.sh:   MPI = $2"
}

#-------------------------------------------------------------------------
# Function: setUPforMakeDisttest
# Description:
#   Purpose: Unpack the make-dist tars and set the environment for testing
#
#   Input:
#   Output:
#   Return value:
setUPforMakeDisttest() {
    echo "Setting up to build from the tars created by make dist"
    echo "---   PWD $LINENO  `pwd`"           ## Original trunk

    LOC_OF_TAR=""
    if [[ ${SST_BUILDOUTOFSOURCE:+isSet} == isSet ]] ; then
        LOC_OF_TAR="-builddir"
    fi
    cd ${SST_ROOT}/sst-core${LOC_OF_TAR}
    echo "---   $LINENO  PWD $LINENO  `pwd`"
    ls
    Package=`ls| grep 'sst.*tar.gz' | awk -F'.tar' '{print $1}'`
    echo  PACKAGE is $Package
    tarName=${Package}.tar.gz
    ls $tarName
    if [ $? != 0 ] ; then
        ls
        echo "Can NOT find CORE Tar File $Package .tar.gz"
        exit 1
    fi
    mkdir -p $SST_ROOT/distTestDir/trunk
    cd $SST_ROOT/distTestDir/trunk
    mv $SST_ROOT/sst-core${LOC_OF_TAR}/$tarName .
    if [ $? -ne 0 ] ; then
        echo "Move failed  \$SST_ROOT/$tarName to ."
    fi
    rm -rf $SST_ROOT/sst-core
    echo "   Untar the created file, $tarName"
    echo "---   PWD $LINENO  `pwd`"
    tar xzf $tarName
    if [ $? -ne 0 ] ; then
        echo "Untar of $tarName failed"
    fi
    echo ' ' ; echo "--------   going to do the core move"
    echo PWD $LINENO is `pwd`
    mv $Package sst-core
    echo "             ---------------------- done with core ------"
############## JVD ################################################
    echo "$LINENO test for sstmainline_config_make_dist_test "
    if  [ $1 ==  sstmainline_config_make_dist_test ] ; then
#                          ELEMENTS
#         May 17, 2016    file name is sst-elements-library-devel.tar.gz
         cd $SST_ROOT/sst-elements${LOC_OF_TAR}
         echo "---   PWD $LINENO  `pwd`"
         Package=`ls| grep 'sst-.*tar.gz' | awk -F'.tar' '{print $1}'`
         echo  PACKAGE is $Package
         tarName=${Package}.tar.gz
         ls $tarName
         if [ $? != 0 ] ; then
             ls
             echo "Can NOT find ELEMENTS Tar File $Package .tar.gz"
         fi
         cd $SST_ROOT/distTestDir/trunk
         echo PWD $LINENO is `pwd`
         echo going to move the elements tar to here.

         mv $SST_ROOT/sst-elements${LOC_OF_TAR}/$tarName .
         if [ $? -ne 0 ] ; then
              echo "Move failed  \$SST_ROOT/$tarName to ."
         fi
         echo "   Untar the created file, $tarName"
         tar xzf $tarName
         if [ $? -ne 0 ] ; then
              echo "Untar of $tarName failed"
         fi
         echo "---   PWD $LINENO  `pwd`"
         mv $Package sst-elements
    echo "$LINENO   END of Non Macro segment (else follows)"
############### JVD  ###################################################

     fi

     if  [ $1 ==  sst_Macro_make_dist ] ; then

        echo "$LINENO -- Begin Macro section"
        echo PWD $LINENO `pwd`
        ls
        # MACRO
        cd $SST_ROOT/sst-macro${LOC_OF_TAR}
        echo "---   PWD $LINENO  `pwd`"
        ls
        Package=`ls| grep 'sst.*tar.gz' | awk -F'.tar' '{print $1}'`
        echo  PACKAGE is $Package
        tarName=${Package}.tar.gz
        ls $tarName
        if [ $? != 0 ] ; then
            echo " PWD $LINENO   `pwd`"
            ls
            echo Can NOT find Tar File $Package .tar.gz
            exit 1
        fi
        cd $SST_ROOT/distTestDir/trunk
        mv $SST_ROOT/sst-macro${LOC_OF_TAR}/$tarName .
        if [ $? -ne 0 ] ; then
            echo "Move failed  \$SST_ROOT/$tarName to ."
            exit 1
        fi
        echo "   Untar the created file, $tarName"
        tar xzf $tarName
        if [ $? -ne 0 ] ; then
            echo "Untar of $tarName failed"
            exit 1
        fi
        echo "---   PWD $LINENO  `pwd`"
        mv $Package sst-macro
    fi
############  JVD  ##################################################################
    echo "  ---- This is make dist code, but not for Macro,  line = $LINENO"
    if  [ $1 ==  sstmainline_config_make_dist_test ] ; then
        # Move the REFERENCE File pointer
        export SST_REFERENCE_ELEMENTS=$SST_ROOT/distTestDir/trunk/sst-elements/src/sst/elements
        echo "SST_REFERENCE_ELEMENTS = $SST_REFERENCE_ELEMENTS"

        popd
        rm -rf $SST_ROOT/sst-elements
########### JVD   #############################################################
        echo "===============   MOVE IN THE EXTERNAL ELEMENT & JUNO =========="
        echo " PWD $LINENO=`pwd` "
        mv $SST_ROOT/sst-external-element .
        mv $SST_ROOT/juno .
    fi
    echo "---   PWD $LINENO  `pwd`"

    echo "=============================="
    echo "Move in items not in the trunk, that are need for the bamboo build and test"

    echo "####################################################################"
    echo ' '
    echo "---   PWD $LINENO  `pwd`"
    echo  "   We are in distTestDir/trunk"
    cp  $SST_ROOT/../sqe/buildsys/bamboo.sh .
    if [ -e ./deps ] ; then
        cp -r $SST_ROOT/deps/bin ./deps       ## the deps scripts
        cp -r $SST_ROOT/deps/include ./deps          ## the deps scripts
        cp -r $SST_ROOT/deps/patches ./deps          ## the deps scripts
    else
        cp -r $SST_ROOT/deps .          ## the deps scripts
    fi
     if [ ! -e ./deps/bin ] ; then
         echo " FAILED  FAILED FAILED FAILED FAILED FAILED FAILED"
         echo SST_ROOT = $SST_ROOT
         ls $SST_ROOT/deps
         echo " FAILED  FAILED FAILED FAILED FAILED FAILED FAILED"
         exit
     fi
     if [[ $buildtype == "sst_Macro_make_dist" ]] ; then
         echo " Macro make dist:  There is no sst-elements directory "
     else
         echo "                   List the directories in sst-elements/src/sst/elements"
         ls sst-elements/src/sst/elements
     fi
     echo ' '

     ln -s ../../test              ## the subtree of tests
     echo " ----  The subttees of test  --- "
     ls -l
     echo SST_INSTALL_DEPS =  $SST_INSTALL_DEPS
        ## pristine is not at the same relative depth on Jenkins as it is for me.
     echo "  Find pristine"
     if [ $SST_BASE == "/home/jwilso" ] ; then
         PRISTINE="/home/jwilso/sstDeps/src/pristine"
     else
         find $SST_BASE -name pristine
         PRISTINE=`find $SST_BASE -name pristine`
     fi
     echo "\$PRISTINE = $PRISTINE"
     ls $PRISTINE/*
     if [[ $? != 0 ]] ; then
         echo " Failed to find pristine "
         exit 1
     fi
     export SST_BASE=$SST_ROOT
     export SST_DEPS_USER_DIR=$SST_ROOT
     export SST_DEPS_USER_MODE=1
     export SST_INSTALL_DEPS=$SST_BASE/local
     mkdir -p ../../sstDeps/src
     pushd ../../sstDeps/src
     ln -s $PRISTINE .
     ls -l pristine
     popd
     echo "           ------ verify the file removal"
     pwd
     ls
     #       Why did we copy bamboo.sh and deps, but link test ????
     pushd ../../       # Back to orginal trunk
     ls | awk '{print "rm -rf " $1}' | grep -v -e deps -e distTestDir -e test -e sstDeps > rm-extra
     echo "---   PWD $LINENO  `pwd`"
     echo "       LIST THE EXTRA FILES to be removed"
     cat rm-extra
     . ./rm-extra
     ls
     popd

     echo SST_DEPS_USER_DIR= $SST_DEPS_USER_DIR

     ### RENAME THE CONFIG TEST TO SOMETHING ELSE SO WHEN BAMBOO IS CALLED AGAIN,
     ### IT BUILDS THE EXTRACTED DISTRIBTUION AND TESTS NORMALLY.
     if [ $buildtype == "sstmainline_config_make_dist_test" ] ; then
         distScenario="sstmainline_config_all"
     elif [ $buildtype == "sstmainline_config_core_make_dist_test" ] ; then
         distScenario="sstmainline_coreonly_config"
     elif [ $buildtype == "sst_Macro_make_dist" ] ; then
         distScenario="sst-macro_withsstcore_linux"
     else
         distScenario="sstmainline_config_no_gem5"
     fi

     echo "---   PWD $LINENO  `pwd`"
     cd $SST_ROOT/distTestDir/trunk
     # unlike regular test, make dist does move bamboo to trunk
              ##  Here is the bamboo invocation within bamboo
     echo "         INVOKE bamboo for the build from the dist tar"
     ./bamboo.sh $distScenario $SST_DIST_MPI $_UNUSED $SST_DIST_PARAM4 $SST_DIST_CUDA $SST_DIST_PYTHON
     retval=$?
     echo "         Returned from bamboo.sh $retval"
     if [ $retval != 0 ] ; then
         echo "bamboo build reports failure  retval = $reval"
         exit 1
     fi
}         #### End of setUPforMakeDistest  ####

print_and_dump_loc() {
    local loc="${1}"
    if [[ -r "${loc}" ]]; then
        echo "cat ${loc}"
        cat "${loc}"
    else
        echo "not found: ${loc}"
    fi
}

config_and_build() {
    local repo_name="$1"
    local selected_config="$2"
    local install_dir="$3"
    local source_dir="$4"
    local conf_script_name="$5"

    if [[ "${selected_config}" == "${NOBUILD}" ]]
    then
        echo "============== ${repo_name} - NO BUILD REQUIRED ==============="
    else
        echo "==================== Building ${repo_name} ===================="

        echo "++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
        echo ' '
        echo "bamboo.sh: running \"${conf_script_name}.sh\" on ${repo_name}..."
        echo ' '
        echo "++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"

        echo "NOTE: ${conf_script_name} Must be run in ${repo_name} Source Dir to create configuration file"
        echo "pushd ${source_dir}"
        pushd "${source_dir}"
        ls -l
        echo "=== Running ${conf_script_name}.sh ==="

        ./${conf_script_name}.sh
        retval=$?
        if [ $retval -ne 0 ]
        then
            return $retval
        fi

        echo "Done with ${conf_script_name}"
        pwd
        ls -ltrd * | tail -20
        echo "popd"
        popd
        ls -l

        echo "++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
        echo ' '
        echo "bamboo.sh: ${conf_script_name} on ${repo_name} complete without error"
        echo ' '
        echo "++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
        echo " "

        # Check to see if we are supposed to build out of the source
        if [[ ${SST_BUILDOUTOFSOURCE:+isSet} == isSet ]] ; then
            echo "NOTICE: BUILDING ${repo_name} OUT OF SOURCE DIR"
            echo "Starting Dir = $(pwd)"
            echo "mkdir ./${repo_name}-builddir"
            mkdir ./${repo_name}-builddir
            echo "pushd ${repo_name}-builddir"
            pushd "${repo_name}-builddir"
            ls -l
            sourcedir="../${repo_name}"
        else
            echo "NOTICE: BUILDING ${repo_name} IN SOURCE DIR"
            echo "Starting Dir = $(pwd)"
            echo "pushd ${source_dir}"
            pushd "${source_dir}"
            ls -l
            sourcedir="."
        fi

        echo "++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
        echo ' '
        echo "bamboo.sh: running \"configure\" on ${repo_name}..."
        echo ' '
        echo "++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
        echo "bamboo.sh: config args = ${selected_config}"

        echo "=== Running ${sourcedir}/configure <config args> ==="
        echo " resourcedir is ${sourcedir}"
        # shellcheck disable=SC2086
        "${sourcedir}/configure" ${selected_config}
        retval=$?
        if [ $retval -ne 0 ]
        then
            echo "bamboo.sh: Uh oh. Something went wrong during configure of ${repo_name}.  Dumping config.log"
            echo "--------------------dump of config.log--------------------"
            sed -e 's/^/#dump /' ./config.log
            echo "--------------------dump of config.log--------------------"
            return $retval
        fi
        echo ' '
        echo "bamboo.sh: configure on ${repo_name} complete without error"
        echo ' '
        echo "++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
        echo " "
        pwd

        echo "at this time \$buildtype is $buildtype"
        if [[ $buildtype == *make_dist* ]] ; then
            echo "+++++++++++++++++++++++++++++++++++++++++++++++++++ makeDist"
            echo ' '
            echo "bamboo.sh: make dist on ${repo_name}"
            echo ' '
            echo "+++++++++++++++++++++++++++++++++++++++++++++++++++ makeDist"
            make dist
            retval=$?
            if [ $retval -ne 0 ]
            then
                return $retval
            fi
            echo "+++++++++++++++++++++++++++++++++++++++++++++++++++ makeDist"
            echo ' '
            echo "bamboo.sh: make dist on ${repo_name} is complete without error"
            pwd
            ls | grep tar
            echo ' '
            echo "+++++++++++++++++++++++++++++++++++++++++++++++++++ makeDist"
            echo ' '
            echo "bamboo.sh: After make dist on ${repo_name} do the make install "
            echo ' '
            echo "+++++++++++++++++++++++++++++++++++++++++++++++++++ makeDist"
            # Dependents of core need core to be installed no matter what, so
            # continue the rest of the build process for core.  Otherwise, we
            # can have an early return.
            #
            # macro also continues no matter what?
            if [[ "${repo_name}" == "sst-elements" ]]; then
                echo "popd"
                popd
                return $retval
            fi
        fi

        echo "++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
        echo ' '
        echo "bamboo.sh: make on ${repo_name}"
        echo ' '
        echo "++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"

        echo "=== Running make -j4 all ==="
        make -j4 all
        retval=$?
        if [ $retval -ne 0 ]
        then
            return $retval
        fi

        echo "++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
        echo ' '
        echo "bamboo.sh: make on ${repo_name} complete without error"
        echo ' '
        echo "++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
        echo " "

        echo "++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
        echo ' '
        echo "bamboo.sh: make install on ${repo_name}"
        echo ' '
        echo "++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"

        echo "=== Running make -j4 install ==="
        make -j4 install
        retval=$?
        if [ $retval -ne 0 ]
        then
            return $retval
        fi

        if [[ "${repo_name}" != "sst-macro" ]]; then
            echo "++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
            echo ' '
            echo "bamboo.sh: make clean on ${repo_name}"
            echo ' '
            echo "++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
            make clean
        fi

        echo
        echo "=== DUMPING The ${repo_name} installed sstsimulator.conf file ==="
        print_and_dump_loc "${install_dir}/etc/sst/sstsimulator.conf"
        echo "=== DONE DUMPING ==="
        echo

        echo
        echo "=== DUMPING The ${repo_name} installed ${HOME}/.sst/sstsimulator.conf file ==="
        print_and_dump_loc "${HOME}/.sst/sstsimulator.conf"
        echo "=== DONE DUMPING ==="
        echo

        echo
        echo "=== DUMPING The ${repo_name} installed sstsimulator.conf file located at $SST_CONFIG_FILE_PATH ==="
        print_and_dump_loc "${SST_CONFIG_FILE_PATH}"
        echo "=== DONE DUMPING ==="
        echo

        echo "++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
        echo ' '
        echo "bamboo.sh: make install on ${repo_name} complete without error"
        echo ' '
        echo "++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
        echo " "

        if [[ "${repo_name}" == "sst-core" ]]; then
            [[ $kernel == "Darwin" ]] && linkage_display="otool -L" || linkage_display=ldd
            sstsim="${sourcedir}/src/sst/core/sstsim.x"
            echo "${linkage_display} ${sstsim}"
            if [[ -r "${sstsim}" ]]; then
                ${linkage_display} "${sstsim}"
            fi
            sstsim="${install_dir}/src/sst/core/sstsim.x"
            echo "${linkage_display} ${sstsim}"
            if [[ -r "${sstsim}" ]]; then
                ${linkage_display} "${sstsim}"
            fi
        fi

        # Go back to devel/trunk
        echo "popd"
        popd
        ls -l
    fi

    return 0
}

config_and_build_simple() {
    local repo_name="$1"
    local selected_config="$2"

    if [[ "${selected_config}" == "${NOBUILD}" ]]
    then
        echo "============== ${repo_name} - NO BUILD REQUIRED ==============="
    else
        echo "==================== Building ${repo_name} ===================="

        echo "pushd ${repo_name}/src"
        pushd "${SST_ROOT}/${repo_name}/src"
        echo "Build Working Dir = $(pwd)"

        echo "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
        echo ' '
        echo "bamboo.sh: make on ${repo_name}"
        echo ' '
        echo "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"

        echo "=== Running make -j4 ==="
        make -j4
        retval=$?
        if [ $retval -ne 0 ]
        then
            return $retval
        fi

        echo "++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
        echo ' '
        echo "bamboo.sh: make on ${repo_name} complete without error"
        echo ' '
        echo "++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
        echo " "

        echo "++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
        echo ' '
        echo "bamboo.sh: make install on ${repo_name}"
        echo ' '
        echo "++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"

        echo "=== Running make -j4 install ==="
        make -j4 install
        retval=$?;
        if [ $retval -ne 0 ]
        then
            return $retval
        fi

        echo
        echo "=== DUMPING The ${repo_name} installed ${HOME}/.sst/sstsimulator.conf file ==="
        print_and_dump_loc "${HOME}/.sst/sstsimulator.conf"
        echo "=== DONE DUMPING ==="
        echo

        echo
        echo "=== DUMPING The ${repo_name} installed sstsimulator.conf file located at ${SST_CONFIG_FILE_PATH} ==="
        print_and_dump_loc "${SST_CONFIG_FILE_PATH}"
        echo "=== DONE DUMPING ==="
        echo

        echo "++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
        echo ' '
        echo "bamboo.sh: make install on ${repo_name} complete without error"
        echo ' '
        echo "++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
        echo " "

        # Go back to devel/trunk
        echo "popd"
        popd
        ls -l
    fi

    return 0
}

dobuild_handle_error() {
    local retval="${1}";
    local project="${1}";

    if [ "${retval}" -ne 0 ]; then
        echo "Problem with ${project} project, exiting with code ${retval}" >&2
        exit "${retval}";
    fi
}

#-------------------------------------------------------------------------
# Function: dobuild
# Description:
#   Purpose: Performs the actual build
#   Input:
#     -t <build type>
#     -a <architecture>
#   Output: none
#   Return value: 0 if success
dobuild() {

    # process cmdline options
    OPTIND=1
    while getopts :t:a:k: opt
    do
        case "$opt" in
            t) # build type
                buildtype=$OPTARG
                ;;
            a) # architecture
                local architecture=$OPTARG
                ;;
            k) #kernel
                local kernel=$OPTARG
                ;;
            *) # unknown option
                echo "dobuild () : Unknown option $opt"
                return 126 # command cant execute
                ;;
        esac
    done

    export PATH=$SST_CORE_INSTALL_BIN:$SST_ELEMENTS_INSTALL_BIN:$PATH

    # obtain dependency and configure args
    getconfig $buildtype $architecture $kernel

    # after getconfig is run,
    # $SST_SELECTED_DEPS now contains selected dependencies
    # $SST_SELECTED_CORE_CONFIG now contains config line for the SST-CORE
    # $SST_SELECTED_ELEMENTS_CONFIG now contains config line for the SST-ELEMENTS
    # $SST_SELECTED_MACRO_CONFIG now contains config line for the SST-MACRO
    # $SST_SELECTED_EXTERNALELEMENT_CONFIG now contains config line for the externalelement
    # $SST_SELECTED_JUNO_CONFIG now contains config line for the juno
    # based on buildtype, configure and build dependencies
    # build, patch, and install dependencies
    $SST_DEPS_BIN/sstDependencies.sh $SST_SELECTED_DEPS cleanBuild
    retval=$?
    if [ $retval -ne 0 ]
    then
        return $retval
    fi

    echo "==================== SETTING UP TO BUILD SST CORE ELEMENTS AND/OR MACRO ====="
    SAVE_LIBRARY_PATH=$LD_LIBRARY_PATH
    export LD_LIBRARY_PATH=${SST_INSTALL_DEPS}/lib:${SST_INSTALL_DEPS}/lib/sst:${LD_LIBRARY_PATH}
    export LD_LIBRARY_PATH=$LD_LIBRARY_PATH
    # Mac OS X needs some help finding dylibs
    if [ $kernel == "Darwin" ]
    then
		export DYLD_LIBRARY_PATH=${LD_LIBRARY_PATH}:${DYLD_LIBRARY_PATH}
    fi

    # Dump pre-build environment and modules status
    echo "--------------------PRE-BUILD ENVIRONMENT VARIABLE DUMP--------------------"
    env | sort
    echo "--------------------PRE-BUILD ENVIRONMENT VARIABLE DUMP--------------------"
    echo "--------------------modules status--------------------"
    ModuleEx avail
    ModuleEx list
    echo "--------------------modules status--------------------"

    config_and_build \
        sst-core \
        "${SST_SELECTED_CORE_CONFIG}" \
        "${SST_CORE_INSTALL}" \
        sst-core \
        autogen
    dobuild_handle_error $? core
    config_and_build \
        sst-elements \
        "${SST_SELECTED_ELEMENTS_CONFIG}" \
        "${SST_CORE_INSTALL}" \
        "${SST_ROOT}/sst-elements" \
        autogen
    dobuild_handle_error $? elements
    config_and_build \
        sst-hgcc \
        "${SST_SELECTED_HGCC_CONFIG}" \
        "${SST_CORE_INSTALL}" \
        "${SST_ROOT}/sst-hgcc" \
        autogen
    dobuild_handle_error $? hgcc
    config_and_build \
        sst-macro \
        "${SST_SELECTED_MACRO_CONFIG}" \
        "${SST_CORE_INSTALL}" \
        "${SST_ROOT}/sst-macro" \
        bootstrap
    dobuild_handle_error $? macro
    config_and_build_simple \
        sst-external-element \
        "${SST_SELECTED_EXTERNALELEMENT_CONFIG}"
    dobuild_handle_error $? external-element
    config_and_build_simple \
        juno \
        "${SST_SELECTED_JUNO_CONFIG}"
    dobuild_handle_error $? juno

    return 0
}

branch_to_commit_hash() {
    # Get the commit hash from the tip of the given branch.
    local branch="${1}"
    echo "$(git log -n 1 "origin/${branch}" | grep commit | cut -d ' ' -f 2)"
}

get_commit_hash() {
    # Get the commit hash from some combination of an optional branch name, a
    # default branch, and possibly already defined commit hash.
    #
    # This is to handle the fact that the commit hash we must work with might
    # not already be known, but the branch name is.  If this is for an
    # uninteresting checkout, such as a "default" one and not a feature branch
    # of a fork, then we may only be given the default branch name.
    #
    # - A default branch *must* be specified.
    # - The commit hash and specific branch are optional.
    #
    # non-zero length?
    # - branch no hash no -> default branch to hash
    # - branch no hash yes -> use hash as-is
    # - branch yes hash no -> specific branch to hash
    # - branch yes hash yes -> return 1

    local branch_specified="${1}"
    local branch_default="${2}"
    local hash="${3}"

    if [ -z "${branch_default}" ]; then
        echo "No default branch specified as fallback"
        return 1
    fi

    if [ -z "${branch_specified}" ] && [ -z "${hash}" ]; then
        ret="$(branch_to_commit_hash "${branch_default}")"
        if [ $? -ne 0 ]; then
            echo "Problem with branch_to_commit_hash"
            return 1
        fi
        echo "${ret}"
    elif [ -z "${branch_specified}" ] && [ -n "${hash}" ]; then
        echo "${hash}"
    elif [ -n "${branch_specified}" ] && [ -z "${hash}" ]; then
        ret="$(branch_to_commit_hash "${branch_specified}")"
        if [ $? -ne 0 ]; then
            echo "Problem with branch_to_commit_hash"
            return 1
        fi
        echo "${ret}"
    else
        echo "Cannot pick between both non-default branch and specified commit hash"
        return 1
    fi
}

searchForPython() {
    # Note: Selecting python is confusing as different system have different links
    #       depending upon versions available. We look for 'python3' first and then
    #       check if 'python' has been symlinked to python3 if needed

    # Test to see if python3-config command is avail it should be for all Py3 installs
    if python3-config --prefix > /dev/null 2>&1; then
        export SST_PYTHON_CFG_EXE=`command -v python3-config`
        export SST_PYTHON_HOME=`python3-config --prefix`
        echo "--- FOUND PYTHON3 via python3-config..."

        if command -v python3 > /dev/null 2>&1; then
            export SST_PYTHON_APP_EXE=`command -v python3`
        else
            echo "ERROR: Python3 is detected to be Default on system (via python3-config), but python3 app IS NOT FOUND - IS python3 configured properly ON THE SYSTEM?"
            exit 128
        fi
    else
        ## NOTE: This is the last chance...
        ##       try finding 'python-config'
        echo "--- DID NOT FIND python3-config, SEARCHING FOR python-config..."

        # Test to see if python-config command is avail
        if python-config --prefix > /dev/null 2>&1; then
            export SST_PYTHON_CFG_EXE=`command -v python-config`
            export SST_PYTHON_HOME=`python-config --prefix`
            echo "--- FOUND PYTHON via python-config..."

            if command -v python > /dev/null 2>&1; then
                ## Check that python is an acceptably new version of python
                pyver=$(python -V 2>&1 | grep -Po '(?<=Python )(.+)')
                pyverX=$(echo "${version//./}")
                if [[ "$pyverX" -lt "360" ]]
                then
                    echo "ERROR: FOUND python but version is TOO OLD (<3.6.0)."
                    exit 128
                fi
                export SST_PYTHON_APP_EXE=`command -v python`
            else
                echo "ERROR: Python app IS NOT FOUND - IS Python Version 3.x ON THE SYSTEM?"
                exit 128
            fi
        else
            ## No Python3 or Python found, this seems quite wrong...
            echo "ERROR: NO PYTHON FOUND ON SYSTEM - Is something wrong in the detection script?"
            exit 128
        fi
    fi
}

#-------------------------------------------------------------------------
# Function: python_pip_install
# Description:
#   Purpose: pip install deps for python3
python_pip_install() {
    echo "=============================================================="
    echo "=== PYTHON PIP INSTALL"
    echo "=============================================================="

    if [ -z "${SST_PYTHON_APP_EXE}" ] || ! command -v "${SST_PYTHON_APP_EXE}" > /dev/null 2>&1; then
        echo "ERROR: SST_PYTHON_APP_EXE is not set or not executable: ${SST_PYTHON_APP_EXE}"
        exit 128
    fi


    # prevent nexus from being proxied
    local no_proxy_string="127.0.0.1,localhost,.sandia.gov,gitlab.sandia.gov,::1,10.,172.16.,172.17.,192.16.,*.local,169.254/16,*.srn.sandia.gov"
    no_proxy=$no_proxy_string "${SST_PYTHON_APP_EXE}" -m pip install lit
    retval=$?
    if [ $retval -ne 0 ]; then
        echo "ERROR: failed to install python3 packages"
        echo "Continuing anyway..."
    fi

    echo "Using python executable: ${SST_PYTHON_APP_EXE}"
    echo "Using python config executable: ${SST_PYTHON_CFG_EXE}"
    echo "Using python home: ${SST_PYTHON_HOME}"
    "${SST_PYTHON_APP_EXE}" --version
    "${SST_PYTHON_APP_EXE}" -m pip list
}

#-------------------------------------------------------------------------
# Function: ExitOfScriptHandler
# Trap the exit command and perform end of script processing.
function ExitOfScriptHandler {
    echo "EXIT COMMAND TRAPPED...."
}

#=========================================================================
# main
# $1 = build type
# $2 = MPI type
# $3 = should always be "none"
# $4 = compiler type
# $5 = Cuda version
# $6 = pythonX (X = 2 | 3)
#=========================================================================
# Build type options
# USED
#   sstmainline_config
#   sstmainline_config_all - indirectly used when bamboo is called a second time during make dist tests
#   sstmainline_coreonly_config
#   sstmainline_config_no_gem5
#   sstmainline_config_no_mpi
#   sstmainline_config_macosx_no_gem5
#   sstmainline_config_make_dist_test
#   sstmainline_config_core_make_dist_test
#   sst-macro_withsstcore_mac
#   sst-macro_nosstcore_mac
#   sst-macro_withsstcore_linux
#   sst-macro_nosstcore_linux
#   sst_Macro_make_dist
#   sst-hgcc_withsstcore_mac
#   sst-hgcc_withsstcore_linux
#   documentation
#
# UNUSED
#   sstmainline_config_with_cuda
#   sstmainline_config_with_cuda_no_mpi
#=========================================================================
trap ExitOfScriptHandler EXIT

#=========================================================================
# Definitions
#=========================================================================

# Check Environement variables that control what Repo and branch we are planning
# to use.  Most of the time the defaults are used, but by setting the Environment
# variables, we can control what (and from where) files are pulled.
# This feature is critical for the autotesters as files may come from a different
# branch and/or fork

# Which Repository to use for SQE (default is https://github.com/sstsimulator/sst-sqe)
if [[ ${SST_SQEREPO:+isSet} != isSet ]] ; then
    SST_SQEREPO=https://github.com/sstsimulator/sst-sqe
fi

# Which Repository to use for CORE (default is https://github.com/sstsimulator/sst-core)
if [[ ${SST_COREREPO:+isSet} != isSet ]] ; then
    SST_COREREPO=https://github.com/sstsimulator/sst-core
fi

# Which Repository to use for ELEMENTS (default is https://github.com/sstsimulator/sst-elements)
if [[ ${SST_ELEMENTSREPO:+isSet} != isSet ]] ; then
    SST_ELEMENTSREPO=https://github.com/sstsimulator/sst-elements
fi

# Which Repository to use for MACRO (default is https://github.com/sstsimulator/sst-macro)
if [[ ${SST_MACROREPO:+isSet} != isSet ]] ; then
    SST_MACROREPO=https://github.com/sstsimulator/sst-macro
fi

# Which Repository to use for HGCC (default is https://github.com/sstsimulator/sst-hgcc)
if [[ ${SST_HGCCREPO:+isSet} != isSet ]] ; then
    SST_HGCCREPO=https://github.com/sstsimulator/sst-hgcc
fi

# Which Repository to use for EXTERNAL-ELEMENT (default is https://github.com/sstsimulator/sst-external-element)
if [[ ${SST_EXTERNALELEMENTREPO:+isSet} != isSet ]] ; then
    SST_EXTERNALELEMENTREPO=https://github.com/sstsimulator/sst-external-element
fi

# Which Repository to use for JUNO (default is https://github.com/sstsimulator/juno)
if [[ ${SST_JUNOREPO:+isSet} != isSet ]] ; then
    SST_JUNOREPO=https://github.com/sstsimulator/juno
fi

# Root of directory checked out, where this script should be found
export SST_ROOT=`pwd`
echo " SST_ROOT = $SST_ROOT"

echo "#############################################################"
pwd
ls -la
   echo ' '
if [ -d ${SST_BASE}/devel/sqe ] ; then
   echo "PWD $LINENO = `pwd`"
   pushd ${SST_BASE}/devel/sqe
   echo "PWD $LINENO = `pwd`"
   echo "               SQE HEAD"
   git log -n 1
   popd
else
   echo "Jenkin forks SQE so it is not tied to a remote repository"
fi
echo ' '

echo "#### FINISHED SETTING UP DIRECTORY STRUCTURE - NOW SETTING ENV RUNTIME VARS ########"

echo
echo
echo
if [[ -f $HOME/.sst/sstsimulator.conf ]]; then
    echo "#### DELETING THE HOME/.sst/sstsimulator.conf file ####"
    rm -f $HOME/.sst/sstsimulator.conf
    echo "#### DONE DELETING THE HOME/.sst/sstsimulator.conf file ####"
fi
echo
echo
echo
#	This assumes a directory strucure
#                     SST_BASE   (was $HOME)
#           devel                sstDeps
#           trunk (SST_ROOT)       src

echo SST_DEPS_USER_MODE = ${SST_DEPS_USER_MODE}
if [[ ${SST_DEPS_USER_MODE:+isSet} = isSet ]]
then
    echo  SST_BASE=\$SST_DEPS_USER_DIR
    export SST_BASE=$SST_DEPS_USER_DIR
else
    echo SST_BASE=\$HOME
    export SST_BASE=$HOME
fi
echo ' ' ; echo "        SST_BASE = $SST_BASE" ; echo ' '

# Use fastdisk if available, otherwise $HOME for ccache root
FASTDISK_DIR="/mnt/fastdisk"
if [ -d "$FASTDISK_DIR" ]; then
   echo CCACHE_BASEDIR="${FASTDISK_DIR}"
   export CCACHE_BASEDIR=${FASTDISK_DIR}
else
   echo CCACHE_BASEDIR="${HOME}"
   export CCACHE_BASEDIR=${HOME}
fi

# Location of SST library dependencies (deprecated)
export SST_DEPS=${SST_BASE}/local
# Starting Location where SST files are installed
export SST_INSTALL=${SST_BASE}/local

# Location where SST CORE files are installed
export SST_CORE_INSTALL=${SST_INSTALL}/sst-core
# Location where SST CORE build files are installed
export SST_CORE_INSTALL_BIN=${SST_CORE_INSTALL}/bin

# Location where SST ELEMENTS files are installed
export SST_ELEMENTS_INSTALL=${SST_INSTALL}/sst-elements
# Location where SST ELEMENTS build files are installed
export SST_ELEMENTS_INSTALL_BIN=${SST_ELEMENTS_INSTALL}/bin

# Location where SST MACRO files are installed
export SST_MACRO_INSTALL=${SST_INSTALL}/sst-macro

# Location where SST HGCC files are installed
export SST_HGCC_INSTALL=${SST_INSTALL}/sst-hgcc

# Final Location where SST executable files are installed
export SST_INSTALL=${SST_CORE_INSTALL}
# Location where SST build files are installed
export SST_INSTALL_BIN=${SST_CORE_INSTALL_BIN}

# Setup the Location to find the sstsimulator.conf file
export SST_CONFIG_FILE_PATH=${SST_CORE_INSTALL}/etc/sst/sstsimulator.conf


# Location where SST dependencies are installed. This only specifies
# the root; dependencies may be installed in various locations under
# this directory. The user can override this value by setting the
# exporting the SST_INSTALL_DEPS_USER variable in their environment.
export SST_INSTALL_DEPS=${SST_BASE}/local
# Initialize build type to null
export SST_BUILD_TYPE=""

# What should be compiled and tested?
# - If true, merge the development branch for each repository into the target or specified branch.
# - If false, use each given branch as-is.
export SST_TEST_MERGE=${SST_TEST_MERGE:-true}

# Number of threads and (MPI) ranks to run tests with (not compile with)
export SST_MULTI_THREAD_COUNT=${SST_MULTI_THREAD_COUNT:-1}
export SST_MULTI_RANK_COUNT=${SST_MULTI_RANK_COUNT:-1}

cloneOtherRepos

# Load test definitions
echo "bamboo.sh: This directory is:"
pwd
echo "bamboo.sh: ls deps/include"
ls deps/include
# Load dependency definitions
echo "bamboo.sh: deps/include/depsDefinitions.sh"
. deps/include/depsDefinitions.sh
echo "bamboo.sh: Done sourcing deps/include/depsDefinitions.sh"

# Uncomment the following line or export from your environment to
# retain binaries after build
#export SST_RETAIN_BIN=1

source "${SST_ROOT}/test/utilities/moduleex.sh"

retval=0
echo "@@@@@@  \$0 = $0 ######"
echo "@@@@@@  \$1 = $1 ######"
echo "@@@@@@  \$2 = $2 ######"
echo "@@@@@@  \$3 = $3 ######"
echo "@@@@@@  \$4 = $4 ######"
echo "@@@@@@  \$5 = $5 ######"
echo "@@@@@@  \$6 = $6 ######"
echo  $0 $1 $2 $3 $4 $5 $6
echo `pwd`

build_type="${1}"
mpi_type="${2}"
_none="${3}"
compiler_type="${4}"
cuda_version="${5}"
pythonX="${6}"

if [ $# -lt 3 ] || [ $# -gt 6 ]
then
    # need build type and MPI type as argument

    echo "Usage : $0 <buildtype> <mpitype> none <[compiler type (optional)]> <[cuda version (optional)]> <[python3 version (optional)]>"
    exit 0

else
    # get desired compiler, if option provided
    compiler=""

    case ${compiler_type} in
        none|default|"")
            echo "bamboo.sh: \$4 is empty, null or default; setting compiler to default"
            compiler="default"
            ;;
        *) # unknown option
            echo "bamboo.sh: setting compiler to ${compiler_type}"
            compiler="${compiler_type}"
            ;;
    esac

    echo "bamboo.sh: compiler is set to $compiler"

    # Determine architecture
    arch=`uname -p`
    # Determine kernel name (Linux or MacOS i.e. Darwin)
    kernel=`uname -s`

    echo "bamboo.sh: KERNEL = $kernel"

    case ${build_type} in
        sstmainline_config|sstmainline_config_ramulator2|sstmainline_coreonly_config|sstmainline_coreonly_config_no_mpi|sstmainline_config_no_gem5|sstmainline_config_clang_core_only|sstmainline_config_macosx_no_gem5|sstmainline_config_no_mpi|sstmainline_config_make_dist_test|sstmainline_config_core_make_dist_test|documentation|sstmainline_config_all|sstmainline_config_linux_with_cuda|sstmainline_config_linux_with_cuda_no_mpi|sst-macro_withsstcore_mac|sst-macro_nosstcore_mac|sst-macro_withsstcore_linux|sst-macro_nosstcore_linux|sst_Macro_make_dist|sst-hgcc_withsstcore_mac|sst-hgcc_withsstcore_linux)
            #   Save Parameters in case they are needed later
            SST_DIST_MPI=${mpi_type}
            _UNUSED="none"
            SST_DIST_PARAM4=${compiler_type}
            SST_DIST_CUDA=`echo ${cuda_version} | sed 's/cuda-//g'`
            SST_DIST_PYTHON=${pythonX}

            # Configure MPI and Compiler (Linux only)
            if [ $kernel != "Darwin" ]
            then
                linuxSetMPI ${build_type} ${mpi_type} ${compiler_type}
            else  # kernel is "Darwin", so this is MacOS
                darwinSetMPI ${build_type} ${mpi_type} ${compiler_type}
            fi

            # Load Cuda Module
            case ${cuda_version} in
                cuda-8.0.44|cuda-8.0.61|cuda-9.1.85)
                    echo "bamboo.sh: cuda-${SST_DIST_CUDA} selected"
                    ModuleEx unload cuda
                    ModuleEx load cuda/${SST_DIST_CUDA}
                    ;;
                *)
                    echo  "No Cuda loaded as requested"
                    ;;
            esac

            # Figure out Python Configuration
            echo ""
            echo "=============================================================="
            echo "=== DETERMINE WHAT PYTHON TO USE"
            echo "=============================================================="
            if [ -n "${pythonX}" ]; then
                if [[ "${pythonX}" != "none" ]] && [[ "${pythonX}" != "python3" ]]; then
                    echo "ERROR: ILLEGAL PYTHON OPTION " $6
                    echo "       ONLY none | python3 ALLOWED"
                    exit 128
                fi
            fi

            case ${pythonX} in
                python3)
                    echo "BAMBOO PARAM INDICATES SCENARIO NEEDS PYTHON3"
                    export SST_PYTHON_USER_SPECIFIED=1
                    ;;
                *)
                    echo "NO BAMBOO PARAM EXISTS FOR PICKING A PYTHON VERSION - DETECT AND USE THE DEFAULT SYSTEM PYTHON"
                    ;;
            esac

            # SST_PYTHON_USER_SPECIFIED means two different things:
            #
            # 1. Pass the value of SST_PYTHON_CFG_EXE explicitly to core config.
            #
            # 2. Allow setting of SST_PYTHON_CFG_EXE externally.  If
            # SST_PYTHON_USER_SPECIFIED is defined but SST_PYTHON_CFG_EXE
            # isn't, search for Python via PATH precedence as before.
            if [ -n "${SST_PYTHON_USER_SPECIFIED}" ]; then
                echo "SST_PYTHON_USER_SPECIFIED is defined, trying to read SST_PYTHON_CFG_EXE before searching PATH"
                if [ -n "${SST_PYTHON_CFG_EXE}" ]; then
                    if command -v "${SST_PYTHON_CFG_EXE}" > /dev/null 2>&1; then
                        SST_PYTHON_HOME="$("${SST_PYTHON_CFG_EXE}" --prefix)"
                        export SST_PYTHON_HOME
                    else
                        echo "Invalid value for SST_PYTHON_CFG_EXE: ${SST_PYTHON_CFG_EXE}" >&2
                        exit 128
                    fi
                    # Because SST_PYTHON_APP_EXE (the interpreter) cannot be
                    # reliably determined from python{,3}-config, we require
                    # this to be externally set when SST_PYTHON_CFG_EXE is
                    # externally set.
                    if [ -z "${SST_PYTHON_APP_EXE}" ]; then
                        echo "SST_PYTHON_APP_EXE must be set when both SST_PYTHON_USER_SPECIFIED and SST_PYTHON_CFG_EXE are set" >&2
                        exit 128
                    elif ! test "${SST_PYTHON_APP_EXE}" > /dev/null 2>&1 ; then
                        echo "Invalid value for SST_PYTHON_APP_EXE: ${SST_PYTHON_APP_EXE}" >&2
                        exit 128
                    fi
                else
                    echo "SST_PYTHON_CFG_EXE undefined, searching PATH instead"
                    searchForPython
                fi
            else
                searchForPython
            fi

            python_pip_install

            echo "=============================================================="
            echo "=== FINAL PYTHON DETECTED VARIABLES"
            echo "=============================================================="
            export SST_PYTHON_VERSION=`$SST_PYTHON_APP_EXE --version 2>&1`
            echo "SST_PYTHON_APP_EXE =" $SST_PYTHON_APP_EXE
            echo "SST_PYTHON_CFG_EXE =" $SST_PYTHON_CFG_EXE
            echo "SST_PYTHON_HOME =" $SST_PYTHON_HOME
            echo "FOUND PYTHON VERSION =" $SST_PYTHON_VERSION
            if [[ ${SST_PYTHON_USER_SPECIFIED:+isSet} == isSet ]] ; then
                echo "SST_PYTHON_USER_SPECIFIED = 1 - BUILD CORE WITH SPECIFIED PYTHON"
                echo "   USING PATH TO pythonX-config = " $SST_PYTHON_CFG_EXE
            else
                echo "SST_PYTHON_USER_SPECIFIED = <UNDEFINED> - ALLOW CORE TO FIND PYTHON TO BUILD WITH"
            fi
            echo "=============================================================="

            # Figure out PIN Configuration
            if [[  ${SST_WITHOUT_PIN:+isSet} == isSet ]] ; then
                echo "  PIN IS NOT ENABLED BY SST_WITHOUT_PIN flag"
            else
                # Check that the default Intel PIN module is available
                #           ModuleEx puts the avail output on Stdout (where it belongs.)
                if ModuleEx avail | grep -E -q "pin/pin-3.31"; then
                    if [ $kernel != "Darwin" ] ; then
                        echo "LOADING INTEL PIN ENVIRONMENT MODULE"
                        ModuleEx load pin/pin-3.31
                        echo  $INTEL_PIN_DIRECTORY
                        ls $INTEL_PIN_DIRECTORY
                        export SST_USING_PIN3=1
                    else        ##    MacOS   (Darwin)
                        echo "Pin is not supported on MacOS"
                    fi
                else
                    echo "INTEL PIN VER 3 ENVIRONMENT MODULE NOT FOUND ON THIS HOST."
                fi
            fi

            # Load otf2 module
            if ModuleEx avail | grep -E -q "otf2/otf2-3.1.1"; then
                echo "LOADING OTF2 MODULE"
                ModuleEx load otf2/otf2-3.1.1
                echo $OTF2_INSTALL_PREFIX
                ls $OTF2_INSTALL_PREFIX
            fi

            echo "bamboo.sh: LISTING LOADED MODULES"
            ModuleEx list

            # Build type given as argument to this script
            export SST_BUILD_TYPE=$1

            if [ $SST_BUILD_TYPE = "documentation" ]
            then
                # build sst-core documentation, create list of undocumented files
                echo "Building SST-CORE Doxygen Documentation"
                pushd $SST_ROOT/sst-core
                ./autogen.sh
                ./configure --prefix=$SST_CORE_INSTALL
                make html 2> ./doc/makeHtmlErrors.txt
                egrep "is not documented" ./doc/makeHtmlErrors.txt | sort > ./doc/undoc.txt
                test -d ./doc/html
                retval=$?
                if [ $retval -ne 0 ]
                then
                    echo "HTML directory not found! - Documentation build has failed"
                    exit 1
                fi
                popd

            else
                # Perform the build
                dobuild -t $SST_BUILD_TYPE -a $arch -k $kernel
            fi

            echo "PWD $LINENO = `pwd`"
            ;;

        *)
            echo "$0 : unknown action \"$1\""
            retval=1
            ;;
    esac
fi

echo "PWD $LINENO = `pwd`"
if [ $retval -eq 0 ]
then
    if [ $SST_BUILD_TYPE = "documentation" ]
    then
        # dump list of sst-core undocumented files
        echo "============================== SST-CORE DOXYGEN UNDOCUMENTED FILES =============================="
        sed -e 's/^/#doxygen /' ./sst-core/doc/undoc.txt
        echo "============================== SST-CORE DOXYGEN UNDOCUMENTED FILES =============================="
        retval=0
    else
        # Build was successful, so run tests, providing command line args
        # as a convenience. SST binaries must be generated before testing.

        if [[ $buildtype == *make_dist* ]] ; then
             setUPforMakeDisttest ${build_type} ${mpi_type} ${_none} ${compiler_type}
             exit 0                  #  Normal Exit for make dist
        else          #  not make dist
            #    ---  These are probably temporary, but let's line them up properly anyway
            echo "===================================================================================="
            echo "===================================================================================="
            echo "===================================================================================="
            echo "============================== BEFORE TESTING START ================================"
            echo "===================================================================================="
            echo "===================================================================================="
            echo "===================================================================================="
            echo "=== pwd results:"
            pwd
            echo "=== ls results:"
            ls
            echo "==============================ENVIRONMENT DUMP BEFORE TESTING START================="
            env|sort
            echo "==============================ENVIRONMENT DUMP BEFORE TESTING END================="
            #    ---
            if [ -d "test" ] ; then
                echo " \"test\" is a directory"

                #############################################################################
                # ADDING THE NEW TEST FRAMEWORKS INTO THE TEST SYSTEM
                # NOTE: We need to do this because the bamboo.sh script is execed not sourced,
                #       and therefore loads the desired modules and sets up the environment
                #       variables as necessary.  If we dont do it here, then when bamboo.sh
                #       exits, the environment (and loaded modules) are reset, and we would
                #       need to reset these items in the Jenkins script.
                #############################################################################

                if [[ ${SST_TEST_FRAMEWORKS_SST_MACRO_NO_CORE:+isSet} == isSet ]] ; then
                    echo "**************************************************************************"
                    echo "***                                                                    ***"
                    echo "*** RUNNING BAMBOO'S dotests() for SST-MACRO WITH NO CORE              ***"
                    echo "***                                                                    ***"
                    echo "**************************************************************************"
                    dotests ${build_type} ${compiler_type}
                    retval=$?
                else
                    # Running Core or Elements testing using the New Frameworks
                    # Get the Paths to the test frameworks applications
                    if command -v sst-test-core > /dev/null 2>&1; then
                        export SST_TEST_FRAMEWORKS_CORE_APP_EXE=`command -v sst-test-core`
                    else
                        echo "ERROR: Cannot Find sst-test-core on system"
                        exit 128
                    fi

                    if command -v sst-test-elements > /dev/null 2>&1; then
                        export SST_TEST_FRAMEWORKS_ELEMENTS_APP_EXE=`command -v sst-test-elements`
                    else
                        echo "ERROR: Cannot Find sst-test-elements on system"
                        exit 128
                    fi
                    echo "=============================================================="
                    echo "=== FOUND FRAMEWORKS APPS"
                    echo "=============================================================="
                    echo "SST_TEST_FRAMEWORKS_CORE_APP_EXE =" $SST_TEST_FRAMEWORKS_CORE_APP_EXE
                    echo "SST_TEST_FRAMEWORKS_ELEMENTS_APP_EXE =" $SST_TEST_FRAMEWORKS_ELEMENTS_APP_EXE

                    echo "**************************************************************************"
                    echo "***                                                                    ***"
                    echo "*** SST CONFIGURATION DUMP                                             ***"
                    echo "***                                                                    ***"
                    echo "**************************************************************************"
                    echo "Running sst-config"
                    cd $SST_ROOT
                    sst-config

                    if [[ ${SST_TEST_FRAMEWORKS_CORE_ONLY:+isSet} == isSet ]] ; then
                        echo "**************************************************************************"
                        echo "***                                                                    ***"
                        echo "*** RUNNING NEW TEST FRAMEWORKS CORE TESTS RUNNING INSIDE OF BAMBOO    ***"
                        echo "***                                                                    ***"
                        echo "**************************************************************************"
                        # WE ARE RUNNING THE FRAMEWORKS CORE SET OF TESTS ONLY
                        cd $SST_ROOT
                        $SST_PYTHON_APP_EXE $SST_TEST_FRAMEWORKS_CORE_APP_EXE $SST_TEST_FRAMEWORKS_PARAMS -z -r $SST_MULTI_RANK_COUNT -t $SST_MULTI_THREAD_COUNT
                        retval=$?
                        echo "BAMBOO: SST Frameworks Core Test retval = $retval"
                    else
                        echo " ################################################################"
                        echo " #"
                        echo " #         ENTERING BAMBOO'S dotests() Function  "
                        echo " #"
                        echo " ################################################################"
                        # WE ARE RUNNING THE ORIGINAL SET OF BAMBOO TESTS FIRST
                        dotests $1 $4
                        retval=$?
                        echo "BAMBOO: SST original dotests retval = $retval"

                        # NOW RUN THE FRAMEWORKS ELEMENTS TESTS
                        if [[ ${SST_TEST_FRAMEWORKS_ELEMENTS_WILDCARD_TESTS:+isSet} != isSet ]] ; then
                            echo "**************************************************************************"
                            echo "***                                                                    "
                            echo "*** RUNNING NEW TEST FRAMEWORKS CORE - FULL SET OF TESTS"
                            echo "***                                                                    "
                            echo "**************************************************************************"
                            # WE ARE RUNNING THE FRAMEWORKS ELEMENTS FULL SET OF TESTS AFTER DOTESTS() HAVE RUN
                            cd $SST_ROOT

                            $SST_PYTHON_APP_EXE $SST_TEST_FRAMEWORKS_CORE_APP_EXE $SST_TEST_FRAMEWORKS_PARAMS -z -r $SST_MULTI_RANK_COUNT -t $SST_MULTI_THREAD_COUNT
                            core_frameworks_retval=$?
                            echo "BAMBOO: SST Frameworks Core Test retval = $core_frameworks_retval"
                        fi

                        cd $SST_ROOT
                        elements_frameworks_retval=0
                        if [[ "${SST_SELECTED_ELEMENTS_CONFIG}" != "${NOBUILD}" ]]; then
                            if [[ ${SST_TEST_FRAMEWORKS_ELEMENTS_WILDCARD_TESTS:+isSet} == isSet ]] ; then
                                echo "**************************************************************************"
                                echo "***                                                                    "
                                echo "*** RUNNING NEW TEST FRAMEWORKS ELEMENTS - SUBSET OF TESTS : ${SST_TEST_FRAMEWORKS_ELEMENTS_WILDCARD_TESTS}"
                                echo "***                                                                    "
                                echo "**************************************************************************"
                                # WE ARE RUNNING THE FRAMEWORKS ELEMENTS SUBSET OF TESTS (Set by wildcard) AFTER DOTESTS() HAVE RUN
                                $SST_PYTHON_APP_EXE $SST_TEST_FRAMEWORKS_ELEMENTS_APP_EXE $SST_TEST_FRAMEWORKS_PARAMS -z -r $SST_MULTI_RANK_COUNT -t $SST_MULTI_THREAD_COUNT -w $SST_TEST_FRAMEWORKS_ELEMENTS_WILDCARD_TESTS
                            else
                                echo "**************************************************************************"
                                echo "***                                                                    "
                                echo "*** RUNNING NEW TEST FRAMEWORKS ELEMENTS - FULL SET OF TESTS"
                                echo "***                                                                    "
                                echo "**************************************************************************"
                                # WE ARE RUNNING THE FRAMEWORKS ELEMENTS FULL SET OF TESTS AFTER DOTESTS() HAVE RUN
                                $SST_PYTHON_APP_EXE $SST_TEST_FRAMEWORKS_ELEMENTS_APP_EXE $SST_TEST_FRAMEWORKS_PARAMS -k -z -r $SST_MULTI_RANK_COUNT -t $SST_MULTI_THREAD_COUNT
                            fi
                            elements_frameworks_retval=$?
                        else
                            echo "**************************************************************************"
                            echo "***                                                                    "
                            echo "*** RUNNING NEW TEST FRAMEWORKS - SKIPPING ELEMENTS, NOT BUILT"
                            echo "***                                                                    "
                            echo "**************************************************************************"
                        fi
                        echo "BAMBOO: SST Frameworks Elements Test retval = $elements_frameworks_retval"

                        # Check the retval result from the bamboo dotests then check the frameworks_retval results with the frameworks run
                        if [ $retval -eq 0 ]; then
                            # Did the dotests pass, if so, then return the results
                            # from the frameworks tests
                            if [ $core_frameworks_retval -eq 0 ]; then
                                retval=$elements_frameworks_retval
                            else
                                retval=$core_frameworks_retval
                            fi
                        fi
                        echo "BAMBOO: Combined Frameworks + dotests retval = $retval"
                    fi
                    echo "BAMBOO: FINAL TESTING RESULTS retval = $retval"
                fi
            fi
        fi
    fi
fi
date

if [ $retval -eq 0 ]
then
    echo "$0 : BAMBOO: Exit Success."
else
    echo "$0 : BAMBOO: Exit Failure."
fi

echo "BAMBOO: JUST BEFORE EXIT retval = $retval"
exit $retval
