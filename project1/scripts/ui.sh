#!/usr/bin/env bash
# Shared terminal visual formatting helpers (auto-disables ANSI colors if non-TTY or NO_COLOR=1)

if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
  C_RESET=$'\033[0m'
  C_BOLD=$'\033[1m'
  C_DIM=$'\033[2m'
  C_CYAN=$'\033[1;36m'
  C_BLUE=$'\033[1;34m'
  C_GREEN=$'\033[1;32m'
  C_YELLOW=$'\033[1;33m'
  C_RED=$'\033[1;31m'
  C_MAGENTA=$'\033[1;35m'
else
  C_RESET="" C_BOLD="" C_DIM="" C_CYAN="" C_BLUE="" C_GREEN="" C_YELLOW="" C_RED="" C_MAGENTA=""
fi

ui_banner() {
  local title="$1"
  local subtitle="${2:-}"
  echo ""
  echo "${C_CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${C_RESET}"
  echo "${C_BOLD}  ${title}${C_RESET}"
  if [[ -n "$subtitle" ]]; then
    echo "${C_DIM}  ${subtitle}${C_RESET}"
  fi
  echo "${C_CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${C_RESET}"
}

ui_step() {
  local step="$1"
  local msg="$2"
  echo "${C_BLUE}[${step}]${C_RESET} ${C_BOLD}${msg}${C_RESET}"
}

ui_info() {
  echo "      ${C_DIM}•${C_RESET} $1"
}

ui_ok() {
  echo "${C_GREEN}[OK]${C_RESET}  $1"
}

ui_warn() {
  echo "${C_YELLOW}[WARN]${C_RESET} $1"
}

ui_err() {
  echo "${C_RED}[ERR]${C_RESET}  $1"
}

ui_progress() {
  if [[ -t 1 ]]; then
    printf "\r\033[K      %s" "$1"
  else
    echo "      $1"
  fi
}

ui_progress_done() {
  if [[ -t 1 ]]; then
    printf "\r\033[K"
  fi
}
