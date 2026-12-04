#!/usr/bin/env bash
set -euo pipefail

exec 3>&2
error_reported=false

usage() {
  printf '%s\n' 'Uso: ./planning-helm-bootstrap.sh [--debug | --quiet | --help]'
}

log_error() {
  error_reported=true
  printf 'INFO  action=bootstrap — ERRORE: %s\n' "$1" >&3
}

die() { log_error "$1"; exit 1; }

log_level=INFO
case "${1:-}" in
  "") ;;
  --debug) log_level=DEBUG ;;
  --quiet) log_level=QUIET ;;
  -h|--help) usage; exit 0 ;;
  *) usage >&2; exit 1 ;;
esac
[[ $# -le 1 ]] || { usage >&2; exit 1; }

step_counter=0
current_step="Verifica prerequisiti"

log_info() {
  [[ "$log_level" != QUIET ]] || return 0
  printf 'INFO  action=bootstrap — %s\n' "$1"
}

log_debug() {
  [[ "$log_level" == DEBUG ]] || return 0
  printf 'DEBUG action=bootstrap — %s\n' "$1"
}

log_step() {
  step_counter=$((step_counter + 1))
  current_step="$step_counter. $1"
  [[ "$log_level" != QUIET ]] || return 0
  printf '\n--- %s ---\n' "$current_step"
}

log_context() {
  [[ "$log_level" != QUIET ]] || return 0
  printf '\n%s\n%21s%s\n%s\n' \
    '================================================================' '' 'PLANNING HELM BOOTSTRAP' '================================================================'
  printf '  %-16s %s\n' \
    'Action:' bootstrap 'Versione:' "$version" 'Chart dir:' "$PWD" \
    'Env file:' "$env_file" 'Livello log:' "$log_level"
}

log_completion() {
  [[ "$log_level" != QUIET ]] || return 0
  printf '\n%s\n%s\n%s\n' \
    '================================================================' 'BOOTSTRAP COMPLETATO' '================================================================'
  printf '%-10s %s\n' 'Action:' bootstrap 'Versione:' "$version" 'Esito:' completata
}

show_diagnostics() {
  [[ "$log_level" == DEBUG ]] || return 0
  local line password="${HELM_REPO_PASSWORD:-}"
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ -n "$password" ]]; then
      line="${line//"$password"/******}"
    fi
    printf '%s\n' "$line"
  done < "$1"
}

fail_command() {
  local status="$1" description="$2"
  local hint=""
  if [[ "$log_level" != DEBUG ]]; then
    hint=" Riprova con --debug per i dettagli."
  fi
  log_error "Comando fallito ($description, exit code $status).$hint"
  return "$status"
}

run_command() {
  local description="$1" status=0
  shift
  log_debug "Eseguo $description"
  "$@" >"$temp_dir/command.log" 2>&1 || status=$?
  if (( status != 0 )); then
    show_diagnostics "$temp_dir/command.log" >&3
    fail_command "$status" "$description"
    return "$status"
  fi
  show_diagnostics "$temp_dir/command.log"
  log_info "Comando completato ($description)"
}

finish() {
  local status=$?
  show_diagnostics "$temp_dir/bootstrap.stderr" >&3
  if (( status != 0 )) && [[ "$error_reported" == false ]]; then
    fail_command "$status" "$current_step" || true
  fi
  rm -rf -- "$temp_dir"
  return "$status"
}

cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
for command in helm tar awk sed; do
  command -v "$command" >/dev/null || die "Comando mancante: $command"
done

temp_dir="$(mktemp -d)"
trap finish EXIT
exec 2>"$temp_dir/bootstrap.stderr"
env_file="${ENV_FILE:-.env}"
if [[ -f "$env_file" ]]; then
  sed 's/\r$//' "$env_file" > "$temp_dir/bootstrap.env"
  source "$temp_dir/bootstrap.env" >&2
fi
export HELM_REPOSITORY_CONFIG="$temp_dir/repositories.yaml"
export HELM_REPOSITORY_CACHE="$temp_dir/repository-cache"

dependencies="$(helm dependency list .)" || fail_command "$?" "helm dependency list"
dependency="$(awk -F '\t' -v chart=planning '
  {
    for (field = 1; field <= 3; field++) {
      sub(/^[[:space:]]+/, "", $field)
      sub(/[[:space:]]+$/, "", $field)
    }
  }
  $1 == chart { count++; version = $2; repository = $3 }
  END {
    if (count != 1 || version == "" || repository == "") exit 1
    print version "\t" repository
  }
' <<< "$dependencies")" ||
  die 'Specificare una sola dipendenza planning con versione e repository in Chart.yaml.'
IFS=$'\t' read -r version repository <<< "$dependency"

log_context
log_step "Verifica prerequisiti e output"
log_info "Dipendenza planning $version definita in Chart.yaml"
for output in config values-template.yaml; do
  if [[ -e "$output" || -L "$output" ]]; then
    [[ "$log_level" != QUIET && -t 0 ]] || die 'Output già presenti. Eseguire lo script da un terminale senza --quiet per confermare la sostituzione.'
    printf 'INFO  action=bootstrap — AVVISO: Rigenerare config/ e values-template.yaml? [s/N] '
    read -r answer
    [[ "$answer" == [sSyY] ]] || die 'Operazione annullata.'
    break
  fi
done

helm_flags=()
if [[ "$log_level" == DEBUG ]]; then
  helm_flags+=(--debug)
fi
case "$repository" in
  http://*|https://*)
    log_step "Configurazione del repository Helm"
    repo_auth=()
    if [[ -n "${HELM_REPO_USERNAME:-}" || -n "${HELM_REPO_PASSWORD:-}" ]]; then
      [[ -n "${HELM_REPO_USERNAME:-}" && -n "${HELM_REPO_PASSWORD:-}" ]] || die 'Specificare utente e password del repository Helm.'
      repo_auth=(--username "$HELM_REPO_USERNAME" --password "$HELM_REPO_PASSWORD")
    fi
    run_command "helm repo add" helm "${helm_flags[@]}" repo add "${HELM_REPO_NAME:-planning-helm-nexus}" "$repository" --force-update "${repo_auth[@]}"
    ;;
esac

log_step "Preparazione della dipendenza planning $version"
run_command "helm dependency update" helm "${helm_flags[@]}" dependency update .
package="charts/planning-$version.tgz"
[[ -f "$package" ]] || die "Pacchetto $package assente. Indicare una versione esatta in Chart.yaml."
log_step "Estrazione dei file e generazione del template"
run_command "Estrazione del chart Planning $version" tar -xzf "$package" -C "$temp_dir" planning/files
log_debug "Leggo i valori predefiniti da $package"
helm show values "$package" > "$temp_dir/chart-values.yaml" || fail_command "$?" "helm show values"
awk '
  BEGIN { print "planning:" }
  /^[^[:space:]#]/ { section = $1 }
  section == "planning:" && /^  [^[:space:]#]/ { field = $1 }
  section == "configSource:" && /^  mode:/ {
    $0 = "  mode: external"
    mode = 1
  }
  section == "planning:" && field == "existingConfigMaps:" && /^    (application|connections|search):/ {
    key = $1
    sub(/:$/, "", key)
    $0 = "    " key ": \"{{ .Release.Name }}-planning-" key "\""
    names[key] = 1
  }
  { print "  " $0 }
  END {
    if (!mode || !names["application"] || !names["connections"] || !names["search"]) exit 1
  }
' "$temp_dir/chart-values.yaml" > "$temp_dir/values-template.yaml" ||
  fail_command "$?" "generazione values-template.yaml: verificare configSource ed existingConfigMaps"

rm -rf -- config
mv -- "$temp_dir/planning/files" config
mv -fT -- "$temp_dir/values-template.yaml" values-template.yaml
log_info 'Pronti config/ e values-template.yaml.'
log_completion
