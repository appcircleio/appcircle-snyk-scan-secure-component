#!/bin/bash

# External tool wrappers. Kept behind functions so tests can stub them
# (function override or PATH shim) instead of calling the real binaries.
snyk_cli()
{
  snyk "$@"
}

snyk_to_html_cli()
{
  snyk-to-html "$@"
}

npm_install_global()
{
  npm install -g "$@"
}

require_env_file_path()
{
  if [[ -z "${AC_ENV_FILE_PATH}" ]]; then
    echo "AC_ENV_FILE_PATH is not set; cannot export $1." >&2
    return 1
  fi
}

run_test()
{
  command=$1
  sev_threshold=$2
  create_report=$3
  additional_arguments=$4
  if [[ "$AC_SNYK_CREATE_REPORT" == "yes" ]]; then
    cd $AC_REPOSITORY_DIR
    snyk_cli $AC_SYK_CLI_COMMAND --severity-threshold=$sev_threshold $additional_arguments --json | snyk_to_html_cli -o $AC_REPOSITORY_DIR/snyk_report.html
    require_env_file_path "AC_SNYK_REPORT" || return 1
    echo "AC_SNYK_REPORT=$AC_OUTPUT_DIR/snyk_report.html" >> $AC_ENV_FILE_PATH
  else
    snyk_cli $AC_SYK_CLI_COMMAND --severity-threshold=$sev_threshold $additional_arguments
  fi
}

main()
{
  command_to_use=$AC_SYK_CLI_COMMAND
  packages="snyk"
  org_arg=""

  if [[ "${AC_SNYK_CREATE_REPORT}" == "yes" ]]; then
    packages="snyk snyk-to-html"
  fi

  npm_install_global ${packages}
  snyk_cli auth ${AC_SNYK_AUTH_TOKEN}

  [[ ! -z "$AC_SNYK_ORGANIZATION" ]] && org_arg="--org=${AC_SNYK_ORGANIZATION}"
  [[ ! -z "$AC_SNYK_ADD_ARG" ]] && additional_arguments="${AC_SNYK_ADD_ARG}"

  if [[ "${AC_SNYK_FAIL_ON_ISSUES}" == "yes" ]]; then
      run_test "${command_to_use}" ${AC_SNYK_SEVERITY_THRESHOLD} ${AC_SNYK_CREATE_REPORT} ${additional_arguments}
  else
      run_test "${command_to_use}" ${AC_SNYK_SEVERITY_THRESHOLD} ${AC_SNYK_CREATE_REPORT} ${additional_arguments} || true
  fi

  if [[ "${AC_SNYK_MONITOR}" == "yes" ]]; then
      cd $AC_REPOSITORY_DIR
      MONITOR_EXPLORE=`snyk_cli monitor ${org_arg} ${additional_arguments}`
      require_env_file_path "AC_SNYK_MONITOR_EXPLORE_LINK"
      echo "AC_SNYK_MONITOR_EXPLORE_LINK=`echo "${MONITOR_EXPLORE}"|grep -Eo 'https://[^ >]+'|head -1`" >> $AC_ENV_FILE_PATH
  fi
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  set -e
  set -o pipefail
  main "$@"
fi
