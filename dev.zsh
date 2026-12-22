#!/usr/bin/env zsh
# Dev Session Manager
# Quick development session bootstrapping with tmux
#
# Copyright (c) 2026 Jeryl Estopace
# GitHub: https://github.com/jeryldev
# LinkedIn: https://www.linkedin.com/in/jeryldev/
# Repository: https://github.com/jeryldev/dev-session-manager

# Version
DEV_VERSION="3.20.0"

# This file, sourced or executed: key bindings run it again from tmux. Made
# absolute but not resolved: Homebrew's bin/dev is a symlink into a versioned
# Cellar directory that the next upgrade removes.
DEV_SCRIPT="${${(%):-%x}:a}"

# Configuration
DEV_SESSION_PREFIX="dev-"

# Names `dev <name>` cannot use, because they are commands. `dev help` prints
# this list, and a test runs each one to prove it really is a command.
DEV_RESERVED_NAMES=(a agent attach board clean config factory grid h help k kill list ls reload t tmux v version)

# Settings resolve env > config file > default, at the moment they are used:
# the same file then configures a sourced and an executed (Homebrew) install,
# where only exported variables would otherwise reach the latter.
typeset -gA _DEV_CFG_ENV=(
    ai_cmd DEV_AI_CMD
    ai_args DEV_AI_ARGS
    ai_args_claude DEV_AI_ARGS_CLAUDE
    ai_args_agy DEV_AI_ARGS_AGY
    ai_args_kimi DEV_AI_ARGS_KIMI
    ai_args_codex DEV_AI_ARGS_CODEX
    ssh_key DEV_SSH_KEY
    home_dir DEV_HOME_DIR
    windows DEV_WINDOWS
    worktree_create_cmd DEV_WORKTREE_CREATE_CMD
    agent_launch_cmd DEV_AGENT_LAUNCH_CMD
    watch_cmd DEV_WATCH_CMD
    worktree_remove_cmd DEV_WORKTREE_REMOVE_CMD
    grid_cmd DEV_GRID_CMD
    key_agent DEV_KEY_AGENT
    key_agent_switch DEV_KEY_AGENT_SWITCH
    key_term DEV_KEY_TERM
    key_kb DEV_KEY_KB
    key_git DEV_KEY_GIT
    key_new DEV_KEY_NEW
    key_coordinator DEV_KEY_COORDINATOR
    key_overview DEV_KEY_OVERVIEW
    key_factory DEV_KEY_FACTORY
    key_remove DEV_KEY_REMOVE
    key_close DEV_KEY_CLOSE
)
typeset -gA _DEV_CFG_DEFAULT=(
    ai_cmd claude
    home_dir "$HOME/code"
    windows editor,server,test,shell
    key_agent a
    key_agent_switch A
    key_term j
    key_kb k
    key_git g
    key_new N
    key_coordinator S
    key_overview O
    key_factory F
    key_remove X
    key_close W
)

_dev_config_file() {
    print -r -- "${XDG_CONFIG_HOME:-$HOME/.config}/dev-session-manager/config"
}

# A key's value from the config file: `key = value` lines, read as data.
_dev_config_file_value() {
    # `#` as "zero or more" below is extended glob; without it, it is literal.
    setopt localoptions extendedglob
    local file="$(_dev_config_file)" line key value
    [[ -r "$file" ]] || return 1
    while IFS= read -r line || [[ -n "$line" ]]; do
        [[ "$line" == *=* && "$line" != [[:space:]]#\#* ]] || continue
        key="${${line%%=*}//[[:space:]]/}"
        value="${line#*=}"
        value="${value##[[:space:]]#}"
        value="${value%%[[:space:]]#}"
        [[ "$key" == "$1" ]] && { print -r -- "$value"; return 0; }
    done < "$file"
    return 1
}

# Malformed lines in the config file, as "line N: text", for `dev config list`.
_dev_config_problems() {
    setopt localoptions extendedglob
    local file="$(_dev_config_file)" line n=0
    [[ -r "$file" ]] || return 0
    while IFS= read -r line || [[ -n "$line" ]]; do
        (( n++ ))
        [[ -z "${line//[[:space:]]/}" || "$line" == [[:space:]]#\#* ]] && continue
        [[ "$line" == *=* ]] || print -r -- "line ${n}: ${line}"
    done < "$file"
}

# ai_cmd reaches sh -c unquoted (flags in ai_args are split from it), so it
# may only be a command name or a path: anything else would run as syntax.
_dev_ai_cmd_ok() {
    [[ "$1" =~ '^[A-Za-z0-9_.~/+][A-Za-z0-9_.~/+-]*$' ]]
}

# Refuses a value that would break where it is used; the message says why.
_dev_config_check() {
    local key="$1" value="$2"
    if [[ "$value" == *$'\n'* ]]; then
        echo -e "${RED}Error: a setting is one line${NC}"
        return 1
    fi
    case "$key" in
        ai_cmd)
            if [[ "$value" == *[[:space:]]* ]]; then
                echo -e "${RED}Error: ai_cmd is one word; put flags in ai_args${NC}"
                return 1
            fi
            if ! _dev_ai_cmd_ok "$value"; then
                echo -e "${RED}Error: ai_cmd is a command name or path (letters, digits, . _ - + / ~), not '${value}'${NC}"
                return 1
            fi
            ;;
        windows)
            DEV_WINDOWS="$value" _dev_window_names >/dev/null || return 1
            ;;
        key_*)
            if [[ ! "$value" =~ '^([CMS]-)*([A-Za-z0-9]|F[0-9]{1,2})$' ]]; then
                echo -e "${RED}Error: '${value}' is not a tmux key (e.g. a, N, M-a, F5)${NC}"
                return 1
            fi
            ;;
    esac
}

_dev_config() {
    local action="$1" key="$2" value="$3" file="$(_dev_config_file)"
    if [[ "$action" == (get|set|unset) && -z "${_DEV_CFG_ENV[$key]+set}" ]]; then
        echo -e "${RED}Error: unknown setting '${key}'${NC}"
        echo -e "${YELLOW}Settings: ${(oj:, :)${(k)_DEV_CFG_ENV}}${NC}"
        return 1
    fi
    case "$action" in
        get)
            value="$(_dev_cfg "$key")"
            [[ -n "$value" ]] || return 1
            print -r -- "$value"
            ;;
        set|unset)
            if [[ "$action" == set ]]; then
                _dev_config_check "$key" "$value" || return 1
            fi
            mkdir -p "${file:h}" || return 1
            local tmp="${file}.tmp.$$" line
            {
                if [[ -r "$file" ]]; then
                    while IFS= read -r line || [[ -n "$line" ]]; do
                        [[ "${${line%%=*}//[[:space:]]/}" == "$key" && "$line" == *=* ]] && continue
                        print -r -- "$line"
                    done < "$file"
                fi
                if [[ "$action" == set ]]; then
                    print -r -- "${key} = ${value}"
                fi
            } > "$tmp" && mv "$tmp" "$file" || { rm -f "$tmp"; return 1; }
            # A running server keeps what dev last published; refresh it so the
            # agent key sees the change without a new shell.
            tmux list-sessions &>/dev/null && _dev_setup_popup_keybindings force
            return 0
            ;;
        list)
            local problem env_var source
            for problem in ${(f)"$(_dev_config_problems)"}; do
                echo -e "${YELLOW}⚠ ${file}: ${problem} (not key = value; ignored)${NC}"
            done
            for key in ${(o)${(k)_DEV_CFG_ENV}}; do
                env_var="${_DEV_CFG_ENV[$key]}"
                if [[ -n "${(P)env_var}" ]]; then
                    source="(env ${env_var})"
                elif value="$(_dev_config_file_value "$key")" && [[ -n "$value" ]]; then
                    source="(file)"
                elif [[ -n "${_DEV_CFG_DEFAULT[$key]}" ]]; then
                    source="(default)"
                else
                    source="(unset)"
                fi
                printf "  %-20s %-32s %s\n" "$key" "$(_dev_cfg "$key")" "$source"
            done
            ;;
        path)
            print -r -- "$file"
            ;;
        *)
            echo -e "${RED}Usage: dev config get <key> | set <key> <value> | unset <key> | list | path${NC}"
            return 1
            ;;
    esac
}

_dev_cfg() {
    local key="$1" env_var="${_DEV_CFG_ENV[$1]}" value
    if [[ -n "$env_var" && -n "${(P)env_var}" ]]; then
        print -r -- "${(P)env_var}"
    elif value="$(_dev_config_file_value "$key")" && [[ -n "$value" ]]; then
        print -r -- "$value"
    else
        print -r -- "${_DEV_CFG_DEFAULT[$key]}"
    fi
}

# Colors are chosen per call, not when this file is sourced: sourced from
# .zshrc the file is read once, on a terminal, and every later `dev ... | cat`
# would still get escape codes. Assigned to the caller's locals (zsh scoping is
# dynamic), so helpers see them and the user's own $RED is never touched.
_dev_set_colors() {
    if [[ -t 1 ]]; then
        RED='\033[0;31m' GREEN='\033[0;32m' YELLOW='\033[0;33m' BLUE='\033[0;34m' NC='\033[0m'
    else
        RED='' GREEN='' YELLOW='' BLUE='' NC=''
    fi
}

# Check if a command is available
_dev_has_command() {
    command -v "$1" &> /dev/null
}

_dev_check_optional() {
    local cmd="$1" label="$2" install="$3"
    if _dev_has_command "$cmd"; then
        echo -e "  ${GREEN}✓${NC} $cmd ($label)"
    else
        echo -e "  ${RED}✗${NC} $cmd ($install)"
    fi
}

# Show prerequisite status with checkmarks
_dev_show_prerequisites() {
    echo ""
    echo -e "${YELLOW}Prerequisites:${NC}"

    # Check zsh
    if [[ -n "$ZSH_VERSION" ]]; then
        echo -e "  ${GREEN}✓${NC} zsh ($ZSH_VERSION)"
    else
        echo -e "  ${RED}✗${NC} zsh (not detected)"
    fi

    # Check tmux. 3.3 is the floor: the popups use display-popup -b and -T.
    if _dev_has_command tmux; then
        local tmux_ver=$(tmux -V 2>/dev/null | cut -d' ' -f2)
        local major="${tmux_ver%%.*}" minor="${${tmux_ver#*.}%%[^0-9]*}"
        if (( major < 3 || (major == 3 && minor < 3) )); then
            echo -e "  ${RED}✗${NC} tmux ($tmux_ver) — dev needs tmux 3.3 or newer for its popups"
        else
            echo -e "  ${GREEN}✓${NC} tmux ($tmux_ver)"
        fi
    else
        echo -e "  ${RED}✗${NC} tmux (not installed)"
        echo -e "      ${YELLOW}Install: brew install tmux${NC}"
    fi

    echo ""
    echo -e "${YELLOW}Optional tools:${NC}"
    _dev_check_optional claude  "AI popup: Prefix a"    "brew install claude-code"
    _dev_check_optional agy     "AI popup: Prefix A"    "Antigravity CLI"
    _dev_check_optional kimi    "AI popup: Prefix A"    "https://www.kimi.com/code"
    _dev_check_optional codex   "AI popup: Prefix A"    "OpenAI Codex CLI"
    _dev_check_optional kb      "Kanban popup: Prefix k" "brew install jeryldev/tap/kb"
    _dev_check_optional lazygit "Git popup: Prefix g"   "brew install lazygit"

    echo ""
}

# Normalize session names
_dev_normalize_session_name() {
    local name="$1"
    if [[ ! "$name" =~ ^${DEV_SESSION_PREFIX} ]]; then
        echo "${DEV_SESSION_PREFIX}${name}"
    else
        echo "$name"
    fi
}

# Get display name (without prefix)
_dev_display_name() {
    local session_name="$1"
    echo "${session_name#${DEV_SESSION_PREFIX}}"
}

# Validate session name
_dev_validate_name() {
    local name="$1"
    if [[ -z "$name" ]]; then
        echo -e "${RED}Error: Session name cannot be empty${NC}"
        return 1
    fi
    if [[ "$name" =~ [^a-zA-Z0-9_-] ]]; then
        echo -e "${RED}Error: Session name can only contain letters, numbers, hyphens, and underscores${NC}"
        return 1
    fi
    if [[ "$name" == __* ]]; then
        echo -e "${RED}Error: names starting with __ are reserved for dev itself${NC}"
        return 1
    fi
    return 0
}

# Check if tmux is available
_dev_check_tmux() {
    if ! _dev_has_command tmux; then
        echo -e "${RED}Error: tmux is not installed${NC}"
        echo -e "${YELLOW}Install with: brew install tmux${NC}"
        return 1
    fi
    return 0
}


_dev_session_not_found() {
    local display_name="$1"
    echo -e "${RED}✗ Session '${display_name}' not found${NC}"
    echo -e "${YELLOW}Tip: Run 'dev ls' to see active sessions${NC}"
    return 1
}

# Windows are numbered from 1 on any config, as `dev help` and the grid's
# `prefix N` promise: new-session puts the first window at the server's
# base-index, 0 on a stock config, which left `prefix 1` reaching nothing.
_dev_number_from_one() {
    local session_name="$1"
    tmux set-option -t "=${session_name}:" base-index 1
    local first_index=$(tmux display-message -p -t "=${session_name}:" '#{window_index}')
    [[ "$first_index" == "1" ]] || tmux move-window -s "=${session_name}:${first_index}" -t "=${session_name}:1"
}

# The windows `dev <name>` creates, one per line: DEV_WINDOWS (comma list) or
# the default four. Checked before anything is built: a name tmux cannot
# target would leave a half-made session, and prefix 1-9 reaches only nine.
_dev_window_names() {
    local -a names=(${(s:,:)$(_dev_cfg windows)})
    local name
    for name in "${names[@]}"; do
        if [[ -z "$name" || "$name" =~ [^a-zA-Z0-9_-] ]]; then
            echo -e "${RED}Error: invalid window name in DEV_WINDOWS: '${name}' (letters, numbers, - and _ only)${NC}" >&2
            return 1
        fi
    done
    if (( ${#names} > 9 )); then
        echo -e "${RED}Error: DEV_WINDOWS lists ${#names} windows; prefix 1-9 reaches nine${NC}" >&2
        return 1
    fi
    print -rl -- "${names[@]}"
}

# For options that take a value: `shift 2` without one fails without
# shifting in zsh, and the option loop would never end.
_dev_need_value() {
    (( $2 >= 2 )) && return 0
    echo -e "${RED}Error: $1 needs a value${NC}" >&2
    return 1
}

# A count of seconds or a percentage given on the command line: digits, with
# at most one decimal point, and more than zero.
_dev_positive_number() {
    if [[ "$2" == (<->|<->.<->|.<->) ]] && (( $2 > 0 )); then
        return 0
    fi
    echo -e "${RED}Error: $1 takes a positive number, not '$2'${NC}" >&2
    return 1
}

# A value tmux would otherwise expand as a format (-n, -c, -T, display-message
# text): `#S` in a path became the session name and the tab opened in $HOME.
_dev_tmux_literal() {
    print -r -- "${1//\#/##}"
}

# Sets branch and changes in the caller for a workspace directory. A missing
# directory or a git that fails says so: "clean" would make a broken
# workspace look safe to remove.
_dev_workspace_git() {
    local workspace="$1" porcelain line oid="" tracking="" plus="" minus=""
    # Background dashboard refreshes must not take index.lock during a commit.
    local -x GIT_OPTIONAL_LOCKS=0
    if [[ ! -d "$workspace" ]]; then
        branch="-" changes="missing"
        return 1
    fi
    # One snapshot of the branch, its tracking ref and the working tree.
    # A user's status.showUntrackedFiles=no must not hide files from remove.
    if ! porcelain="$(git -C "$workspace" status --porcelain=v2 --branch --ahead-behind --untracked-files=normal 2>/dev/null)"; then
        branch="-" changes="git error"
        return 1
    fi
    changes=0
    branch="-"
    for line in "${(@f)porcelain}"; do
        case "$line" in
            '# branch.oid '*) oid="${line#*oid }"; [[ "$oid" == '(initial)' ]] && oid="" ;;
            '# branch.head '*) branch="${line#*head }" ;;
            '# branch.upstream '*) tracking="${line#*upstream }" ;;
            '# branch.ab '*)
                if [[ "$line" =~ '^# branch\.ab \+([0-9]+) -([0-9]+)$' ]]; then
                    plus="$match[1]" minus="$match[2]"
                fi ;;
            '# '*) ;;  # Git may add more headers.
            *) (( ++changes )) ;;
        esac
    done
    if [[ "$branch" == "(detached)" ]]; then
        branch="(detached $(git -C "$workspace" rev-parse --short HEAD 2>/dev/null))"
    fi
    [[ "$2" == --lane ]] && git_fields=("$oid" "$tracking" "$plus" "$minus")
    return 0
}

# Free text kept in tmux options (paths, settings, commands) is stored
# hex-encoded. tmux 3.3-3.4 rewrite values on the way out — `$` comes back as
# `\$`, and in a non-UTF-8 locale every non-ASCII character as `_` — so a raw
# path or launch command would not survive the round trip. Values tmux itself
# must read in formats (workspace ids, pane and session ids) are plain ASCII and
# stay as they are. Unencoded values from older builds are read as they are.
_dev_text_set() {
    local value="${@[-1]}"
    if [[ -z "$value" ]]; then
        tmux set-option "${@[1,-2]}" ""
    else
        tmux set-option "${@[1,-2]}" "hex:$(print -rn -- "$value" | od -An -v -tx1 | tr -d ' \n')"
    fi
}

_dev_text_get() {
    local value hex out=""
    value="$(tmux show-options -qv "$@" 2>/dev/null)" || return 1
    if [[ "$value" == hex:* ]]; then
        hex="${value#hex:}"
        while [[ -n "$hex" ]]; do
            out+="\\x${hex[1,2]}"
            hex="${hex[3,-1]}"
        done
        print -rn -- "${(g::)out}"
        print
    else
        print -r -- "$value"
    fi
}

_dev_slug() {
    print -r -- "${1//[^a-zA-Z0-9_-]/-}"
}

# The main checkout of the repo containing the current directory, from any of
# its worktrees: --show-toplevel would name the worktree instead.
_dev_repo_root() {
    local common
    common="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 1
    common="${common:A}"
    if [[ "${common:t}" == ".git" ]]; then
        print -r -- "${common:h}"
    else
        print -r -- "$common"
    fi
}

# One usable worktree path per line, main checkout first. NUL-separated
# porcelain, because a path may contain a newline; a record starts at its
# `worktree` line. Bare entries have no checkout, and a prunable one's
# directory is gone, so neither can be a tab.
_dev_worktrees() {
    local repo="$1" field wt_path="" skip=""
    local -a fields=("${(@0)$(git -C "$repo" worktree list --porcelain -z)}")
    for field in "${fields[@]}" "worktree "; do
        if [[ "$field" == "worktree "* ]]; then
            if [[ -n "$wt_path" && -z "$skip" ]]; then
                if [[ -d "$wt_path" ]]; then
                    print -r -- "$wt_path"
                else
                    print -r -- "Skipping ${wt_path}: directory not found" >&2
                fi
            elif [[ -n "$wt_path" && "$skip" == prunable* ]]; then
                print -r -- "Skipping ${wt_path}: ${skip}" >&2
            fi
            wt_path="${field#worktree }" skip=""
        elif [[ "$field" == bare || "$field" == prunable* ]]; then
            skip="$field"
        fi
    done
}

# The grid's workspaces as "path<TAB>label" lines, label possibly empty: from
# grid_cmd if configured, else the repo's .dev-grid, else git. .dev-grid is
# read as data and never executed (D7): a cloned repo must not be able to run
# code through it. A failing grid_cmd is an error, never a fall back to the
# other sources (D12) — a plausible grid from the wrong source is worse.
_dev_workspace_source() {
    local repo="$1" grid_cmd="$(_dev_cfg grid_cmd)" source="" out rc
    if [[ -n "$grid_cmd" ]]; then
        out="$(cd "$repo" && sh -c "$grid_cmd")"
        rc=$?
        if (( rc )); then
            echo -e "${RED}Error: grid_cmd exited ${rc}: ${grid_cmd}${NC}" >&2
            return 1
        fi
        if [[ -z "$out" ]]; then
            echo -e "${RED}Error: grid_cmd printed no workspaces: ${grid_cmd}${NC}" >&2
            return 1
        fi
        source="grid_cmd"
    elif [[ -f "${repo}/.dev-grid" ]]; then
        out="$(< "${repo}/.dev-grid")"
        source=".dev-grid"
    else
        local wt
        for wt in ${(f)"$(_dev_worktrees "$repo")"}; do
            print -r -- "${wt}"$'\t'
        done
        return 0
    fi
    local line entry_path label skipped=0 used=0
    for line in "${(@f)out}"; do
        [[ -z "${line//[[:space:]]/}" || "$line" == \#* ]] && continue
        entry_path="${line%%$'\t'*}"
        [[ "$line" == *$'\t'* ]] && label="${line#*$'\t'}" || label=""
        [[ "$entry_path" == /* ]] || entry_path="${repo}/${entry_path}"
        if [[ ! -d "$entry_path" ]]; then
            echo -e "${YELLOW}⚠ Skipping ${entry_path}: not a directory (${source})${NC}" >&2
            (( skipped++ ))
            continue
        fi
        print -r -- "${entry_path:A}"$'\t'"${label}"
        (( used++ ))
    done
    if (( ! used )); then
        echo -e "${RED}Error: no usable workspaces in ${source}: $(_dev_plural $skipped entry) skipped${NC}" >&2
        return 1
    fi
}

# The source's workspaces after --filter (a substring of the label or the
# directory name) and --limit, as the grid was built with them.
_dev_workspace_entries() {
    local repo="$1" filter="$2" limit="$3" entries
    entries="$(_dev_workspace_source "$repo")" || return 1
    local -a all=(${(f)entries}) kept
    local entry name
    for entry in "${all[@]}"; do
        name="${entry#*$'\t'}"
        [[ -n "$name" ]] || name="${${entry%%$'\t'*}:t}"
        [[ -z "$filter" || "$name" == *"$filter"* || "${${entry%%$'\t'*}:t}" == *"$filter"* ]] && kept+=("$entry")
    done
    if [[ -n "$filter" ]] && (( ! ${#kept} )); then
        echo -e "${RED}Error: --filter '${filter}' matches none of the ${#all} workspaces${NC}" >&2
        return 1
    fi
    [[ -n "$limit" ]] && kept=("${kept[@]:0:$limit}")
    print -rl -- "${kept[@]}"
}

# Over the cap on a terminal: the user picks up to nine. When the list came
# from git, the choice is written to .dev-grid (kept out of git: it is one
# person's working set). A .dev-grid or grid_cmd is the user's own list, with
# comments and labels a rewrite would lose, so it is used for this build only.
_dev_grid_select() {
    local repo="$1"
    shift
    local -a entries=("$@") picked
    local i answer token from to n
    echo -e "${YELLOW}${#entries} workspaces, but a grid holds 9 tabs (prefix 1-9):${NC}" >&2
    for (( i = 1; i <= ${#entries}; i++ )); do
        printf "  %2d) %s\n" "$i" "${${entries[i]%%$'\t'*}:t}" >&2
    done
    print -n "Pick up to 9 (e.g. 1 3 5-7): " >&2
    read -r answer || return 1
    for token in ${=answer}; do
        if [[ "$token" =~ '^([0-9]+)-([0-9]+)$' ]]; then
            from="${match[1]}" to="${match[2]}"
        elif [[ "$token" =~ '^[0-9]+$' ]]; then
            from="$token" to="$token"
        else
            echo -e "${RED}Error: '${token}' is not a number or a range${NC}" >&2
            return 1
        fi
        for (( n = from; n <= to; n++ )); do
            if (( n < 1 || n > ${#entries} )); then
                echo -e "${RED}Error: ${n} is not in 1-${#entries}${NC}" >&2
                return 1
            fi
            (( ${picked[(Ie)$n]} )) || picked+=("$n")
        done
    done
    if (( ! ${#picked} || ${#picked} > 9 )); then
        echo -e "${RED}Error: pick between 1 and 9 workspaces${NC}" >&2
        return 1
    fi
    local entry label
    if [[ -n "$(_dev_cfg grid_cmd)" || -e "${repo}/.dev-grid" ]]; then
        local source=".dev-grid"
        [[ -n "$(_dev_cfg grid_cmd)" ]] && source="grid_cmd"
        for n in "${picked[@]}"; do
            print -r -- "${entries[n]}"
        done
        echo -e "${YELLOW}Your choice is not saved: the list is your ${source}. Trim it to 9 to skip this question${NC}" >&2
        return 0
    fi
    : > "${repo}/.dev-grid" || return 1
    for n in "${picked[@]}"; do
        entry="${entries[n]}"
        label="${entry#*$'\t'}"
        print -r -- "${entry%%$'\t'*}${label:+$'\t'$label}" >> "${repo}/.dev-grid"
        print -r -- "$entry"
    done
    local exclude="$(git -C "$repo" rev-parse --git-path info/exclude)"
    [[ "$exclude" == /* ]] || exclude="${repo}/${exclude}"
    mkdir -p "${exclude:h}"
    grep -qxF '.dev-grid' "$exclude" 2>/dev/null || print -r -- '.dev-grid' >> "$exclude"
    echo -e "${GREEN}✓ Saved to ${repo}/.dev-grid${NC}" >&2
}

_dev_sha1() {
    print -rn -- "$1" | git hash-object --stdin
}

# Stamped on every grid tab. The ids are derived from paths, never stored, so
# a grid rebuilt after a reboot gets the same ones and each agent resumes its
# own conversation. The session id is a SHA-1 shaped as a version-5 UUID,
# which is what `claude --session-id` takes.
_dev_sid_for() {
    local h="$(_dev_sha1 "$1")"
    local variant="$(( (16#${h[17]} & 3) | 8 ))"
    local sid="${h[1,8]}-${h[9,12]}-5${h[14,16]}-$(( [##16] variant ))${h[18,20]}-${h[21,32]}"
    print -r -- "${(L)sid}"
}

# Where `dev agent reset` keeps a workspace's conversation generation: one file
# per conversation key, named by its hash, holding a number. No file is
# generation 0, the id every version before reset derived.
_dev_agent_generation_file() {
    print -r -- "${XDG_STATE_HOME:-$HOME/.local/state}/dev-session-manager/agent-generations/$(_dev_sha1 "$1")"
}

_dev_agent_generation() {
    local file="$(_dev_agent_generation_file "$1")" n=0
    [[ -r "$file" ]] && n="$(<"$file")"
    [[ "$n" == <-> ]] || n=0
    print -r -- "$n"
}

# Moves a conversation key to its next generation, so the id derived from it
# is new: used by `dev agent reset` and `dev grid kill --fresh`. With --fresh
# it also leaves a mark the next grid build turns into @dev_agent_fresh: the
# kill takes the tab's own options with it, and agy and kimi resume by
# --continue, not by id.
_dev_agent_next_generation() {
    local file="$(_dev_agent_generation_file "$1")"
    mkdir -p "${file:h}" || return 1
    print -r -- "$(( $(_dev_agent_generation "$1") + 1 ))" > "$file" || return 1
    rm -f "${file}.current"
    [[ "$2" == --fresh ]] && : > "${file}.fresh"
    return 0
}

# The generation a key's conversation is on: the newest, unless `dev agent
# resume` went back to an earlier one, which it keeps beside the newest in a
# .current file. The newest is kept apart so a later reset is always new.
_dev_agent_current_generation() {
    local n="$(_dev_agent_generation "$1")" current
    local file="$(_dev_agent_generation_file "$1").current"
    [[ -r "$file" ]] && current="$(<"$file")"
    if [[ "$current" == <-> ]] && (( current <= n )); then
        print -r -- "$current"
    else
        print -r -- "$n"
    fi
}

# A workspace's conversation id: derived from its key, so /exit, a reboot and
# a rebuilt grid all resume the same conversation, until a reset moves it on.
_dev_agent_sid() {
    _dev_agent_sid_at "$1" "$(_dev_agent_current_generation "$1")"
}

# The id a key derived at a given generation: every earlier conversation of a
# tab can be found again, for `dev agent history`.
_dev_agent_sid_at() {
    local key="$1"
    (( $2 )) && key+="#$2"
    _dev_sid_for "$key"
}

# The file Claude keeps a conversation in. Found by its id, which is unique,
# rather than by Claude's name for the workspace's folder: that rule is
# Claude's own, and keeps some characters ('.') but not others.
_dev_claude_conversation_file() {
    local -a files=("${CLAUDE_CONFIG_DIR:-$HOME/.claude}"/projects/*/"$1".jsonl(N.om))
    (( ${#files} )) && print -r -- "${files[1]}"
}

# A JSON string's text, from just after its opening quote: up to the first
# quote not escaped, with its escapes read. A line break reads as a space, so
# the text stays on one line.
_dev_json_text() {
    setopt localoptions extendedglob
    local rest="$1" out="" c
    while [[ -n "$rest" ]]; do
        c="${rest[1]}"
        if [[ "$c" == '"' ]]; then
            break
        elif [[ "$c" == '\' ]]; then
            case "${rest[2]}" in
                n|t|r) out+=" " ;;
                *) out+="${rest[2]}" ;;
            esac
            rest="${rest[3,-1]}"
        else
            # Plain text up to the next quote or backslash, in one step.
            local plain="${rest%%[\"\\]*}"
            out+="$plain"
            rest="${rest[${#plain}+1,-1]}"
        fi
    done
    print -r -- "$out"
}

# The last value Claude wrote for a field of a line type, or nothing. Claude
# writes its title and last prompt again after each turn, so only the file's
# last 4 MB are read: a long conversation passes a gigabyte, and macOS grep
# takes seconds to read that much.
_dev_jsonl_last() {
    local line="$(tail -c 4194304 "$1" 2>/dev/null | grep -a -F "\"type\":\"$2\",\"$3\":\"" | tail -1)"
    [[ -n "$line" ]] || return 0
    _dev_json_text "${line#*\"$3\":\"}"
}

# The first thing typed in a conversation, cut to 80 characters. Claude writes
# lines as from the user that nobody typed: notices and a summary after
# compaction (marked), a slash command and its output (in tags), an
# interruption (in brackets), tool results (not text). Those are skipped.
# The first prompt is near the top, so only the first 4 MB are read: a long
# conversation passes a gigabyte, and macOS grep takes seconds to read that.
_dev_jsonl_first_prompt() {
    local line text
    head -c 4194304 "$1" 2>/dev/null \
        | grep -a -F -e '"role":"user","content":"' -e '"role":"user","content":[{"type":"text","text":"' \
        | grep -a -v -F -e '"isMeta":true' -e '"isCompactSummary":true' \
        | while IFS= read -r line; do
            line="${line#*\"role\":\"user\",\"content\":}"
            if [[ "$line" == '"'* ]]; then
                line="${line#\"}"
            else
                line="${line#\[\{\"type\":\"text\",\"text\":\"}"
            fi
            text="$(_dev_json_text "$line")"
            [[ -z "${text//[[:space:]]/}" || "$text" == '<'* || "$text" == '[Request interrupted'* ]] && continue
            (( ${#text} > 80 )) && text="${text[1,79]}…"
            print -r -- "$text"
            break
        done
}

# What a conversation was about, from Claude's file: when it last changed, its
# title (one given with /rename first), the last thing typed and the first,
# separated by \x1f. Fails, printing nothing, when there is no file. Claude's format is not a
# published interface: a field it no longer writes leaves that part empty.
# Remembered per file, size and time, so a dashboard redraw reads nothing again.
typeset -gA _dev_summary_cache
_dev_conversation_summary() {
    local file="$(_dev_claude_conversation_file "$1")"
    [[ -n "$file" ]] || return 1
    zmodload -F zsh/stat b:zstat 2>/dev/null
    zmodload zsh/datetime 2>/dev/null
    local -A st
    zstat -H st -- "$file" 2>/dev/null || return 1
    local cache_key="${file}:${st[size]}:${st[mtime]}"
    if [[ -z "${_dev_summary_cache[$cache_key]+set}" ]]; then
        local updated title
        strftime -s updated '%b %d %H:%M' "${st[mtime]}"
        title="$(_dev_jsonl_last "$file" custom-title customTitle)"
        [[ -n "$title" ]] || title="$(_dev_jsonl_last "$file" ai-title aiTitle)"
        _dev_summary_cache[$cache_key]="${updated}"$'\x1f'"${title}"$'\x1f'"$(_dev_jsonl_last "$file" last-prompt lastPrompt)"$'\x1f'"$(_dev_jsonl_first_prompt "$file")"
    fi
    print -r -- "${_dev_summary_cache[$cache_key]}"
}

# What to call a conversation: its title, or else the first thing typed, or
# else the last, quoted as typed.
_dev_conversation_name() {
    local title="$1" last="$2" first="$3"
    if [[ -n "$title" ]]; then
        print -r -- "$title"
    elif [[ -n "$first" ]]; then
        print -r -- "\"${first}\""
    elif [[ -n "$last" ]]; then
        print -r -- "\"${last}\""
    fi
    return 0
}

# A summary in a few words: what to call it, then the time.
_dev_conversation_line() {
    local updated title last first
    IFS=$'\x1f' read -r updated title last first <<< "$1"
    [[ -n "$updated" ]] || return 0
    local what="$(_dev_conversation_name "$title" "$last" "$first")"
    print -r -- "${what:+${what} · }${updated}"
}

_dev_stamp_workspace() {
    local target="$1" wt_path="$2" repo="$3" label="$4"
    local path_hash="$(_dev_sha1 "$wt_path")"
    _dev_text_set -w -t "$target" @dev_workspace "$wt_path"
    # Kept apart from the window name, which tmux reports escaped, and
    # differently by version (3.8 doubles a backslash, 3.4 does not).
    [[ -n "$label" ]] && _dev_text_set -w -t "$target" @dev_label "$label"
    tmux set-option -w -t "$target" @dev_ws_id "$(_dev_slug "${wt_path:t}")-${path_hash[1,4]}"
    _dev_stamp_agent "$target" "dev-grid:${repo}:${wt_path}"
}

# A window's conversation: its key, the id the key's generation derives, and
# a one-start skip of --continue left by `dev grid kill --fresh` or a reset
# whose window was gone.
_dev_stamp_agent() {
    local target="$1" key="$2"
    _dev_text_set -w -t "$target" @dev_agent_key "$key"
    tmux set-option -w -t "$target" @dev_agent_sid "$(_dev_agent_sid "$key")"
    local fresh_mark="$(_dev_agent_generation_file "$key").fresh"
    if [[ -e "$fresh_mark" ]]; then
        tmux set-option -w -t "$target" @dev_agent_fresh 1
        rm -f "$fresh_mark"
    fi
}

# The coordinator's conversation key and session name. Its id comes from the
# key's generation like a tab's, so --fresh and a reset can move it on.
_dev_coordinator_key() {
    print -r -- "dev-grid:${1}:coordinator"
}

_dev_coordinator_name() {
    print -r -- "coord-${1#${DEV_SESSION_PREFIX}}"
}

# The coordinator's current conversation id, if it ever ran: from its
# session, or else the id its key derives, when that conversation is on disk.
# Empty for one never started, so nobody is told to resume nothing.
_dev_coordinator_old_sid() {
    local name="$1" key="$2" sid
    sid="$(tmux show-options -w -t "=${name}:" -qv @dev_agent_sid 2>/dev/null)"
    if [[ -z "$sid" ]]; then
        sid="$(_dev_agent_sid "$key")"
        [[ -n "$(_dev_claude_conversation_file "$sid")" ]] || sid=""
    fi
    print -r -- "$sid"
}

_dev_grid_build() {
    local repo session_name="" stamp filter="" limit=""
    while (( $# )); do
        case "$1" in
            --filter) _dev_need_value "$1" $# || return 1; filter="$2"; shift 2 ;;
            --limit) _dev_need_value "$1" $# || return 1; limit="$2"; shift 2 ;;
            --session) _dev_need_value "$1" $# || return 1; session_name="$2"; shift 2 ;;
            *) echo -e "${RED}Error: unknown option $1${NC}"; return 1 ;;
        esac
    done
    if [[ -n "$limit" && ! "$limit" =~ '^[1-9]$' ]]; then
        echo -e "${RED}Error: --limit takes 1-9 (prefix 1-9 reaches nine tabs), not '${limit}'${NC}"
        return 1
    fi
    if [[ -n "$session_name" ]]; then
        _dev_validate_name "$session_name" || return 1
        # dev-<name>, like every session dev makes: dev ls, attach and kill
        # only look there.
        session_name="$(_dev_normalize_session_name "$session_name")"
    fi
    if ! repo="$(_dev_repo_root)"; then
        echo -e "${RED}Error: not a git repository: ${PWD}${NC}"
        return 1
    fi
    # A repo has one grid. Found by stamp, under whatever name it was built:
    # `dev` reaches a `--session` grid too, and a second one is refused.
    local -a stamped=(${(f)"$(_dev_grid_sessions "$repo")"})
    if (( ${#stamped} > 1 )); then
        _dev_grid_ambiguous "$repo" "${stamped[@]}"
        return 1
    fi
    if (( ${#stamped} == 1 )); then
        if [[ -n "$session_name" && "$session_name" != "${stamped[1]}" ]]; then
            echo -e "${RED}✗ ${repo} already has a grid: ${stamped[1]}${NC}"
            echo -e "  Open it with ${BLUE}dev grid${NC}, or close it first with ${BLUE}dev grid kill${NC}"
            return 1
        fi
        session_name="${stamped[1]}"
    fi
    [[ -n "$session_name" ]] || session_name="${DEV_SESSION_PREFIX}$(_dev_slug "${repo:t}")-grid"
    local display_name=$(_dev_display_name "$session_name")

    # The stamp, not the name, says a session is this repo's grid: `dev
    # myrepo-grid` makes a role session with exactly this name, and adopting it
    # would put `frontend` where the first workspace belongs.
    if tmux has-session -t "=${session_name}" 2>/dev/null; then
        stamp="$(_dev_text_get -t "=${session_name}:" @dev_grid)"
        if [[ "$stamp" == "$repo" ]]; then
            # Report drift, never act on it: a removed worktree's tab may hold
            # unsaved work, and new ones are added only when asked.
            local -a added removed
            local -A labels_of
            if ! _dev_grid_drift "$repo" "$session_name" 2>/dev/null; then
                echo -e "${YELLOW}⚠ Could not read the workspace list, so new or removed worktrees were not checked${NC}"
            elif (( ${#added} + ${#removed} )); then
                echo -e "${YELLOW}⚠ $(_dev_plural ${#added} workspace) added, ${#removed} removed — run 'dev grid sync' / 'dev grid prune'${NC}"
            fi
            _dev_attach_session "$session_name" "Attaching to grid: ${display_name}"
            return
        elif [[ -z "$stamp" ]]; then
            echo -e "${RED}✗ '${session_name}' exists but is not a workspace grid${NC}"
            echo ""
            echo -e "  Attach to it:   ${BLUE}dev attach ${display_name}${NC}"
            echo -e "  Or remove it:   ${BLUE}dev kill ${display_name}${NC}"
            echo -e "  Then re-run:    ${BLUE}dev grid${NC}"
            echo -e "  Or build under another name: ${BLUE}dev grid --session <name>${NC}"
        else
            echo -e "${RED}✗ '${session_name}' is the grid of ${stamp}${NC}"
            echo -e "  Remove it with ${BLUE}dev kill ${display_name}${NC}, or rename this repo's directory"
        fi
        return 1
    fi

    local entries
    entries="$(_dev_workspace_entries "$repo" "$filter" "$limit")" || return 1
    local -a picked=(${(f)entries})
    if (( ${#picked} == 0 )); then
        echo -e "${RED}Error: no usable worktrees in ${repo}${NC}"
        return 1
    fi
    # prefix 1-9 reaches nine tabs. A tenth would quietly need prefix w, and
    # building a subset nobody chose is worse than refusing — so on a terminal
    # the user chooses, and elsewhere it is an error.
    if (( ${#picked} > 9 )); then
        if [[ -t 0 ]]; then
            entries="$(_dev_grid_select "$repo" "${picked[@]}")" || return 1
            picked=(${(f)entries})
        else
            echo -e "${RED}Error: ${#picked} worktrees, but a grid holds 9 tabs (prefix 1-9)${NC}"
            echo -e "${YELLOW}Run 'dev grid' on a terminal to choose, or use --filter / --limit / a .dev-grid file${NC}"
            return 1
        fi
    fi
    local -a paths=() labels=()
    local entry
    for entry in "${picked[@]}"; do
        paths+=("${entry%%$'\t'*}")
        labels+=("${${entry#*$'\t'}:-${${entry%%$'\t'*}:t}}")
    done

    echo -e "${GREEN}Creating grid: ${display_name}${NC}"
    tmux new-session -d -s "$session_name" -n "$(_dev_tmux_literal "${labels[1]}")" -c "$(_dev_tmux_literal "${paths[1]}")"
    _dev_number_from_one "$session_name"
    _dev_text_set -t "=${session_name}:" @dev_grid "$repo"
    [[ -n "$filter" ]] && _dev_text_set -t "=${session_name}:" @dev_grid_filter "$filter"
    [[ -n "$limit" ]] && tmux set-option -t "=${session_name}:" @dev_grid_limit "$limit"
    _dev_stamp_workspace "=${session_name}:1" "${paths[1]}" "$repo" "${labels[1]}"
    local i
    local -a failed=()
    for (( i = 2; i <= ${#paths}; i++ )); do
        _dev_grid_open_tab "$session_name" "$i" "${paths[i]}" "$repo" "${labels[i]}" 2>/dev/null || failed+=("${paths[i]:t}")
    done
    if (( ${#failed} )); then
        echo -e "${RED}✗ Could not open a tab for: ${(j:, :)failed}${NC}"
        echo -e "${YELLOW}Free a tab number and run 'dev grid sync'${NC}"
    fi
    tmux select-window -t "=${session_name}:1"
    _dev_attach_session "$session_name" "Created $(_dev_plural ${#paths} tab), one per worktree"
}

# A session's windows as "id<US>index<US>workspace<US>ws id<US>agent started<US>
# name" rows. Built here rather than by one list-windows format: tmux 3.4
# rewrites control characters in format output (\x1f comes out as "\037"),
# and a printable separator can appear in a path or a name. So tmux is asked
# only for ids, numbers and the name — last, where any character is safe — and
# each option is read on its own.
# A tab's label as dev gave it, or its window name for a window dev did not
# label (made by an older dev, or by hand).
_dev_window_label() {
    local label="$(_dev_text_get -w -t "$1" @dev_label)"
    print -r -- "${label:-$2}"
}

_dev_window_table() {
    local window_id index name us=$'\x1f'
    tmux list-windows -t "=${1}:" -F '#{window_id}|#{window_index}|#{window_name}' 2>/dev/null |
        while IFS='|' read -r window_id index name; do
            [[ -n "${2:-}" && "$window_id" != "$2" ]] && continue
            print -r -- "${window_id}${us}${index}${us}$(_dev_text_get -w -t "$window_id" @dev_workspace)${us}$(tmux show-options -w -t "$window_id" -qv @dev_ws_id)${us}$(tmux show-options -w -t "$window_id" -qv @dev_agent_started)${us}$(_dev_window_label "$window_id" "$name")"
        done
}

# Every session stamped as a repo's grid — found by stamp, never by name.
_dev_grid_sessions() {
    local repo="$1" session_id name
    tmux list-sessions -F '#{session_id}|#{session_name}' 2>/dev/null |
        while IFS='|' read -r session_id name; do
            [[ "$(_dev_text_get -t "$session_id" @dev_grid)" == "$repo" ]] && print -r -- "$name"
        done
}

_dev_grid_ambiguous() {
    local repo="$1"
    shift
    echo -e "${RED}✗ More than one session is stamped as the grid of ${repo}: ${(j:, :)@}${NC}" >&2
    echo -e "${YELLOW}Close the extra one with 'dev kill <name>'${NC}" >&2
}

# The repo's one grid, or nothing; two is an error, never a guess (D15).
_dev_grid_session() {
    local -a stamped=(${(f)"$(_dev_grid_sessions "$1")"})
    if (( ${#stamped} > 1 )); then
        _dev_grid_ambiguous "$1" "${stamped[@]}"
        return 1
    fi
    print -r -- "${stamped[1]}"
}

# Sets repo and grid_session in the caller, or explains why it cannot.
_dev_grid_locate() {
    if ! repo="$(_dev_repo_root)"; then
        echo -e "${RED}Error: not a git repository: ${PWD}${NC}"
        return 1
    fi
    grid_session="$(_dev_grid_session "$repo")" || return 1
    if [[ -z "$grid_session" ]]; then
        echo -e "${RED}No grid for ${repo}${NC}"
        echo -e "${YELLOW}Run 'dev grid' to build one${NC}"
        return 1
    fi
}

_dev_grid_status() {
    local repo grid_session
    _dev_grid_locate || return 1
    local us=$'\x1f'
    local -a rows=(${(f)"$(_dev_window_table "$grid_session")"})
    local window_id index workspace ws_id started name branch changes row width=9 bwidth=6
    for row in "${rows[@]}"; do
        name="${row##*${us}}"
        (( ${#name} > width )) && width=${#name}
    done
    local -a out_rows
    for row in "${rows[@]}"; do
        IFS="$us" read -r window_id index workspace ws_id started name <<< "$row"
        if [[ -z "$workspace" ]]; then
            branch="-" changes="not a workspace"
        elif _dev_workspace_git "$workspace"; then
            (( changes )) && changes="${changes} changed" || changes="clean"
        fi
        (( ${#branch} > bwidth )) && bwidth=${#branch}
        out_rows+=("${index}${us}${name}${us}${branch}${us}${changes}")
    done
    printf "  %-3s %-${width}s  %-${bwidth}s  %s\n" "#" "workspace" "branch" "state"
    for row in "${out_rows[@]}"; do
        IFS="$us" read -r index name branch changes <<< "$row"
        printf "  %-3s %-${width}s  %-${bwidth}s  %s\n" "$index" "$name" "$branch" "$changes"
    done
}

# The worktree that has the branch checked out, if any.
_dev_worktree_for_branch() {
    local repo="$1" branch="$2" field wt_path=""
    for field in "${(@0)$(git -C "$repo" worktree list --porcelain -z)}"; do
        case "$field" in
            "worktree "*) wt_path="${field#worktree }" ;;
            "branch refs/heads/${branch}") print -r -- "$wt_path"; return ;;
        esac
    done
}

_dev_grid_add() {
    local branch="$1"
    if [[ "$branch" == "--prompt" ]]; then
        _dev_grid_add_prompt
        return
    fi
    if [[ -z "$branch" ]]; then
        echo -e "${RED}Usage: dev grid add <branch>${NC}"
        return 1
    fi
    if ! git check-ref-format --branch "$branch" &>/dev/null; then
        echo -e "${RED}Error: '${branch}' is not a valid branch name${NC}"
        return 1
    fi
    local repo grid_session
    _dev_grid_locate || return 1

    local wt_path="$(_dev_worktree_for_branch "$repo" "$branch")"
    local index workspace
    if [[ -n "$wt_path" ]]; then
        local window_id ws_id started name us=$'\x1f'
        while IFS="$us" read -r window_id index workspace ws_id started name; do
            if [[ "$workspace" == "$wt_path" ]]; then
                _dev_grid_show_tab "$grid_session" "$index"
                echo -e "${BLUE}${branch} is already tab ${index}${NC}"
                return 0
            fi
        done < <(_dev_window_table "$grid_session")
    fi

    local free="$(_dev_grid_free_indexes "$grid_session" | head -1)"
    if [[ -z "$free" ]]; then
        echo -e "${RED}Error: the grid already has 9 tabs (prefix 1-9)${NC}"
        return 1
    fi

    if [[ -z "$wt_path" ]]; then
        wt_path="$(_dev_create_worktree "$repo" "$branch")" || return 1
    fi

    if ! _dev_grid_open_tab "$grid_session" "$free" "$wt_path" "$repo"; then
        echo -e "${RED}Error: could not open tab ${free} for ${branch}${NC}"
        return 1
    fi
    _dev_grid_show_tab "$grid_session" "$free"
    echo -e "${GREEN}✓ ${branch} is tab ${free}${NC}"
}

# What prefix N runs in its popup. The branch is read as a line of text, so it
# is only ever data; on failure the popup stays open long enough to read why.
_dev_grid_add_prompt() {
    local branch rc
    print -n "Branch for the new tab: "
    read -r branch || return 0
    [[ -n "$branch" ]] || return 0
    _dev_grid_add "$branch"
    rc=$?
    if (( rc )) && [[ -t 0 ]]; then
        print -n "Press Enter to close "
        read -r
    fi
    return $rc
}

# A configured command (bin/agent-grid, say, which also provisions a database
# and ports) or plain `git worktree add`. The branch is single-quoted into the
# command: git accepts ; $( ) and backticks in branch names. A failing command
# is an error, never a reason to fall back to git and build half a workspace.
_dev_create_worktree() {
    local repo="$1" branch="$2" out wt_path rc
    local create_cmd="$(_dev_cfg worktree_create_cmd)"
    if [[ -n "$create_cmd" ]]; then
        local cmd="$(_dev_fill_template "$create_cmd" branch "${(qq)branch}")"
        out="$(cd "$repo" && sh -c "$cmd")"
        rc=$?
        if (( rc )); then
            echo -e "${RED}Error: the create command exited ${rc}: ${create_cmd}${NC}" >&2
            return 1
        fi
        # An array, not ${${(f)out}[-1]}: one line of output makes that a
        # scalar, and [-1] then takes its last character.
        local -a lines=(${(f)out})
        wt_path="${lines[-1]}"
        # It ran in the repo root, so a relative path is relative to that.
        [[ -z "$wt_path" || "$wt_path" == /* ]] || wt_path="${repo}/${wt_path}"
        if [[ -z "$wt_path" || ! -d "$wt_path" ]]; then
            echo -e "${RED}Error: the create command printed no existing directory: ${create_cmd}${NC}" >&2
            return 1
        fi
    else
        wt_path="${repo:h}/${repo:t}-$(_dev_slug "$branch")"
        if [[ -e "$wt_path" ]]; then
            echo -e "${RED}Error: ${wt_path} already exists${NC}" >&2
            return 1
        fi
        local remote tracked=""
        for remote in ${(f)"$(git -C "$repo" remote)"}; do
            if git -C "$repo" show-ref --verify --quiet "refs/remotes/${remote}/${branch}"; then
                tracked="${remote}/${branch}"
                [[ "$remote" == origin ]] && break
            fi
        done
        if git -C "$repo" show-ref --verify --quiet "refs/heads/${branch}"; then
            git -C "$repo" worktree add -q "$wt_path" "$branch" >&2 || return 1
        elif [[ -n "$tracked" ]]; then
            # Someone's pushed branch: their commits, tracking the remote, not a
            # new branch of the same name cut from whatever HEAD was.
            git -C "$repo" worktree add -q --track -b "$branch" "$wt_path" "$tracked" >&2 || return 1
        else
            # From the HEAD of the worktree you are in (prefix N: the current
            # tab), so a new branch starts from what you were looking at.
            git worktree add -q -b "$branch" "$wt_path" >&2 || return 1
        fi
    fi
    print -r -- "${wt_path:A}"
}

# Fills the {name} placeholders of a command template in one pass: a filled-in
# value is never searched again, so a path containing "{branch}" stays inside
# its quotes. Unknown {...} text is left as it is.
_dev_fill_template() {
    local template="$1" out="" name
    shift
    local -A values=("$@")
    while [[ "$template" == *"{"* ]]; do
        out+="${template%%\{*}"
        template="${template#*\{}"
        name="${template%%\}*}"
        if [[ "$template" == *"}"* ]] && (( ${+values[$name]} )); then
            out+="${values[$name]}"
            template="${template#*\}}"
        else
            out+="{"
        fi
    done
    print -r -- "${out}${template}"
}

# Tab numbers 1-9 not in use, lowest first. New tabs fill these rather than
# appending past 9: existing tabs never move, and every tab stays reachable
# with prefix N.
_dev_grid_free_indexes() {
    local -a used=(${(f)"$(tmux list-windows -t "=${1}:" -F '#{window_index}')"})
    local index
    for index in {1..9}; do
        (( ${used[(Ie)$index]} )) || print -r -- "$index"
    done
}

# Stamps the new window by its id, and only once tmux says it made one: a
# number already taken fails the create, and stamping by number then would
# give the tab already there another worktree's identity and conversation.
_dev_grid_open_tab() {
    local grid_session="$1" index="$2" wt_path="$3" repo="$4" label="${5:-${3:t}}" window_id
    window_id="$(tmux new-window -d -P -F '#{window_id}' -t "=${grid_session}:${index}" -n "$(_dev_tmux_literal "$label")" -c "$(_dev_tmux_literal "$wt_path")")" || return 1
    [[ -n "$window_id" ]] || return 1
    _dev_stamp_workspace "$window_id" "$wt_path" "$repo" "$label"
}

# Worktrees with no tab (into `added`) and tabs whose directory is gone (into
# `removed`, as "window id<US>index<US>path"), for the caller's arrays. A tab
# outside the grid's --filter or --limit is not "removed": only a directory
# that no longer exists is. If the workspace list cannot be read, this fails
# rather than call every tab removed.
_dev_grid_drift() {
    local repo="$1" grid_session="$2" index workspace entry window_id entries us=$'\x1f'
    local filter="$(_dev_text_get -t "=${grid_session}:" @dev_grid_filter)"
    local limit="$(tmux show-options -t "=${grid_session}:" -qv @dev_grid_limit)"
    entries="$(_dev_workspace_entries "$repo" "$filter" "$limit")" || {
        echo -e "${RED}Error: could not read the workspace list; nothing changed${NC}" >&2
        return 1
    }
    local -a worktrees=() tabs=()
    labels_of=()
    for entry in ${(f)entries}; do
        worktrees+=("${entry%%$'\t'*}")
        labels_of[${entry%%$'\t'*}]="${entry#*$'\t'}"
    done
    local ws_id started name
    while IFS="$us" read -r window_id index workspace ws_id started name; do
        [[ -n "$workspace" ]] || continue
        tabs+=("$workspace")
        [[ -d "$workspace" ]] || removed+=("${window_id}${us}${index}${us}${workspace}")
    done < <(_dev_window_table "$grid_session")
    for workspace in "${worktrees[@]}"; do
        (( ${tabs[(Ie)$workspace]} )) || added+=("$workspace")
    done
}

_dev_grid_sync() {
    local dry_run=0 repo grid_session opt
    for opt in "$@"; do
        case "$opt" in
            --dry-run) dry_run=1 ;;
            *) echo -e "${RED}Error: unknown option $opt${NC}" >&2; return 1 ;;
        esac
    done
    _dev_grid_locate || return 1
    local -a added removed free=(${(f)"$(_dev_grid_free_indexes "$grid_session")"})
    local -A labels_of
    _dev_grid_drift "$repo" "$grid_session" || return 1
    if (( ! ${#added} )); then
        echo -e "${GREEN}✓ Nothing to sync${NC}"
        return 0
    fi
    if (( ${#added} > ${#free} )); then
        echo -e "${RED}Error: $(_dev_plural ${#added} "new worktree"), but only ${#free} free tabs (prefix 1-9)${NC}"
        echo -e "${YELLOW}Remove tabs with 'dev grid prune' after 'git worktree remove', or close a tab you no longer need${NC}"
        return 1
    fi
    local i rc=0
    for (( i = 1; i <= ${#added}; i++ )); do
        if (( dry_run )); then
            echo "  would add ${added[i]:t} as tab ${free[i]}"
        else
            if _dev_grid_open_tab "$grid_session" "${free[i]}" "${added[i]}" "$repo" "${labels_of[${added[i]}]}"; then
                echo -e "${GREEN}✓ ${added[i]:t} is tab ${free[i]}${NC}"
            else
                echo -e "${RED}✗ Could not open tab ${free[i]} for ${added[i]:t}${NC}"
                rc=1
            fi
        fi
    done
    return $rc
}

_dev_grid_prune() {
    local dry_run=0 force=0 repo grid_session us=$'\x1f' opt doing
    for opt in "$@"; do
        case "$opt" in
            --dry-run) dry_run=1 ;;
            --force) force=1 ;;
            *) echo -e "${RED}Error: unknown option $opt${NC}"; return 1 ;;
        esac
    done
    _dev_grid_locate || return 1
    local -a added removed
    local -A labels_of
    _dev_grid_drift "$repo" "$grid_session" || return 1
    if (( ! ${#removed} )); then
        echo -e "${GREEN}✓ Nothing to prune${NC}"
        return 0
    fi
    local entry window_id index workspace rc=0
    for entry in "${removed[@]}"; do
        IFS="$us" read -r window_id index workspace <<< "$entry"
        if (( dry_run )); then
            echo "  would remove tab ${index} (${workspace:t})"
            continue
        fi
        if (( ! force )); then
            doing="$(_dev_agent_doing "$(_dev_tab_agent_state "$window_id")")"
            if [[ -n "$doing" ]]; then
                echo -e "${RED}Kept tab ${index}: its agent ${doing}. Pass --force to stop it${NC}"
                rc=1
                continue
            fi
        fi
        if _dev_close_tab "$window_id"; then
            echo -e "${GREEN}✓ Removed tab ${index} (${workspace:t})${NC}"
        else
            echo -e "${RED}✗ Could not remove tab ${index} (${workspace:t})${NC}"
            rc=1
        fi
    done
    return $rc
}

# Closes the whole grid. Like close, it asks first (or needs --force) when an
# agent in it may be mid-turn.
_dev_grid_kill() {
    local dry_run=0 force=0 fresh=0 repo grid_session
    while (( $# )); do
        case "$1" in
            --dry-run) dry_run=1; shift ;;
            --force) force=1; shift ;;
            --fresh) fresh=1; shift ;;
            *) echo -e "${RED}Error: unknown option $1${NC}"; return 1 ;;
        esac
    done
    _dev_grid_locate || return 1
    local session_id="$(tmux display-message -p -t "=${grid_session}:" '#{session_id}')"
    local -a popups=(${(f)"$(_dev_popup_descendants "$session_id")"})
    if (( dry_run )); then
        echo "  would kill ${grid_session} and $(_dev_plural ${#popups} popup)"
        (( fresh )) && echo "  and give every tab's next agent a new conversation"
        return 0
    fi
    local -a busy
    local window_id index doing
    local coord="$(_dev_coordinator_name "$grid_session")"
    if (( ! force )); then
        tmux list-windows -t "=${grid_session}:" -F '#{window_id} #{window_index}' |
            while read -r window_id index; do
                doing="$(_dev_agent_doing "$(_dev_tab_agent_state "$window_id")")"
                [[ -n "$doing" ]] && busy+=("tab ${index}: its agent ${doing}")
            done
        # The kill takes the coordinator too, and it may be mid-turn.
        if tmux has-session -t "=${coord}" 2>/dev/null; then
            doing="$(_dev_agent_doing "$(_dev_agent_capture "$coord" | _dev_agent_screen_state)")"
            [[ -n "$doing" ]] && busy+=("the coordinator: its agent ${doing}")
        fi
    fi
    if (( ${#busy} )); then
        if [[ ! -t 0 ]]; then
            echo -e "${RED}Not killing ${grid_session}: ${(j:; :)busy}. Pass --force to stop them${NC}"
            return 1
        fi
        print -rl -- "Killing ${grid_session} stops every agent in it:" "  ${^busy[@]}"
        local answer
        print -n "Type y to kill it, anything else to keep it: "
        read -r answer
        if [[ "$answer" != (y|Y|yes) ]]; then
            print -r -- "Kept."
            return 0
        fi
    fi
    # Read before the kill: the keys and ids live on the tabs it closes.
    local -a resumes
    if (( fresh )); then
        local key old cmd
        tmux list-windows -t "=${grid_session}:" -F '#{window_id}' | while read -r window_id; do
            key="$(_dev_text_get -w -t "$window_id" @dev_agent_key)"
            [[ -n "$key" ]] || continue
            _dev_agent_next_generation "$key" --fresh || return 1
            old="$(tmux show-options -w -t "$window_id" -qv @dev_agent_sid)"
            cmd="$(tmux show-options -w -t "$window_id" -qv @dev_ai_cmd)"
            if [[ "${${cmd:-$(_dev_agent_cfg ai_cmd)}:t}" == claude && -n "$old" ]]; then
                resumes+=("claude --resume ${old}$(_dev_conversation_line "$(_dev_conversation_summary "$old")" | sed 's/^/   /')")
            fi
        done || return 1
        # The coordinator's conversation too: kept forever, it only grows.
        key="$(_dev_coordinator_key "$repo")"
        old="$(_dev_coordinator_old_sid "$coord" "$key")"
        _dev_agent_next_generation "$key" --fresh || return 1
        if [[ "${$(_dev_agent_cfg ai_cmd):t}" == claude && -n "$old" ]]; then
            resumes+=("claude --resume ${old}   (the coordinator)$(_dev_conversation_line "$(_dev_conversation_summary "$old")" | sed 's/^/   /')")
        fi
    fi
    _dev_kill_session_tree "$session_id" "${popups[@]}"
    echo -e "${GREEN}✓ Killed ${grid_session} (and $(_dev_plural ${#popups} popup))${NC}"
    if (( fresh )); then
        echo -e "${GREEN}✓ The next 'dev' starts every tab's agent in a new conversation${NC}"
        if (( ${#resumes} )); then
            print -rl -- "  The old ones are kept:" "    ${^resumes[@]}"
            echo -e "  To go back to one for good, after 'dev': ${BLUE}dev agent resume <tab>${NC}"
        fi
    fi
    if [[ -n "$REPLY" ]]; then
        tmux kill-session -t "$REPLY"
    fi
}

# The popup sessions of a tab, by the workspace id its popups carry.
_dev_tab_popups() {
    local ws_id="$(tmux show-options -w -t "$1" -qv @dev_ws_id)" sid parent popup_ws
    [[ -n "$ws_id" ]] || return 0
    tmux list-windows -a -F '#{session_id}|#{@dev_parent}|#{@dev_ws_id}' |
        while IFS='|' read -r sid parent popup_ws; do
            [[ -n "$parent" && "$popup_ws" == "$ws_id" ]] && print -r -- "$sid"
        done | sort -u
}

# Closes a tab and its popups. By window id: with renumber-windows on, closing
# one tab renumbers the rest, and an index taken earlier would hit a live tab.
_dev_close_tab() {
    local window_id="$1" sid self=""
    # The popup this runs in, if any, goes last, as in _dev_kill_session_tree.
    [[ -n "$TMUX_PANE" ]] && self="$(tmux display-message -p -t "$TMUX_PANE" '#{session_id}' 2>/dev/null)"
    local -a popups=(${(f)"$(_dev_tab_popups "$window_id")"})
    for sid in "${popups[@]}"; do
        [[ "$sid" == "$self" ]] || tmux kill-session -t "$sid" 2>/dev/null
    done
    tmux kill-window -t "$window_id" || return 1
    if [[ -n "$self" && ${popups[(Ie)$self]} -gt 0 ]]; then
        tmux kill-session -t "$self" 2>/dev/null
    fi
    return 0
}

# Parse a single target before resolving or closing anything. An accidental
# second tab number must never silently replace the intended target.
_dev_grid_target_args() {
    local verb="$1" targets=0
    shift
    while (( $# )); do
        case "$1" in
            --force) force=1 ;;
            --dry-run) dry_run=1 ;;
            --yes)
                if [[ "$verb" != remove ]]; then
                    echo -e "${RED}Error: unknown option $1${NC}" >&2
                    return 1
                fi
                yes=1 ;;
            --pane) _dev_need_value "$1" $# || return 1; pane="$2"; shift; (( ++targets )) ;;
            -*) echo -e "${RED}Error: unknown option $1${NC}" >&2; return 1 ;;
            *) ws="$1"; (( ++targets )) ;;
        esac
        shift
    done
    if (( targets > 1 )); then
        echo -e "${RED}Error: dev grid ${verb} accepts only one tab${NC}" >&2
        return 1
    fi
    return 0
}

# Closes a tab and its popups but keeps its worktree, files and branch, so
# `dev grid sync` opens it again. An agent that is working, waiting for an
# answer, or whose screen dev cannot read could lose a turn, so its tab needs a
# "y" on a terminal or --force.
_dev_grid_close() {
    local ws="" dry_run=0 force=0 pane=""
    _dev_grid_target_args close "$@" || return 1
    local repo grid_session index
    if [[ -n "$pane" ]]; then
        _dev_grid_tab_of_pane "$pane" close || return 1
    else
        _dev_agent_grid || return 1
        index="$(_dev_grid_pick_tab "$ws" "close <tab|label|path> [--force] [--dry-run]")" || return 1
    fi
    local window_id="$(tmux display-message -p -t "=${grid_session}:${index}" '#{window_id}')"
    local label="$(_dev_window_label "$window_id" "$(tmux display-message -p -t "$window_id" '#{window_name}')")"
    local -a popups=(${(f)"$(_dev_tab_popups "$window_id")"})
    if (( dry_run )); then
        print -r -- "  would close tab ${index} (${label}) and $(_dev_plural ${#popups} popup); the worktree is kept"
        return 0
    fi
    local doing="$(_dev_agent_doing "$(_dev_tab_agent_state "$window_id")")"
    if [[ -n "$doing" ]] && (( ! force )); then
        if [[ ! -t 0 ]]; then
            echo -e "${RED}Not closing tab ${index}: its agent ${doing}. Pass --force to stop it${NC}"
            return 1
        fi
        local answer
        print -r -- "Tab ${index} (${label}): its agent ${doing}, and closing stops it"
        print -n "Type y to close, anything else to keep it: "
        read -r answer
        if [[ "$answer" != (y|Y|yes) ]]; then
            print -r -- "Kept."
            return 0
        fi
    fi
    # Printed first: run in the tab it closes, dev goes with it.
    echo -e "${GREEN}✓ Closed tab ${index} (${label}); its worktree is kept, and 'dev grid sync' opens it again${NC}"
    _dev_close_tab "$window_id"
}

# How a close or kill names an agent it would stop mid-turn; empty when the
# agent is idle, dead or absent.
_dev_agent_doing() {
    case "$1" in
        working) print -r -- "is working" ;;
        waiting) print -r -- "is waiting for an answer" ;;
        # An unrecognised screen may be mid-turn.
        unknown) print -r -- "is running, and dev cannot tell whether it is busy" ;;
    esac
}

# Read and send to the same pane, even in a previously split popup. Only
# older sessions without a launch stamp may fall back to the active pane.
_dev_agent_pane() {
    local session="$1" recorded active
    IFS='|' read -r recorded active <<< "$(tmux display-message -p -t "=${session}:" '#{@dev_agent_pane}|#{pane_id}' 2>/dev/null)"
    [[ -n "$active" ]] || return 1
    if [[ -n "$recorded" && "$recorded" != "$active" ]]; then
        [[ "$recorded" == %<-> && "$(tmux display-message -p -t "$recorded" '#{session_name}' 2>/dev/null)" == "$session" ]] || return 1
    fi
    print -r -- "${recorded:-$active}"
}

_dev_agent_capture() {
    local pane
    pane="$(_dev_agent_pane "$1")" || return 1
    tmux capture-pane -p -t "$pane" 2>/dev/null
}

# What a tab's agent is doing, as dev agent status reads it, or none.
_dev_tab_agent_state() {
    local session
    if session="$(_dev_agent_session_of "$(tmux show-options -w -t "$1" -qv @dev_ws_id)")"; then
        _dev_agent_capture "$session" | _dev_agent_screen_state
    else
        print -r -- none
    fi
}

# For a key pressed in a tab: sets repo, grid_session and index in the caller,
# or refuses a pane that is not a grid tab (a popup's, for one).
_dev_grid_tab_of_pane() {
    local pane="$1" verb="$2"
    repo="$(_dev_grid_of_pane "$pane")"
    grid_session="$(_dev_grid_session "$repo")"
    if [[ -z "$repo" || -z "$grid_session" || "$(tmux display-message -p -t "$pane" '#{session_name}')" != "$grid_session" ]]; then
        echo -e "${RED}Error: not a grid tab — press it in the tab you want to ${verb}${NC}"
        return 1
    fi
    index="$(tmux display-message -p -t "$pane" '#{window_index}')"
}

# The tab a grid command acts on: the one named, or else the tab it is run in.
# Reads grid_session from the caller.
_dev_grid_pick_tab() {
    local ws="$1" usage="$2"
    if [[ -n "$ws" ]]; then
        _dev_agent_resolve "$ws"
    elif [[ -n "$TMUX_PANE" && "$(tmux display-message -p -t "$TMUX_PANE" '#{session_name}')" == "$grid_session" ]]; then
        tmux display-message -p -t "$TMUX_PANE" '#{window_index}'
    else
        echo -e "${RED}Usage: dev grid ${usage}${NC}" >&2
        return 1
    fi
}

# Removes a workspace: its worktree (through worktree_remove_cmd if set, which
# can also drop a database), then its tab and popups. Never the main checkout,
# never a workspace with uncommitted changes without --force, never anything
# without a "y" on a terminal or --yes elsewhere. The branch is kept: deleting
# commits stays a deliberate `git branch -d`.
_dev_grid_remove() {
    local ws="" force=0 dry_run=0 yes=0 pane=""
    _dev_grid_target_args remove "$@" || return 1
    local repo grid_session index
    if [[ -n "$pane" ]]; then
        # prefix X: the tab the key was pressed in.
        _dev_grid_tab_of_pane "$pane" remove || return 1
    else
        _dev_agent_grid || return 1
        index="$(_dev_grid_pick_tab "$ws" "remove <tab|label|path> [--force] [--dry-run] [--yes]")" || return 1
    fi

    local window_id="$(tmux display-message -p -t "=${grid_session}:${index}" '#{window_id}')"
    local workspace="$(_dev_text_get -w -t "$window_id" @dev_workspace)"
    local label="$(_dev_window_label "$window_id" "$(tmux display-message -p -t "$window_id" '#{window_name}')")"
    if [[ -z "$workspace" ]]; then
        echo -e "${RED}Error: tab ${index} is not a workspace${NC}"
        return 1
    fi
    if [[ "$workspace" == "$repo" ]]; then
        echo -e "${RED}Error: tab ${index} is the main checkout, which dev never removes${NC}"
        return 1
    fi

    local branch changes gone=0
    if [[ ! -d "$workspace" ]]; then
        gone=1
    elif ! _dev_worktrees "$repo" 2>/dev/null | tail -n +2 | grep -qxF -- "${workspace:A}"; then
        # .dev-grid and grid_cmd may list any directory; a remove command can be
        # as blunt as rm -rf, so it only ever gets a linked worktree.
        echo -e "${RED}Error: tab ${index} (${workspace}) is not a worktree of ${repo}; dev removes only worktrees${NC}"
        echo -e "${YELLOW}To close just the tab: dev grid close ${index}${NC}"
        return 1
    elif ! _dev_workspace_git "$workspace"; then
        changes="unknown"
    fi
    local dirty=0
    [[ "$gone" == 0 && ( "$changes" != 0 ) ]] && dirty=1
    local remove_cmd="$(_dev_cfg worktree_remove_cmd)"

    print -r -- "Remove tab ${index} (${label})"
    if (( gone )); then
        print -r -- "  ${workspace} no longer exists; only the tab closes"
    else
        print -r -- "  worktree:  ${workspace}"
        print -r -- "  removed by: ${remove_cmd:-git worktree remove}"
        [[ "$branch" == "("* || -z "$branch" ]] || print -r -- "  branch ${branch} is kept"
        if (( dirty )); then
            print -r -- "  ${changes} uncommitted change(s) would be lost"
        fi
    fi
    print -r -- "  its tab, agent and popups close"
    if (( dirty && ! force )); then
        echo -e "${RED}Refusing: tab ${index} has uncommitted changes. Commit or stash them, or pass --force${NC}"
        return 1
    fi
    if (( dry_run )); then
        print -r -- "(dry run: would remove tab ${index}; nothing changed)"
        return 0
    fi
    if (( ! yes )); then
        if [[ ! -t 0 ]]; then
            echo -e "${RED}Not removing without confirmation: pass --yes${NC}"
            return 1
        fi
        local answer
        print -n "Type y to remove, anything else to keep it: "
        read -r answer
        if [[ "$answer" != (y|Y|yes) ]]; then
            print -r -- "Kept."
            return 0
        fi
    fi

    # While the prompt was open an editor could save, a branch could switch
    # or the workspace could move. A custom hook may drop a database too.
    if (( ! yes && ! gone )); then
        local confirmed_branch="$branch"
        if [[ "$(_dev_text_get -w -t "$window_id" @dev_workspace)" != "$workspace" ]] ||
           ! _dev_worktrees "$repo" 2>/dev/null | tail -n +2 | grep -qxF -- "${workspace:A}" ||
           ! _dev_workspace_git "$workspace" || [[ "$branch" != "$confirmed_branch" ]]; then
            echo -e "${RED}Workspace changed during confirmation. Check tab ${index} and try again${NC}"
            return 1
        fi
        if (( ! force && changes )); then
            echo -e "${RED}Refusing: tab ${index} now has uncommitted changes${NC}"
            return 1
        fi
    fi

    # --yes confirms deletion. Only --force permits interrupting a turn.
    # Check after the prompt, immediately before invoking the cleanup hook.
    if (( ! force )); then
        local doing="$(_dev_agent_doing "$(_dev_tab_agent_state "$window_id")")"
        if [[ -n "$doing" ]]; then
            echo -e "${RED}Not removing tab ${index}: its agent ${doing}. Stop it first or pass --force${NC}"
            return 1
        fi
    fi

    if (( gone )); then
        # Pruning here would drop every missing worktree's registration.
        _dev_close_tab "$window_id" || return 1
        return 0
    elif [[ -n "$remove_cmd" ]]; then
        # A detached worktree has no branch; "(detached abc123)" is display text.
        local real_branch="$branch"
        [[ "$branch" == "("* ]] && real_branch=""
        local cmd="$(_dev_fill_template "$remove_cmd" path "${(qq)workspace}" \
            branch "${(qq)real_branch}" force "${${force:#0}:+--force}")"
        (cd "$repo" && sh -c "$cmd")
        local rc=$?
        if (( rc )); then
            echo -e "${RED}Error: the remove command exited ${rc}: ${remove_cmd}${NC}"
            echo -e "${YELLOW}Tab ${index} is kept${NC}"
            return 1
        fi
    else
        local -a git_force=()
        (( force )) && git_force=(--force)
        if ! git -C "$repo" worktree remove "${git_force[@]}" "$workspace"; then
            echo -e "${YELLOW}Tab ${index} is kept${NC}"
            return 1
        fi
    fi

    if [[ -e "$workspace" || -L "$workspace" ]]; then
        echo -e "${RED}Tab ${index} is kept: ${workspace} still exists after removal${NC}"
        return 1
    fi
    _dev_close_tab "$window_id" || return 1
    echo -e "${GREEN}✓ Removed tab ${index} (${label})${NC}"
}

# What prefix X and W run in their popup (a grid command and its arguments): on
# failure it stays open long enough to read.
_dev_grid_key_prompt() {
    "$@"
    local rc=$?
    if (( rc )) && [[ -t 0 ]]; then
        print -n "Press Enter to close "
        read -r
    fi
    return $rc
}

_dev_grid_show_tab() {
    local grid_session="$1" index="$2"
    tmux select-window -t "=${grid_session}:${index}"
    [[ -n "$TMUX" ]] && tmux switch-client -t "=${grid_session}:${index}"
    return 0
}

_dev_attach_session() {
    local session_name="$1" message="$2"
    _dev_setup_popup_keybindings
    echo -e "${BLUE}${message}${NC}"
    # Inside tmux, attach would refuse to nest; switching the client is what
    # the user means. '=' makes the name exact: tmux otherwise falls back to a
    # prefix match, and dev-proj would reach dev-project.
    if [[ -n "$TMUX" ]]; then
        tmux switch-client -t "=${session_name}"
    else
        tmux attach -t "=${session_name}"
    fi
}

# Center text in a box
_dev_center_text() {
    local text="$1"
    local width="$2"
    local text_len=${#text}
    local padding=$(( (width - text_len) / 2 ))
    local left_pad=$(printf '%*s' "$padding" '')
    local right_pad=$(printf '%*s' "$((width - text_len - padding))" '')
    echo "${left_pad}${text}${right_pad}"
}

# Keep the optional workflow portable across the one-file installer and tap.
# A separate descriptor leaves stdin available to checks and interactive tools.
_dev_factory() {
    if ! command -v python3 >/dev/null; then
        print -u2 -- "dev factory requires Python 3.9 or later"
        return 1
    fi
    local -x DEV_FACTORY_CREATE_HOOK="" DEV_FACTORY_SCRIPT="$DEV_SCRIPT"
    [[ "$1" == (doctor|onboard|run) ]] && DEV_FACTORY_CREATE_HOOK="$(_dev_cfg worktree_create_cmd)"
    # Read once. Older macOS Python reopens /dev/fd/3 after probing it,
    # which can start execution partway through the script.
    command python3 -I -c 'import os; exec(compile(os.fdopen(3, "rb").read(), "dev factory", "exec"))' "$@" 3<<'DEV_FACTORY_PY'
"""Manage tasks, checks and reviews across Git worktrees.
Start with dev factory onboard --preview to inspect a project's setup."""
import argparse
from contextlib import ExitStack, closing, contextmanager, nullcontext
import hashlib
import json
import os
from pathlib import Path
import re
import sqlite3
import subprocess
import sys
import tempfile
import time

CLI = ["zsh", os.environ.pop("DEV_FACTORY_SCRIPT")]
CREATE_HOOK = os.environ.pop("DEV_FACTORY_CREATE_HOOK", "")
PLAYBOOKS = {
    "general": "",
    "bug": "Identify a minimal reproducer. Confirm the failure mechanism, identify sibling paths, and show the regression test fails without the fix.",
    "feature": "Map each acceptance criterion to an observable result. Include a boundary case, a refusal case when applicable and a real user journey.",
    "refactor": "Document the current contract. Check parity against representative inputs before and after, including error behavior. Separate behavior changes.",
    "performance": "Record a repeatable baseline and workload. Compare the same metric under the same conditions and verify output equivalence.",
    "investigate": "Read only. Rank hypotheses, seek disconfirming evidence, cite sources, and propose the smallest experiment that separates the remaining explanations.",
}

MODES = {
    "build": "Reproduce the problem with a failing test. Explain the failure, implement the smallest fix, rerun, inspect the actual result and request review.",
    "review": "Read only. Check the acceptance criteria independently. Report concrete failures with file, line, reproduction and impact. Separate tested facts from assumptions.",
    "coach": "The learner writes the implementation. Ask them to predict the next result, then offer one hint and wait. Verify examples in isolation. Do not edit their source or reveal a solution unasked.",
    "teach": "Build with a worked tutorial. Show the failing test first, exact placement, rationale and expected output for each step. Verify each example and finish with a transfer exercise.",
}

REPORT_LIMIT = 4 * 1024 * 1024
UNTRACKED_LIMIT = (2000, 16 * 1024 * 1024)  # files and bytes counted per size reading
PLACEHOLDER = re.compile(r"<[^<>\n]*>")  # template text, never evidence
LOGIN = re.compile(r"[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})")  # a GitHub login, as the contract and gh give it
REPORT_HEADINGS = ("Outcome", "Proof", "Bug-class checklist", "What changed", "Owner questions", "Open items")
REPORT_TITLES = {name.casefold() for name in REPORT_HEADINGS}
STANDARD_CONTRACT = {
    "size_limit": 600,
    "report": ["Plan", "RED", "Mutations", "Property tests", "Verification", "Test compile or Build",
               "Checks", "Review", "Read-back"],
    "bug_classes": [
        "A write that reads, then decides, locks and rechecks inside the transaction",
        "A save that omits a field keeps the stored value",
        "Malformed, stale or forged events get a fallback, never a crash",
        "Retried jobs and writes name their idempotency key",
        "Inputs normalise case, whitespace and ids",
        "Migrations use generated versions and a safe rollback",
        "API contract changes are documented with the change",
        "Refusals are tested as the right and the wrong role",
        "Domain edge cases are tied to an oracle figure",
        "Dates are read once and re-runs are safe",
        "Form values and their version come from one read; restricted options are rechecked at the write",
        "Async jobs pin the id when queued and recheck it when they run",
        "Legacy null values and unknown enum values are tolerated",
        "Component re-renders keep the user's selections",
        "Stable ids, not positions",
        "Fail closed on missing evidence",
        "No query or scan per row",
        "Accessibility: errors tied to their control, per-row controls labelled, focus moved on removal",
    ],
    "account": None,
    "notes_dir": None,
    "hand_back": 350000,
}


def parser():
    p = argparse.ArgumentParser(prog="dev factory", description=__doc__, allow_abbrev=False,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="action", required=True)

    def command(name, help_text):
        return sub.add_parser(name, help=help_text, allow_abbrev=False)

    panel = command("board", "browse running grids, inspect work and dispatch briefs")
    panel.description = "Open the factory board. Press o for setup, n for a task, x to run or resume, and ? for all keys."
    panel.add_argument("--attention", action="store_true")
    form = panel.add_mutually_exclusive_group()
    form.add_argument("--json", action="store_true")
    form.add_argument("--once", action="store_true")
    command("lanes", "inspect all local worktrees and reuse holds without assigning work").add_argument(
        "--json", action="store_true")
    pool = command("managed", "observe Agent Grid external handoffs or process new owner receipts")
    pool.add_argument("--json", action="store_true", help="emit one compact report per change")
    pool.add_argument("--ledger", type=Path, metavar="FILE", help="with --observe, check the last retro entry")
    mode = pool.add_mutually_exclusive_group()
    mode.add_argument("--observe", action="store_true", help="read Allocator One GitHub, Harness and RCL status once without importing or acting")
    mode.add_argument("--approve", metavar="TOKEN", help="approve the reviewed pool and adapter for future handoffs")
    mode.add_argument("--disable", action="store_true", help="revoke managed approval without touching worktrees")
    mode.add_argument("--watch", action="store_true", help="process receipts as the local evidence store changes")
    mode.add_argument("--once", action="store_true", help="process currently eligible handoffs once")
    reuse = command("reuse", "preview or supervise a clean linked worktree handoff")
    reuse.description = ("Default is a local preview. Run inside the dedicated linked lane. "
                         "Reset, stack, resume and park switch safely without starting agents. "
                         "Only --next and --watch launch the scheduler.")
    transition = reuse.add_mutually_exclusive_group()
    reuse.add_argument("--dry-run", action="store_true", help="preview a transition using local state only")
    reuse.add_argument("--git-only", action="store_true", help="with --enable, approve Git ancestry checks outside GitHub")
    transition.add_argument("--reset", action="store_true", help="take the first queued goal on a fresh base branch")
    transition.add_argument("--stack", metavar="GOAL", help="branch a queued dependent goal from the current topic")
    transition.add_argument("--resume", metavar="TASK", help="return to an existing task in this stack without dispatch")
    transition.add_argument("--park", action="store_true", help="detach at the verified base without taking a goal")
    transition.add_argument("--resolve-request", metavar="ID", help="clear an uncertain adapter request after checking with its owner")
    transition.add_argument("--enable", action="store_true", help="approve this dedicated lane and local profile")
    transition.add_argument("--disable", action="store_true", help="revoke approval and release any interrupted claim")
    transition.add_argument("--next", action="store_true", help="verify closeout, then start one queued goal")
    transition.add_argument("--watch", action="store_true", help="wait for local closeout and a goal, then run once")
    doctor = command("doctor", "inspect project guidance and integration warnings")
    setup = command("onboard", "detect local tools and project checks, then review a one-time profile")
    setup.description = ("Review detected tools and checks. Approval saves one profile for this clone "
                         "and its linked worktrees. It never starts a job or replaces an existing profile.")
    setup.add_argument("--manual", action="store_true", help="suggest checks without enabling agent execution")
    setup.add_argument("--contract", action="store_true", help="also propose the standard delivery contract")
    decision = setup.add_mutually_exclusive_group()
    decision.add_argument("--json", action="store_true", help="print a proposal without prompting")
    decision.add_argument("--preview", action="store_true", help="show the proposed settings without prompting")
    decision.add_argument("--approve", metavar="ID", help="save the exact proposal from a previous preview")
    gate = command("gate", "ask the configured project merge guard for a PR dry run")
    gate.add_argument("pr", type=int)
    doctor.add_argument("--claude", action="store_true", help="also inspect local Claude workflow references")
    command("profile", "show or initialize local project settings").add_argument("--init", action="store_true")
    recent = command("recent", "find tasks across local clones, even without tmux")
    queue = command("queue", "list or add local goals without launching agents")
    queue.add_argument("goals", nargs="*")
    queue.add_argument("--stdin", action="store_true", help="one goal per line")
    queue.add_argument("--drop", type=int, help="remove a queued goal by number")
    begin = command("begin", "start a task for this worktree and branch")
    begin.add_argument("goal")
    take = command("take", "move a queued goal into the current worktree")
    take.add_argument("id", type=int)
    start = command("run", "run the current build task or assign queued goals to linked worktrees")
    resume = command("resume", "continue a saved run without repeating completed steps")
    for cmd in (start, resume):
        cmd.epilog = ("With a delivery contract, incomplete builder output holds review (exit 6). "
                      "Run dev factory report --check FILE on the corrected report outside the worktree, "
                      "then dev factory resume.")
        cmd.add_argument("--lane", type=Path, action="append", default=[], help="worktree path (repeatable)")
        cmd.add_argument("--dry-run", action="store_true", help="preview without claiming tasks or running commands")
        cmd.add_argument("--through", choices=("build", "checks", "review"), default="review")
    confirm = resume.add_mutually_exclusive_group()
    confirm.add_argument("--retry", action="store_true", help="repeat a failed or interrupted step after inspection")
    confirm.add_argument("--recheck", action="store_true", help="verify edits with all checks and a fresh review")
    for cmd in (begin, take):
        cmd.add_argument("--kind", choices=PLAYBOOKS, default="general")
        cmd.add_argument("--accept", help="observable acceptance criterion (defaults to the goal)")
        cmd.add_argument("--mode", choices=MODES, help="defaults to the project mode or build")
        cmd.add_argument("--risk", choices=("low", "medium", "high"), default="high")
        cmd.add_argument("--new", action="store_true", help="archive the current task and start another")
    brief = command("brief", "render a portable Markdown brief")
    output = brief.add_mutually_exclusive_group()
    output.add_argument("--save", action="store_true", help="print a private file path for agent start --brief")
    output.add_argument("--stats", action="store_true", help="compare compact and full sizes in bytes")
    brief.add_argument("--full", action="store_true", help="include older check runs and handoffs")
    brief.add_argument("--review", action="store_true", help="request a read-only review")
    brief.add_argument("--task", type=int, help="read a previous task from this worktree")
    check = command("check", "run a named local check or NAME -- COMMAND [ARG ...]")
    check.add_argument("name")
    check.add_argument("argv", nargs="*")
    retro = command("retro", "summarize repeated failures, recoveries and lessons for this repository")
    retro.add_argument("--ledger", type=Path, metavar="FILE", help="compare an existing local retro list with --merges")
    retro.add_argument("--merges", action="store_true", help="show tracked merges, QA and retro receipts")
    watch = command("follow", "inspect PR evidence, refresh GitHub or import a controller snapshot")
    watch.add_argument("pr", type=int, nargs="?")
    change = watch.add_mutually_exclusive_group()
    change.add_argument("--refresh", action="store_true", help="read this PR and its Actions runs from GitHub")
    change.add_argument("--history", action="store_true", help="list imported owner snapshots for this PR")
    change.add_argument("--import", dest="import_file", type=Path, metavar="FILE",
                        help="attach a version 1 owner snapshot to a refreshed PR")
    watch.add_argument("--json", action="store_true")
    status = command("status", "show the current task and evidence")
    lane_report = command("report", "check a final lane report against the delivery contract")
    lane_report.description = ("Check the last lane report (up to 4 MiB). Put proof labels under Proof "
                               "and numbered answers under Bug-class checklist. Missing evidence exits 6.")
    lane_report.add_argument("--check", type=Path, required=True, metavar="FILE")
    lane_report.add_argument("--json", action="store_true")
    command("account", "check the signed-in GitHub login against the delivery contract").add_argument(
        "--json", action="store_true")
    command("timeline", "show recorded automation attempts and verdicts").add_argument("--json", action="store_true")
    command("handoff", "record findings, open questions and the next step").add_argument("note")
    command("history", "list tasks in this worktree")
    learn = command("learn", "save a candidate lesson and recall exercise")
    learn.add_argument("lesson")
    learn.add_argument("--exercise", required=True)
    learn.add_argument("--scope", help="only for a matching playbook kind or whole word in goal or acceptance")
    command("lessons", "list this project's lessons")
    for name, help_text in (("promote", "include a lesson in project briefs"), ("retire", "stop using a lesson")):
        command(name, help_text).add_argument("id", type=int)
    practice = command("practice", "practice a due exercise or review a lesson by ID")
    practice.add_argument("id", type=int, nargs="?")
    choice = practice.add_mutually_exclusive_group()
    choice.add_argument("--reveal", action="store_true")
    choice.add_argument("--grade", choices=("again", "good"))
    for cmd in (doctor, status, retro, recent, queue):
        cmd.add_argument("--json", action="store_true")
    return p


def digest(text):
    return hashlib.sha256(text.encode()).hexdigest()


def git(*args, cwd=None):
    r = subprocess.run(["git", "--no-optional-locks", *args], cwd=cwd, capture_output=True)
    if r.returncode:
        raise ValueError("Cannot read Git workspace. Run inside a checkout with a commit.")
    return os.fsdecode(r.stdout).rstrip("\n")


def snapshot(cwd=None):
    head = git("rev-parse", "--verify", "HEAD", cwd=cwd)
    dirty = bool(git("status", "--porcelain", "--untracked-files=normal", cwd=cwd))
    return head, dirty


def capabilities(root, common, *, incoming=()):
    # A linked branch may omit a controller that owns the entire clone.
    roots = [root]
    if common.name == ".git":
        roots.append(common.parent)

    def has(path):
        return path in incoming or any((base / path).is_file() for base in roots)

    def skill(name):
        return any(has(f"{folder}/skills/{name}/SKILL.md") for folder in (".agents", ".claude"))

    grid = has("bin/agent-grid") or skill("grid-controller")
    return dict(owner="agent-grid" if grid else "local",
                harness=skill("harness-task") or has("docs/rules/harness_workflow.md"),
                rcl=skill("rcl-converge"),
                learning_marker=".claude/learning-mode" in incoming or any((base / ".claude/learning-mode").exists() for base in roots))


def provisioning_warning():
    if "provision" in CREATE_HOOK and re.search(r"\|\|\s*true\b", CREATE_HOOK):
        return "The worktree create hook may mask a provisioning failure with || true."


def profile_path(common):
    config = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
    return config / "dev-session-manager/factory" / (digest(str(common)) + ".json")


def contract_settings(value):
    """Return the effective delivery contract and where it came from, or (None, None)."""
    if value is None:
        return None, None
    standard = json.loads(json.dumps(STANDARD_CONTRACT))
    if value == "standard":
        return standard, "standard"
    if not isinstance(value, dict):
        raise ValueError('contract must be "standard" or an object.')
    unknown = sorted(value.keys() - STANDARD_CONTRACT.keys())
    if unknown:
        raise ValueError("Unknown contract key " + ", ".join(unknown) +
                         ". Expected size_limit, report, bug_classes, account, notes_dir and hand_back.")
    contract = {**standard, **value}

    def labels(items, allow_empty):
        return (isinstance(items, list) and (allow_empty or items) and
                all(isinstance(x, str) and x.strip() and "\n" not in x for x in items))

    for key in ("size_limit", "hand_back"):
        if type(contract[key]) is not int or contract[key] < 1:
            raise ValueError(f"contract {key} must be a positive integer.")
    if not labels(contract["report"], False) or any(":" in x for x in contract["report"]):
        raise ValueError("contract report must list proof labels without colons.")
    if not labels(contract["bug_classes"], True):
        raise ValueError("contract bug_classes must be a list of one-line strings.")
    account = contract["account"]
    if account is not None and not (isinstance(account, str) and LOGIN.fullmatch(account)):
        raise ValueError("contract account must be a GitHub login.")
    notes = contract["notes_dir"]
    if notes is not None and not (isinstance(notes, str) and re.fullmatch(r"[\w.-]+(/[\w.-]+)*", notes)
                                  and ".." not in notes.split("/")):
        raise ValueError("contract notes_dir must be a folder relative to the checkout.")
    return contract, "custom"


def project(args, root, common, linked):
    tools = capabilities(root, common)
    grid = tools["owner"] == "agent-grid"
    profile = profile_path(common)
    defaults = {"workflow": [], "checks": {}, "linked_only": grid, "requires": [], "mode": "build",
                "guarded_merge": False, "automation": None, "contract": None, "reuse_prepare": None,
                "reuse_base": "main", "reuse_adapter": None}
    if args.action == "profile" and args.init:
        profile.parent.mkdir(parents=True, exist_ok=True)
        with profile.open("x") as f:
            print(json.dumps(defaults, indent=2), file=f)
        print(profile)
        return
    data = json.loads(profile.read_text()) if profile.exists() else {}
    if not isinstance(data, dict) or data.keys() - defaults.keys():
        raise ValueError("Invalid profile. Expected workflow, checks, requires, mode, guarded_merge, automation, contract, reuse_prepare, reuse_base, reuse_adapter and linked_only.")
    settings = {**defaults, **data}
    if type(settings["guarded_merge"]) is not bool:
        raise ValueError("guarded_merge must be true or false.")
    if not isinstance(settings["mode"], str) or settings["mode"] not in MODES:
        raise ValueError("Unknown profile mode.")

    def strings(items):
        return isinstance(items, list) and all(isinstance(x, str) and x.strip() for x in items)

    if not strings(settings["workflow"]) or type(settings["linked_only"]) is not bool:
        raise ValueError("Expected workflow to be a list of strings and linked_only a boolean.")
    if settings["reuse_prepare"] is not None and not (settings["reuse_prepare"] and strings(settings["reuse_prepare"])):
        raise ValueError("reuse_prepare must be a nonempty argument list.")
    base = settings["reuse_base"]
    if (not isinstance(base, str) or not re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9._/-]*", base)
            or ".." in base or "//" in base or base.endswith(("/", ".", ".lock"))):
        raise ValueError("reuse_base must be a branch name.")
    adapter = settings["reuse_adapter"]
    if adapter is not None and (not adapter or not strings(adapter) or not Path(adapter[0]).is_absolute()):
        raise ValueError("reuse_adapter must be an argument list with an absolute executable path.")
    required = settings["requires"]
    if not strings(required) or any(Path(name).is_absolute() or ".." in Path(name).parts for name in required):
        raise ValueError("Profile requires must list relative filenames in this checkout.")
    missing = [name for name in required if not (root / name).is_file()]
    checks = settings["checks"]
    if not isinstance(checks, dict) or any(not re.fullmatch(r"[\w.-]+", name) or not argv or
                                           not strings(argv) for name, argv in checks.items()):
        raise ValueError("Profile checks must map names to nonempty argument lists.")
    auto = settings["automation"]
    if auto is not None:
        if not isinstance(auto, dict) or auto.keys() - {"jobs", "build", "review"} or not checks:
            raise ValueError("Automation needs named checks and a build/review configuration.")
        jobs = auto.setdefault("jobs", 1)
        if type(jobs) is not int or not 1 <= jobs <= 8:
            raise ValueError("Automation jobs must be an integer from 1 to 8.")
        for role, sandbox in (("build", "workspace-write"), ("review", "read-only")):
            if auto.get(role) == "codex":
                auto[role] = ["codex", "exec", "--ephemeral", "--sandbox", sandbox, "-"]
            if not auto.get(role) or not strings(auto[role]):
                raise ValueError("Set automation " + role + " to codex or a nonempty argument list.")
    settings["contract"], settings["contract_source"] = contract_settings(settings["contract"])
    if args.action == "profile":
        print(profile)
        print(json.dumps(settings, indent=2))
        return
    guidance, seen = [], set()
    for name in ("AGENTS.md", "CLAUDE.md", "CLAUDE.local.md", "CONTRIBUTING.md",
                 ".agents/skills", ".claude/skills", ".claude/rules", ".cursor/rules", "docs/rules"):
        path = root / name
        if path.exists():
            identity = path.stat()
            key = identity.st_dev, identity.st_ino
            if (name == "CLAUDE.md" and "AGENTS.md" in guidance and key not in seen
                    and identity.st_size <= 128 and path.is_file() and not path.is_symlink()
                    and path.read_bytes().strip() in (b"@AGENTS.md", b"@./AGENTS.md")):
                continue
            if key not in seen:
                guidance.append(name)
                seen.add(key)
    settings.update(tools)
    settings["configured"] = profile.exists()
    if args.action != "doctor":
        return settings, guidance, missing

    marker = settings["learning_marker"]
    warnings = ["Missing required file " + name for name in missing]
    if settings["linked_only"] and not linked:
        warnings.append("Builds need a linked worktree. Check its provisioning before use.")
    if grid and (warning := provisioning_warning()):
        warnings.append(warning)
    if marker:
        warnings.append("Learning marker present. Confirm whether you want coach or teach mode.")
    if args.claude:
        home = Path.home() / ".claude"
        workflow = home / "skills/feature-dev-workflow/SKILL.md"
        text = workflow.read_text() if workflow.is_file() else ""
        for role in sorted((home / "agents-retired").glob("*.md")):
            if role.stem in text and not (home / "agents" / role.name).exists():
                warnings.append("Feature workflow references retired role " + role.stem)
        stop = home / "hooks/elixir-stop-check.sh"
        if grid and stop.is_file() and re.search(r"(^|\$\()mix compile\b", stop.read_text(), re.M):
            warnings.append("Claude Stop hook invokes mix compile directly. Check agent-grid heavy routing.")
    report = dict(root=str(root), profile=str(profile), linked=linked, linked_only=settings["linked_only"],
                  guidance=guidance, missing=missing, configured=settings["configured"], checks=list(checks), warnings=warnings,
                  mode=settings["mode"], guarded_merge=settings["guarded_merge"],
                  automation_jobs=auto["jobs"] if auto else 0, contract=settings["contract"],
                  contract_source=settings["contract_source"], **tools)
    if args.json:
        print(json.dumps(report))
    else:
        print(root, "(linked)" if linked else "(primary)")
        print("Profile ", profile if profile.exists() else "defaults (dev factory onboard to review setup)")
        print("Guidance", ", ".join(guidance) or "none found")
        print("Workflow", tools["owner"], "·", settings["mode"],
              "· detected skills:", ", ".join(k for k in ("harness", "rcl") if tools[k]) or "none")
        if grid:
            print("Agent Grid owns dispatch. Use the existing controller for assignments and reviews.")
        if settings["guarded_merge"]:
            print("PR status via bin/guarded-merge --dry-run (on demand only)")
        print("Checks  ", ", ".join(checks) or "none configured")
        print("Automation", str(auto["jobs"]) + " configured slot(s)" if auto else "off")
        print(contract_summary(settings["contract"], settings["contract_source"], data.get("contract")))
        for warning in warnings:
            print("!", warning)


def contract_summary(contract, source, raw):
    if not contract:
        return 'Contract  off · set "contract": "standard" in the profile to opt in'
    origin = "standard"
    if source == "custom":
        origin = "custom (" + (", ".join(sorted(raw)) or "no keys") + " over the standard)"
    return safe_line(f"Contract  {origin} · size_limit {contract['size_limit']} · "
                     f"{len(contract['report'])} proof labels · {len(contract['bug_classes'])} bug classes · "
                     f"hand back at {contract['hand_back']} tokens · account {contract['account'] or 'not set'} · "
                     f"notes {contract['notes_dir'] or 'not set'}")


def project_signals(root, grid=False):
    """Read bounded, tracked inputs only. Never evaluate a project command to discover it."""
    names = ("mix.exs", "package.json", "package-lock.json", "pnpm-lock.yaml", "yarn.lock", "bun.lock",
             "bun.lockb", "go.mod", "Cargo.toml", "Package.swift", "pyproject.toml", "pytest.ini",
             "uv.lock", "Makefile", "bin/test", "bin/agent-grid", "bin/agent-grid-worktree",
             "bin/guarded-merge", "AGENTS.md", ":(glob)tests/*.bats", ":(glob)tests/test_*.py")
    paths = git("ls-files", "-z", "--", *names, cwd=root).split("\0")
    files = {}
    for name in filter(None, paths):
        path = root / name
        if name == "AGENTS.md" and not grid:
            continue
        if not path.is_file() or path.resolve() != path:
            continue
        if name.startswith("tests/"):
            files["tests/*.bats" if name.endswith(".bats") else "tests/test_*.py"] = ""
        elif name in ("package.json", "Makefile", "bin/test", "bin/agent-grid", "bin/agent-grid-worktree",
                      "bin/guarded-merge", "AGENTS.md", "pyproject.toml", "mix.exs"):
            with path.open("rb") as f:
                files[name] = f.read(262144).decode("utf-8", "replace")
        else:
            files[name] = ""
    return files


def local_tests(files, learning):
    """Select one existing test entry point, leaving ambiguous workspaces manual."""
    candidates = []
    for name, stack, cmd in (
            ("mix.exs", "Elixir", ["mix", "test"] + (["--stale"] if learning else [])),
            ("go.mod", "Go", ["go", "test", "./..."]),
            ("Cargo.toml", "Rust", ["cargo", "test"]),
            ("Package.swift", "Swift", ["swift", "test"]),
            ("tests/*.bats", "Bats", ["bats", "tests/"])):
        if name in files:
            candidates.append((stack, cmd, [] if name.startswith("tests/") else [name]))
    if "pytest.ini" in files or "tests/test_*.py" in files or "[tool.pytest" in files.get("pyproject.toml", ""):
        uv = "uv.lock" in files
        candidates.append(("Python", ["uv", "run", "pytest"] if uv else ["pytest"],
                           [name for name in ("pyproject.toml", "pytest.ini", "uv.lock") if name in files]))
    if "package.json" in files:
        try:
            package = json.loads(files["package.json"])
        except (ValueError, RecursionError):
            package = {}
        scripts = package.get("scripts") if isinstance(package, dict) else None
        test = scripts.get("test") if isinstance(scripts, dict) else None
        locks = {"package-lock.json": "npm", "pnpm-lock.yaml": "pnpm", "yarn.lock": "yarn",
                 "bun.lock": "bun", "bun.lockb": "bun"}
        found = [name for name in locks if name in files]
        managers = {locks[name] for name in found}
        if isinstance(package, dict) and "packageManager" in package:
            managers.add(str(package["packageManager"]).split("@")[0])
        manager = next(iter(managers), "npm")
        script = test.strip().lower() if isinstance(test, str) else ""
        command = []
        if (len(managers) <= 1 and manager in locks.values() and script not in ("", "true", "exit 0", "exit 1")
                and "no test specified" not in script):
            command = ["bun", "run", "test"] if manager == "bun" else [manager, "test"]
        candidates.append(("Node", command, ["package.json", *found]))
    stack = " + ".join(c[0] for c in candidates)
    if "bin/test" in files:
        return stack or "Project script", ["bin/test"], ["bin/test"]
    if re.search(r"^test[ \t]*:(?!=)", files.get("Makefile", ""), re.M):
        return stack or "Make", ["make", "test"], ["Makefile"]
    return candidates[0] if len(candidates) == 1 else (stack or "Unknown", [], [])


def onboarding_plan(root, common, manual, contract=False):
    import shutil
    profile = profile_path(common)
    if profile.exists() or profile.is_symlink():
        return dict(state="configured", profile=str(profile))
    # Re-read the clone, policies and manifest even for an interactive confirmation.
    if (root / git("rev-parse", "--git-common-dir", cwd=root)).resolve() != common:
        raise ValueError("Checkout changed. Preview the project again.")
    linked = (root / git("rev-parse", "--git-dir", cwd=root)).resolve() != common
    settings, guidance, _ = project(argparse.Namespace(action="onboard"), root, common, linked)
    tools = {name: shutil.which(name) for name in ("codex", "claude", "kimi", "agy")}
    grid = settings["owner"] == "agent-grid"
    learning = settings["learning_marker"]
    primary = common.parent if common.name == ".git" else root
    # The primary owns the controller and PR guard even on older linked branches.
    policy = project_signals(primary if grid else root, grid)
    stack, cmd, required = local_tests(policy, learning)
    checks, reasons, automation, guard = {}, [], None, False
    if grid:
        reasons.append("Agent Grid owns assignments and reviews. Use a provisioned linked worktree.")
        if warning := provisioning_warning():
            reasons.append(warning)
        required = []
        if "bin/agent-grid" in policy:
            required.append("bin/agent-grid")
            marker = "config/test.agent-grid.local.exs"
            if marker in policy.get("bin/agent-grid-worktree", ""):
                required.append(marker)
            instructions = policy.get("AGENTS.md", "")
            if "mix.exs" in policy and "bin/agent-grid heavy --" in instructions:
                for name, alias in (("guards", "test.guard"), ("quality", "quality")):
                    if re.search(r"\bmix " + re.escape(alias) + r"(?![\w.])", instructions):
                        checks[name] = ["bin/agent-grid", "heavy", "--", "mix", alias]
        guard = (common.name == ".git" and "--dry-run" in policy.get("bin/guarded-merge", "")
                 and os.access(primary / "bin/guarded-merge", os.X_OK))
    elif cmd:
        checks["test"] = cmd
    else:
        required = []
        reasons.append("No unambiguous test entry point. Configure checks manually.")
    if settings["harness"]:
        reasons.append("Harness owns tracked work. No duplicate local queue.")
    if settings["rcl"]:
        reasons.append("RCL owns PR review. No additional reviewer.")
    if learning:
        reasons.append("Learning marker detected. Teach mode keeps execution manual.")
    missing = [name for name in required if not (root / name).is_file()]
    if missing:
        reasons.append("Missing in this worktree: " + ", ".join(missing))
    if not (grid or settings["harness"] or settings["rcl"] or learning) and checks:
        if manual:
            reasons.append("Manual checks selected.")
        elif not tools["codex"]:
            reasons.append("Codex unavailable. Use interactive agents or configure trusted adapters.")
        elif not shutil.which(cmd[0]):
            reasons.append("Missing executable " + cmd[0] + ". Automation stays off.")
        else:
            automation = {"jobs": 2, "build": "codex", "review": "codex"}
    proposal = dict(mode="teach" if learning else "build", workflow=[], checks=checks, requires=required,
                    linked_only=grid, guarded_merge=guard, automation=automation)
    if contract:
        proposal["contract"] = "standard"
    plan = dict(state="proposed", root=str(root), profile=str(profile), stack=stack, guidance=guidance,
                owner=settings["owner"], harness=settings["harness"], rcl=settings["rcl"],
                tools=[name for name in tools if tools[name]], reasons=reasons, proposal=proposal)
    identity = [plan, git("rev-parse", "HEAD", cwd=root), branch_name(root), manual, tools,
                policy, [shutil.which(c[0]) for c in checks.values()]]
    plan["approval"] = digest(json.dumps(identity, sort_keys=True))[:24]
    return plan


def setup_text(plan):
    if plan["state"] == "configured":
        return "Already configured. Profile unchanged. " + safe_line(plan["profile"])
    s = plan["proposal"]
    lines = [f"{plan['stack']} · {s['mode']} · {plan['root']}",
             "Available tools  " + (", ".join(plan["tools"]) or "none"),
             "Guidance  " + (", ".join(plan["guidance"]) or "none detected")]
    lines.extend(plan["reasons"])
    if s["requires"]:
        lines.append("Requires  " + ", ".join(s["requires"]))
    for name, cmd in s["checks"].items():
        lines.append(f"Check {name}  " + " ".join(cmd))
    if s["guarded_merge"]:
        lines.append("On demand  bin/guarded-merge PR --dry-run (primary checkout)")
    if s["automation"]:
        lines.append(f"On run  Codex build → checks → fresh read-only Codex review · {s['automation']['jobs']} slots")
    else:
        lines.append("Automation off")
    if s.get("contract"):
        c = STANDARD_CONTRACT
        lines.append(f"Contract  standard · plan, RED and proof report · {len(c['bug_classes'])} bug classes · "
                     f"{c['size_limit']}-line advisory size limit")
    else:
        lines.append("Contract  off · opt in with c, or --contract")
    lines += ["Approve only trusted projects. Later runs can execute project code.",
              "Save for this clone and its worktrees. No checks or agents start now."]
    return safe_lines(lines)


def save_setup(root, common, manual, approval, contract=False, *, add_contract=False):
    plan = onboarding_plan(root, common, manual, contract)
    if plan["state"] == "configured":
        raise ValueError("Profile already exists. Nothing overwritten.")
    if plan["approval"] != approval:
        raise ValueError("Setup changed or approval does not match. Preview again with dev factory onboard.")
    # The interactive 'c' approves exactly the displayed plan plus this fixed option.
    if add_contract:
        plan["proposal"]["contract"] = "standard"
    path = profile_path(common)
    path.parent.mkdir(parents=True, exist_ok=True)
    # Publish a complete private file only if no other setup won the race.
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent) as tmp:
        print(json.dumps(plan["proposal"], indent=2), file=tmp)
        tmp.flush()
        os.link(tmp.name, path)
    print("Profile saved. No work started.", safe_line(path))


def onboard(args, root, common):
    manual = getattr(args, "manual", False)
    contract = getattr(args, "contract", False)
    if getattr(args, "approve", None) is not None:
        return save_setup(root, common, manual, args.approve, contract)
    plan = onboarding_plan(root, common, manual, contract)
    if getattr(args, "json", False):
        print(json.dumps(plan))
        return
    print(setup_text(plan))
    if plan["state"] == "configured":
        return
    preview = getattr(args, "preview", False) or getattr(args, "dry_run", False)
    if not preview and sys.stdin.isatty() and sys.stdout.isatty():
        # The contract is its own answer, so the default stays a plain profile.
        question = "Save this profile? [y/N] " if contract else "Save this profile? [y/N, c with the delivery contract] "
        try:
            answer = input(question).strip().lower()
        except (EOFError, KeyboardInterrupt):
            answer = ""
        if answer in ("y", "yes"):
            save_setup(root, common, manual, plan["approval"], contract)
        elif answer == "c" and not contract:
            save_setup(root, common, manual, plan["approval"], add_contract=True)
        else:
            print("Cancelled. Nothing saved.")
    else:
        flag = (" --manual" if manual else "") + (" --contract" if contract else "")
        print(f"To save: dev factory onboard{flag} --approve {plan['approval']}")
    if args.action == "run" and not preview:
        print("No run started. Use dev factory run after setup.")
        return 1


def database(directory, read_only=False):
    path = directory / "tasks.sqlite3"
    if read_only and path.is_file():
        db = sqlite3.connect(path.as_uri() + "?mode=ro", uri=True, timeout=5)
        db.row_factory = sqlite3.Row
        return db
    if not read_only:
        directory.mkdir(parents=True, exist_ok=True)
    db = sqlite3.connect(":memory:" if read_only else path, timeout=5)
    db.row_factory = sqlite3.Row
    db.executescript("""
        CREATE TABLE IF NOT EXISTS tasks(
            id INTEGER PRIMARY KEY, workspace TEXT, branch TEXT, goal TEXT,
            acceptance TEXT, mode TEXT, risk TEXT, base TEXT, kind TEXT DEFAULT 'general');
        CREATE TABLE IF NOT EXISTS checks(
            id INTEGER PRIMARY KEY, task INTEGER, name TEXT, head TEXT, dirty INTEGER,
            signature TEXT, started INTEGER, exit INTEGER);
        CREATE TABLE IF NOT EXISTS notes(task INTEGER, body TEXT);
        CREATE TABLE IF NOT EXISTS queue(id INTEGER PRIMARY KEY AUTOINCREMENT, goal TEXT UNIQUE NOT NULL);
        CREATE TABLE IF NOT EXISTS deliveries(
            id INTEGER PRIMARY KEY, task INTEGER, tool TEXT, fingerprint TEXT,
            state TEXT, started INTEGER);
        CREATE INDEX IF NOT EXISTS deliveries_by_task ON deliveries(task, id);
        CREATE TABLE IF NOT EXISTS execution(
            id INTEGER PRIMARY KEY, task INTEGER, step TEXT, state TEXT, detail TEXT,
            revision TEXT, recipe TEXT, runner TEXT, recorded INTEGER);
        CREATE INDEX IF NOT EXISTS execution_by_task ON execution(task, id);
        CREATE TABLE IF NOT EXISTS reports(
            id INTEGER PRIMARY KEY, task INTEGER, digest TEXT, ok INTEGER, missing INTEGER,
            gaps TEXT, contract TEXT, recorded INTEGER);
        CREATE TABLE IF NOT EXISTS accounts(
            id INTEGER PRIMARY KEY, task INTEGER, expected TEXT, actual TEXT, outcome TEXT, recorded INTEGER);
        CREATE TABLE IF NOT EXISTS pulls(
            repo TEXT, pr INTEGER, branch TEXT, snapshot TEXT NOT NULL, receipt TEXT,
            offline INTEGER, PRIMARY KEY(repo,pr));
        CREATE INDEX IF NOT EXISTS pulls_by_branch ON pulls(repo,branch);
        CREATE TABLE IF NOT EXISTS pull_history(
            repo TEXT, pr INTEGER, receipt TEXT NOT NULL);
        CREATE INDEX IF NOT EXISTS history_by_pull ON pull_history(repo,pr);
        CREATE TABLE IF NOT EXISTS turnovers(
            repo TEXT, pr INTEGER, previous INTEGER, task INTEGER, landed TEXT, PRIMARY KEY(repo,pr));
        CREATE TABLE IF NOT EXISTS managed_approval(
            token TEXT PRIMARY KEY, since INTEGER NOT NULL, protected TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS managed_parked(
            workspace TEXT PRIMARY KEY, lane TEXT NOT NULL, head TEXT NOT NULL, pr INTEGER NOT NULL);
        CREATE TABLE IF NOT EXISTS adapter_requests(
            request TEXT PRIMARY KEY, workspace TEXT NOT NULL, state TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS lane_links(
            child INTEGER PRIMARY KEY, parent INTEGER NOT NULL, head TEXT NOT NULL, pr INTEGER);
        CREATE TABLE IF NOT EXISTS reuse_lanes(
            workspace TEXT PRIMARY KEY, identity TEXT NOT NULL, task INTEGER NOT NULL,
            goal INTEGER UNIQUE, pending TEXT, protected TEXT NOT NULL DEFAULT '[]');
        CREATE TRIGGER IF NOT EXISTS hold_claim BEFORE DELETE ON queue
        WHEN EXISTS (SELECT 1 FROM reuse_lanes WHERE goal=OLD.id)
        BEGIN SELECT RAISE(ABORT, 'Queued goal reserved for a worktree handoff. Inspect dev factory reuse.'); END;
        CREATE TABLE IF NOT EXISTS lessons(
            id INTEGER PRIMARY KEY, task INTEGER, lesson TEXT, exercise TEXT,
            state TEXT DEFAULT 'candidate', due INTEGER DEFAULT 0, streak INTEGER DEFAULT 0);
    """)
    for table, column, definition in (
        ("tasks", "kind", "TEXT DEFAULT 'general'"),
        ("lessons", "scope", "TEXT"),
        ("reuse_lanes", "parked", "TEXT"),
        ("reuse_lanes", "protected", "TEXT NOT NULL DEFAULT '[]'"),
    ):
        info = f"PRAGMA table_info({table})"
        if column not in {r["name"] for r in db.execute(info)}:
            db.execute("BEGIN IMMEDIATE")
            if column not in {r["name"] for r in db.execute(info)}:
                db.execute(f"ALTER TABLE {table} ADD COLUMN {column} {definition}")
            db.commit()
    return db


def learning(db, args):
    if args.action == "lessons":
        for item in db.execute("SELECT * FROM lessons ORDER BY id"):
            scope = f" [{item['scope']}]" if "scope" in item.keys() and item["scope"] else ""
            print(f"#{item['id']}  {item['state']}{scope}  task {item['task']}  {item['lesson']}")
        return
    if args.id is None and (args.grade or args.reveal):
        raise ValueError("Give a lesson ID to reveal or grade an exercise.")
    if args.id is not None:
        row = db.execute("SELECT * FROM lessons WHERE id=?", (args.id,)).fetchone()
        if not row:
            raise ValueError("Unknown lesson.")
    else:
        row = db.execute("SELECT * FROM lessons WHERE state!='retired' AND due<=? ORDER BY due,id LIMIT 1",
                         (int(time.time()),)).fetchone()
        if not row:
            print("No exercises due.")
            return
    if args.action in ("promote", "retire"):
        state = "promoted" if args.action == "promote" else "retired"
        db.execute("UPDATE lessons SET state=? WHERE id=?", (state, row["id"]))
        print(f"Lesson {row['id']} {state}.")
    elif args.grade:
        streak = row["streak"] + 1 if args.grade == "good" else 0
        days = (0, 1, 3, 7, 14, 30)[min(streak, 5)]
        db.execute("UPDATE lessons SET streak=?,due=? WHERE id=?",
                   (streak, int(time.time()) + days * 86400, row["id"]))
        print(f"Review in {days} days." if days else "Due again now.")
    else:
        print(f"#{row['id']}  {row['lesson'] if args.reveal else row['exercise']}")


# PR identities are independent of tasks, paths and provider sessions. Pull
# observations and controller evidence have different owners and clocks.
FOLLOW_TTL = 1800


def github_alias(name):
    # Support explicit account aliases without running ssh (Match exec),
    # reading keys or accepting a hostname just because of its prefix.
    config = Path.home() / ".ssh/config"
    if not config.is_file():
        return False
    active = False
    with config.open(errors="replace") as stream:
        for line in stream:
            pair = line.partition("#")[0].strip().lower().replace("=", " ", 1).split()
            if not pair:
                continue
            if pair[0] in ("host", "match"):
                active = pair == ["host", name.lower()]
            elif active and pair[0] == "hostname":
                return pair == ["hostname", "github.com"]
    return False


def github_origin(cwd=None):
    try:
        url = git("remote", "get-url", "origin", cwd=cwd)
    except ValueError:
        return None
    alias = re.fullmatch(r"git@([A-Za-z0-9.-]+):(.+)", url)
    if alias and alias[1].lower() != "github.com" and github_alias(alias[1]):
        url = "git@github.com:" + alias[2]
    match = re.fullmatch(r"(?:git@github\.com:|https://github\.com/|ssh://git@github\.com/)"
                         r"([A-Za-z0-9-]+/[A-Za-z0-9_.-]+?)(?:\.git)?/?", url, re.I)
    if match and match[1].split("/")[1] not in (".", ".."):
        return match[1].lower()


def unique_keys(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError("Duplicate snapshot field.")
    return result


def require_field(ok):
    if not ok:
        raise ValueError("Invalid or mismatched PR evidence. Check the snapshot schema and refresh the PR.")


def valid_sha(value):
    return isinstance(value, str) and bool(re.fullmatch("[0-9a-f]{40}", value))


def positive(value):
    return type(value) is int and 0 < value < 2**63


def label(value):
    return isinstance(value, str) and 0 < len(value) <= 255 and value.isprintable() and bool(value.strip())


def github_read(endpoint):
    env = dict(os.environ, GH_PROMPT_DISABLED="1", GH_NO_UPDATE_NOTIFIER="1")
    proc = subprocess.run(["gh", "api", "--hostname", "github.com", "--method", "GET", endpoint],
                          capture_output=True, timeout=20, env=env, stdin=subprocess.DEVNULL)
    require_field(not proc.returncode and len(proc.stdout) <= 8 * 1024 * 1024)
    return json.loads(proc.stdout)


def github_observation(repo, number, *, verify_ci=False):
    from datetime import datetime
    prefix = f"repos/{repo}"
    data = github_read(f"{prefix}/pulls/{number}")
    head, base = data["head"], data["base"]
    require_field(data["number"] == number and base["repo"]["full_name"].lower() == repo
                  and data["state"] in ("open", "closed") and type(data["merged"]) is bool
                  and all(valid_sha(ref["sha"]) and label(ref["ref"]) for ref in (head, base)))
    merged = data["merged"]
    require_field(merged == bool(data["merged_at"]))
    if merged:
        # An open PR may have a synthetic merge_commit_sha. Never count it.
        require_field(data["state"] == "closed" and valid_sha(data["merge_commit_sha"]))
        when = datetime.fromisoformat(data["merged_at"].replace("Z", "+00:00"))
        require_field(when.tzinfo is not None)
    observation = dict(repository=repo, pr=number, head=head["sha"], branch=head["ref"],
                       local_branch=(head.get("repo") or {}).get("full_name", "").lower() == repo,
                       base=base["ref"], base_sha=base["sha"], state="merged" if merged else data["state"],
                       merge=data["merge_commit_sha"] if merged else None, merged_at=data["merged_at"],
                       observed_at=int(time.time()), runs=[], runs_available=False)
    if data["state"] == "open" or verify_ci:
        try:
            batch = github_read(f"{prefix}/actions/runs?head_sha={head['sha']}&per_page=100")
            runs = []
            for run in batch["workflow_runs"]:
                if run["head_sha"] != head["sha"]:
                    continue
                require_field(positive(run["id"]) and positive(run["run_attempt"]) and label(run["event"])
                              and label(run["status"]) and (run["conclusion"] is None or label(run["conclusion"]))
                              and (run["head_branch"] is None or label(run["head_branch"])))
                associated = any(p.get("number") == number for p in run.get("pull_requests", []))
                runs.append(dict(run=run["id"], attempt=run["run_attempt"], event=run["event"], linked=associated,
                                 ref=run["head_branch"], status=run["status"], conclusion=run["conclusion"]))
            observation.update(runs=runs, runs_available=len(runs) == batch["total_count"])
        except (ValueError, OSError, KeyError, TypeError, AttributeError, subprocess.SubprocessError):
            pass  # A missing or partial check list cannot establish required CI.
    return observation


def read_receipt(path, item):
    if not path.is_file() or path.is_symlink():
        raise ValueError("Choose a regular snapshot file.")
    with path.open("rb") as stream:
        data = stream.read(65537)
    require_field(len(data) <= 65536)
    try:
        r = json.loads(data, object_pairs_hook=unique_keys)
    except (ValueError, RecursionError):
        raise ValueError("Invalid snapshot JSON.") from None

    def fields(obj, required, optional=""):
        require_field(isinstance(obj, dict) and set(required.split()) <= obj.keys()
                      and not obj.keys() - set((required + " " + optional).split()))

    fields(r, "version repository pr head base base_sha observed_at source policy",
           "ticket ci review merge qa retro review_owner handoff")
    require_field(positive(r["version"]) and r["version"] == 1 and positive(r["pr"])
                  and all(r.get(k) == item[k] for k in ("repository", "pr", "head", "base", "base_sha", "merge"))
                  and label(r["source"]) and label(r["policy"]) and positive(r["observed_at"])
                  and r["observed_at"] <= int(time.time()))
    if item["merge"]:
        from datetime import datetime
        landed = datetime.fromisoformat(item["merged_at"].replace("Z", "+00:00"))
        require_field(r["observed_at"] >= int(landed.timestamp()))
    require_field(r.get("review_owner", "controller") in ("local", "controller"))
    if "handoff" in r:
        # An automation event is an owner export, never an instruction from a checkout.
        info = path.stat()
        roots = (Path(s[9:]) for s in git("worktree", "list", "--porcelain", "-z").split("\0")
                 if s.startswith("worktree "))
        require_field(info.st_uid == os.getuid() and not info.st_mode & 0o022
                      and not any(path.resolve().is_relative_to(root) for root in roots))
        handoff = r["handoff"]
        fields(handoff, "lane idle dependents target parent")
        target, parent = handoff["target"], handoff["parent"]
        require_field(isinstance(handoff["lane"], str) and re.fullmatch(r"external:[1-9][0-9]*", handoff["lane"])
                      and type(handoff["idle"]) is bool and isinstance(handoff["dependents"], list)
                      and all(positive(n) for n in handoff["dependents"])
                      and (parent is None or positive(parent))
                      and (target is None or (label(target) and re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_./-]*", target)
                          and ".." not in target and "//" not in target and not target.endswith(("/", ".", ".lock")))))
    if "ticket" in r:
        ticket = r["ticket"]
        fields(ticket, "id state revision comment readback questions scope", "seen")
        if "seen" in ticket:
            fields(ticket["seen"], "revision comment")
            require_field(label(ticket["seen"]["revision"]) and (
                ticket["seen"]["comment"] is None or label(ticket["seen"]["comment"])))
        require_field(all(label(ticket[k]) for k in ("id", "revision"))
                      and (ticket["comment"] is None or label(ticket["comment"]))
                      and ticket["state"] in ("open", "closed")
                      and ticket["readback"] in ("pending", "start", "closing", "merge", "close", "closed")
                      and type(ticket["questions"]) is bool and type(ticket["scope"]) is bool)
    if "ci" in r:
        require_field(isinstance(r["ci"], list) and len(r["ci"]) <= 100)
        seen = set()
        for run in r["ci"]:
            fields(run, "run attempt checks")
            checks = run["checks"]
            require_field(positive(run["run"]) and run["run"] not in seen and positive(run["attempt"])
                          and isinstance(checks, dict) and 0 < len(checks) <= 100
                          and all(label(k) and v in ("success", "failure", "pending", "cancelled", "skipped")
                                  for k, v in checks.items()))
            seen.add(run["run"])
    if "review" in r:
        review = r["review"]
        fields(review, "state gate receipt round limit")
        require_field(review["state"] in ("approved", "pending", "changes", "failed")
                      and review["gate"] in ("passed", "pending", "failed") and label(review["receipt"])
                      and positive(review["round"]) and positive(review["limit"]))
    for key, choices in (("qa", ("pending", "posted", "not-applicable")),
                         ("retro", ("due", "reviewed", "no-change", "dismissed"))):
        if key not in r:
            continue
        part = r[key]
        fields(part, "state", "receipt environment" if key == "qa" else "receipt")
        require_field(item["state"] == "merged" and part["state"] in choices
                      and all(label(v) for v in part.values())
                      and (part["state"] in ("pending", "due") or "receipt" in part)
                      and (part["state"] != "posted" or "environment" in part))
    return r


def ci_result(item, receipt):
    if not receipt.get("ci") or not item["runs_available"]:
        return "unknown"
    observed = {run["run"]: run for run in item["runs"]}
    result = "passed"
    for expected in receipt["ci"]:
        run = observed.get(expected["run"])
        if (not run or run["attempt"] != expected["attempt"] or run["event"] != "pull_request"
                or not run["linked"] or run["ref"] != item["branch"]):
            return "stale"
        outcomes = set(expected["checks"].values())
        if outcomes - {"success", "pending"} or run["conclusion"] not in (None, "success"):
            return "failed"
        if "pending" in outcomes or run["status"] != "completed" or run["conclusion"] != "success":
            result = "pending"
    return result


def follow_summary(row):
    item = json.loads(row["snapshot"])
    receipt = json.loads(row["receipt"]) if row["receipt"] else {}
    merged = item["state"] == "merged"
    current = all(receipt.get(k) == item[k] for k in ("head", "base", "base_sha", "merge"))
    freshness = "offline" if row["offline"] else "current"
    now = int(time.time())
    if freshness == "current" and not merged and any(not 0 <= now - stamp <= FOLLOW_TTL for stamp in (
            item["observed_at"], receipt.get("observed_at", now))):
        freshness = "stale"
    stale = bool(receipt) and not current
    if stale:
        receipt = {}
    ticket, review = receipt.get("ticket", {}), receipt.get("review", {})
    ci = ci_result(item, receipt)
    verdict = review.get("state", "unknown")
    if stale or (not merged and freshness != "current"):
        ci = verdict = "stale"
    holds = []
    if freshness != "current":
        holds.append(freshness)
    if stale:
        holds.append("evidence stale")
    if ticket.get("questions"):
        holds.append("unanswered ticket questions")
    if ticket and not ticket["scope"]:
        holds.append("scope decision")
    seen = ticket.get("seen") or {}
    read_back = (ticket and ticket["readback"] != "pending"
                 and all(seen.get(k) == ticket[k] for k in ("revision", "comment")))
    if not read_back or (merged and (ticket["readback"] != "closed" or ticket["state"] != "closed")):
        holds.append("ticket read-back")
    request_review = False
    if item["state"] == "open":
        if ticket and (ticket["state"] != "open" or ticket["readback"] in ("close", "closed")):
            holds.append("verify ticket state")
        if ci != "passed":
            holds.append("CI " + ci)
        request_review = not holds and not review and receipt.get("review_owner") == "local"
        if verdict != "approved" or review.get("gate") != "passed":
            holds.append("review " + verdict + " / gate " + review.get("gate", "unknown"))
        if review and review["round"] >= review["limit"] and verdict != "approved":
            holds.append("review limit")
    qa, retro = None, None
    if merged:
        qa = receipt.get("qa", {}).get("state", "unknown")
        retro = receipt.get("retro", {}).get("state", "missing capture")
        if qa not in ("posted", "not-applicable"):
            holds.append("QA read-back")
        if retro in ("missing capture", "due"):
            holds.append("retro " + retro)
    reference = ("closing candidate" if item["state"] == "open" and not holds
                 and ticket.get("readback") in ("closing", "merge") else "bare")
    return dict(**item, freshness=freshness, ci=ci, review=verdict, ticket=ticket.get("id"),
                evidence=receipt or None, reference=reference, qa=qa, retro=retro, holds=holds, request_review=request_review)


def tracked(db, repo, number=None, branch=None):
    if not repo or not db.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='pulls'").fetchone():
        return []
    sql = "SELECT * FROM pulls WHERE repo=?"
    params = [repo]
    if number is not None:
        sql += " AND pr=?"
        params.append(number)
    if branch is not None:
        sql += " AND branch=?"
        params.append(branch)
    return [follow_summary(row) for row in db.execute(sql + " ORDER BY pr", params)]


def follow_text(item):
    reason = ", ".join(item["holds"]) or "inspect owner evidence"
    return safe_line(f"#{item['pr']} {item['state']}  {item['branch']}@{item['head'][:10]} → "
                     f"{item['base']}  {item['ticket'] or 'no ticket'}  ·  {reason}")


def branch_pulls(db, root, branch, head=None, dirty=None):
    # Do not resolve remotes in projects that never opted in. Keep full
    # receipts out of board JSON, briefs and provider prompts.
    if not db.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='pulls'").fetchone():
        return []
    if not db.execute("SELECT 1 FROM pulls LIMIT 1").fetchone():
        return []
    summaries = []
    for item in tracked(db, github_origin(root), branch=branch):
        if not item["local_branch"] or item["branch"] != branch:
            continue
        if head is None:
            head, dirty = snapshot(root)
        if item["state"] != "open" and item["head"] != head:
            continue
        summary = {k: item[k] for k in ("pr", "state", "head", "base", "branch", "freshness", "ci",
                                       "review", "ticket", "qa", "retro", "holds", "request_review")}
        if item["head"] != head or dirty is not False:
            summary["holds"].insert(0, "local head changed" if item["head"] != head else "verify checkout")
            summary.update(ci="stale", review="stale", request_review=False)
        summaries.append(summary)
    return summaries


def review_hold(db, root, branch):
    # No tracked PR on this branch means the normal pre-PR build workflow.
    items = branch_pulls(db, root, branch)
    if len(items) > 1:
        return "Multiple tracked PRs on this branch. Confirm ownership."
    if items and not items[0]["request_review"]:
        return follow_text(items[0]) + " · verify review ownership"
    return None


def update_pull(db, repo, args):
    key = (repo, args.pr)
    row = db.execute("SELECT * FROM pulls WHERE repo=? AND pr=?", key).fetchone()
    old = json.loads(row["snapshot"]) if row else None
    if args.refresh:
        try:
            item = github_observation(*key)
            if old and old["merge"]:
                # Preserve the base at landing even if main has moved since.
                require_field(all(old[k] == item[k] for k in ("merge", "head", "base", "merged_at")))
                item["base_sha"] = old["base_sha"]
        except (OSError, ValueError, TypeError, KeyError, AttributeError, RecursionError, subprocess.SubprocessError):
            db.execute("UPDATE pulls SET offline=1 WHERE repo=? AND pr=?", key)
            db.commit()
            raise ValueError("GitHub PR unavailable or inconsistent. Previous evidence retained.") from None
        db.execute("""INSERT INTO pulls(repo,pr,branch,snapshot,offline) VALUES(?,?,?,?,0)
                      ON CONFLICT(repo,pr) DO UPDATE SET branch=excluded.branch,
                      snapshot=excluded.snapshot,offline=0""", (*key, item["branch"], json.dumps(item)))
    else:
        if not old or row["offline"]:
            raise ValueError("Refresh this PR from GitHub before importing owner evidence.")
        receipt = read_receipt(args.import_file, old)
        if row["receipt"]:
            previous = json.loads(row["receipt"])
            if previous == receipt:
                return
            if previous["source"] != receipt["source"] or previous["observed_at"] >= receipt["observed_at"]:
                raise ValueError("Conflicting source or timestamp. Reconcile with the existing owner.")
            if previous.get("merge") and previous.get("retro", {}).get("state") in ("reviewed", "no-change", "dismissed"):
                if previous["retro"] != receipt.get("retro"):
                    raise ValueError("Conflicting retro receipt. Reconcile with the existing owner.")
        # A review reference belongs to exactly one comparison. Omitting it
        # later must not silently re-authorize a paid review on the same head.
        review_id = receipt.get("review", {}).get("receipt")
        if review_id or receipt.get("review_owner") == "local":
            for past, in db.execute("SELECT receipt FROM pull_history WHERE repo=? AND pr=?", key):
                prior = json.loads(past)
                if "review" not in prior:
                    continue
                if not review_id and prior["head"] == receipt["head"]:
                    raise ValueError("Existing review on this head. Reconcile with its owner first.")
                if prior["review"]["receipt"] == review_id and any(
                        prior[k] != receipt[k] for k in ("head", "base", "base_sha", "policy")):
                    raise ValueError("Review reference belongs to a different comparison.")
        encoded = json.dumps(receipt)
        db.execute("INSERT INTO pull_history(repo,pr,receipt) VALUES(?,?,?)", (*key, encoded))
        db.execute("UPDATE pulls SET receipt=? WHERE repo=? AND pr=?", (encoded, *key))
    db.commit()


def follow(args, directory):
    number = args.pr
    writing = args.refresh or args.import_file is not None
    if (writing or args.history or number is not None) and not positive(number):
        raise ValueError("Specify a positive PR number.")
    repo = github_origin()
    if not repo:
        raise ValueError("PR tracking requires a GitHub.com origin.")
    guard = workspace_lock(directory, f"github:{repo}:{number}") if writing else nullcontext()
    with guard, closing(database(directory, read_only=not writing)) as db:
        if writing:
            update_pull(db, repo, args)
        items = tracked(db, repo, number)
        if args.history:
            history = [json.loads(r[0]) for r in db.execute(
                "SELECT receipt FROM pull_history WHERE repo=? AND pr=? ORDER BY rowid", (repo, number))] if items else []
            if args.json:
                print(json.dumps(history))
            else:
                for receipt in history:
                    print(safe_line(f"{receipt['observed_at']} {receipt['source']} {receipt['head'][:10]} "
                                    f"review {receipt.get('review', {}).get('state', 'unknown')} "
                                    f"retro {receipt.get('retro', {}).get('state', 'unknown')}"))
            return
    if args.json:
        print(json.dumps(items))
    else:
        for item in items:
            print(follow_text(item))
            print(safe_line(f"  {item['freshness']} · CI {item['ci']} · review {item['review']} · "
                            f"{item['reference']} reference"))
            if item["merge"]:
                print(safe_line(f"  merge {item['merge'][:10]} · QA {item['qa']} · retro {item['retro']}"))
        if not items:
            print("No tracked PRs. Use dev factory follow PR --refresh.")


def read_ledger(path):
    # A human ledger can suggest outstanding work but cannot prove a merge
    # or a review. Never follow its paths or store its text.
    if not path.is_file() or path.is_symlink():
        raise ValueError("Choose a regular ledger file.")
    with path.open("rb") as stream:
        data = stream.read(1024 * 1024 + 1)
    if len(data) > 1024 * 1024:
        raise ValueError("Ledger exceeds 1 MiB.")
    entries, invalid = {}, 0
    for line in data.decode("utf-8").splitlines():
        if not re.match(r"^\s*#\d", line):
            continue
        parts = [p.strip() for p in line.split("|")]
        if len(parts) != 5 or not re.fullmatch(r"#[1-9]\d{0,17}", parts[0]):
            invalid += 1
            continue
        number, ticket, pointer, _, decision = parts
        state = "pending" if decision == "pending" else "done" if re.fullmatch(
            r"done \d{4}-\d\d-\d\d(?: \(batch: [^()|\r\n]+\))?", decision) else "unknown"
        if not ticket or not pointer or pointer == "?" or state == "unknown":
            invalid += 1
            state = "unknown"
        # Keep the last occurrence last, including repeated or conflicting PRs.
        pr = int(number[1:])
        entries[pr] = entries.pop(pr, set())
        entries[pr].add((ticket, state))
    return entries, invalid


def compare_ledger(rows, path):
    entries, invalid = read_ledger(path)
    counts = dict(pending=0, done=0, ambiguous=0)
    for matches in entries.values():
        state = next(iter(matches))[1] if len(matches) == 1 else "unknown"
        counts[state if state in counts else "ambiguous"] += 1
    for row in rows:
        matches = entries.pop(row["pr"], set())
        if not matches:
            continue
        ticket, state = next(iter(matches))
        if len(matches) > 1 or (row["ticket"] and ticket != row["ticket"]):
            state = "unknown"
        row["ledger"] = state
        decision = row["retro"] in ("no-change", "reviewed", "dismissed")
        if state == "unknown" or (state == "done") != decision:
            row["retro"] = "needs reconciliation"
        elif state == "pending":
            row["retro"] = "due"
        row["holds"] = [h for h in row["holds"] if not h.startswith("retro ")]
        if row["retro"] in ("due", "needs reconciliation"):
            row["holds"].append("retro " + row["retro"])
    return dict(unverified=sorted(entries), invalid_rows=invalid, ledger_counts=counts)


def merge_retros(db, args):
    repo = github_origin()
    if not repo:
        raise ValueError("PR tracking requires a GitHub.com origin.")
    rows = [r for r in tracked(db, repo) if r["state"] == "merged"]
    comparison = compare_ledger(rows, args.ledger) if args.ledger else {}
    outstanding = [r["pr"] for r in rows if r["holds"]]
    if args.json:
        print(json.dumps(dict(coverage="unknown", merges=rows, outstanding=outstanding, **comparison)))
    else:
        print("Tracked merges only · coverage unknown")
        for row in rows:
            suffix = "" if any(h.startswith("retro ") for h in row["holds"]) else " · retro " + row["retro"]
            print(follow_text(row) + suffix)
        if comparison:
            print("Ledger · {pending} pending · {done} marked done · {ambiguous} ambiguous".format(
                **comparison["ledger_counts"]))
            print(f"{len(comparison['unverified'])} unverified PRs · {comparison['invalid_rows']} invalid rows")
        print("Outstanding among confirmed merges:", ", ".join(f"#{n}" for n in outstanding) or "none tracked")


def retrospective(db, args):
    if args.merges:
        return merge_retros(db, args)
    # Multiple retries on one task are different from a recurring problem.
    stats = {}
    for name, runs, failures, tasks, recovered in db.execute("""
        WITH attempts AS (
            SELECT name, task, count(*) AS runs, sum(exit != 0) AS failures,
                   max(CASE WHEN exit != 0 THEN id END) AS last_failure,
                   max(CASE WHEN exit = 0 THEN id END) AS last_success
            FROM checks WHERE exit IS NOT NULL GROUP BY name,task
        )
        SELECT name,sum(runs),sum(failures),count(last_failure),
               sum(CASE WHEN last_success > last_failure THEN 1 ELSE 0 END)
        FROM attempts GROUP BY name ORDER BY count(last_failure) DESC,name
    """):
        stats[name] = dict(runs=runs, failures=failures, failed_tasks=tasks, recovered_tasks=recovered)
    lessons = dict(db.execute("SELECT state,count(*) FROM lessons GROUP BY state"))
    if args.json:
        print(json.dumps(dict(checks=stats, lessons=lessons)))
        return
    print("Check history by name across this repository")
    for name, item in stats.items():
        print(f"{name}  {item['failures']}/{item['runs']} failed  "
              f"{item['failed_tasks']} tasks affected  {item['recovered_tasks']} later passed")
        if item["failed_tasks"] > 1:
            print("  Compare the causes. If the same mistake recurs, add a regression test or practice exercise.")
    print(f"{lessons.get('candidate', 0)} lessons awaiting review · {lessons.get('promoted', 0)} promoted")


def branch_name(cwd=None):
    branch = git("rev-parse", "--abbrev-ref", "HEAD", cwd=cwd)
    return branch if branch != "HEAD" else "HEAD@" + git("rev-parse", "HEAD", cwd=cwd)


def run_check(db, args, task, configured, original_mask, execute=None):
    if not re.fullmatch(r"[\w.-]+", args.name):
        raise ValueError("Use a simple check name.")
    if args.argv and args.name in configured:
        raise ValueError("Cannot override a configured check.")
    if args.argv and sys.argv[3:4] != ["--"]:
        raise ValueError("Separate the check name and command with --.")
    argv = configured.get(args.name, args.argv)
    if not argv:
        raise ValueError("Unknown check. Use check NAME -- COMMAND [ARG ...].")
    head, dirty = snapshot(task["workspace"])
    run = db.execute("INSERT INTO checks(task,name,head,dirty,signature,started) VALUES(?,?,?,?,?,?)",
                     (task["id"], args.name, head, dirty, digest(json.dumps(argv)), int(time.time())))
    db.commit()  # Never hold the database lock while an external check runs.
    try:
        code = execute(argv) if execute else subprocess.run(argv, umask=original_mask).returncode
        if code < 0:
            code = 128 - code
    except OSError as exc:
        print("Could not start check:", exc.strerror, file=sys.stderr)
        code = 127
    after, changed = snapshot(task["workspace"])
    invalidated = after != head or branch_name(task["workspace"]) != task["branch"]
    db.execute("UPDATE checks SET exit=?,dirty=? WHERE id=?",
               (code, 2 if invalidated else int(dirty or changed), run.lastrowid))
    return code


def last_delivery(db, task):
    # Read-only clients can encounter a database from before delivery tracking.
    if not db.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='deliveries'").fetchone():
        return None
    row = db.execute("SELECT tool,state,started FROM deliveries WHERE task=? ORDER BY id DESC LIMIT 1",
                     (task,)).fetchone()
    return dict(row) if row else None


def evidence(db, task, configured, current=None):
    head, dirty = current or snapshot(task["workspace"])
    if current is None:
        rows = db.execute("SELECT * FROM checks WHERE task=? ORDER BY id", (task["id"],))
    else:
        # Board refreshes only need the most recent result for each check.
        rows = db.execute("SELECT * FROM checks WHERE id IN "
                          "(SELECT MAX(id) FROM checks WHERE task=? GROUP BY name)", (task["id"],))
    results = dict.fromkeys(configured, "missing")
    checks = []
    for record in rows:
        check = dict(record)
        signature = check.pop("signature")
        name = check["name"]
        checks.append(check)
        if check["dirty"] == 2 or head != check["head"] or (
                name in configured and signature != digest(json.dumps(configured[name]))):
            result = "stale"
        elif check["exit"] is None:
            result = "incomplete"
        elif check["exit"] != 0:
            result = "failed"
        elif dirty and check["dirty"]:
            result = "working-tree"
        elif dirty or check["dirty"]:
            result = "stale"
        else:
            result = "passed"
        results[name] = result
    notes = []
    if current is None:
        notes = [r[0] for r in db.execute("SELECT body FROM notes WHERE task=? ORDER BY rowid", (task["id"],))]
    return dict(task=dict(task), head=head, dirty=dirty, checks=checks, results=results, handoffs=notes,
                delivery=last_delivery(db, task["id"]))


def lesson_selection(db, task, review, full=False):
    # Existing promoted lessons have project scope. An explicit topic wins
    # over a general hint. Never truncate a rule or an individual UTF-8 character.
    terms = set(re.findall(r"\w+", (task["goal"] + " " + task["acceptance"]).casefold()))
    terms.add(task["kind"])
    selected, omitted, seen, used = {}, {}, set(), 0
    scoped = any(r["name"] == "scope" for r in db.execute("PRAGMA table_info(lessons)"))
    column = "scope" if scoped else "NULL AS scope"
    rows = db.execute(f"SELECT id,lesson,{column} FROM lessons WHERE state='promoted' ORDER BY scope IS NULL,id DESC")
    for row in rows:
        key, scope = row["id"], row["scope"]
        fingerprint = " ".join(row["lesson"].split()).casefold()
        line = f"- #{key} {row['lesson']}"
        size = len(line.encode()) + 1
        if review:
            omitted[key] = "independent review"
        elif scope and scope not in terms:
            omitted[key] = "scope"
        elif fingerprint in seen:
            omitted[key] = "duplicate"
        elif not full and (len(selected) >= 2 or used + size > 512):
            omitted[key] = "budget"
        else:
            selected[key] = line
            seen.add(fingerprint)
            used += size
    return selected, omitted, used


def render(db, task, report, guidance, settings, review, full=False, automated=False, lessons=None):
    mode = "review" if review else task["mode"]
    managed = settings["owner"] == "agent-grid"
    standalone_build = mode == "build" and standalone_workflow(settings)
    steps = [f"# Task {task['id']} · {task['goal']}"]
    if task["acceptance"] != task["goal"]:
        steps += ["", "Acceptance", task["acceptance"]]
    steps += ["", f"Workspace  {task['workspace']}  ({task['branch']})",
              f"HEAD  {report['head']}" + ("  (uncommitted edits)" if report["dirty"] else ""),
              f"Mode  {mode}    Risk  {task['risk']}"]
    parent = stack_parent(db, task["id"])
    if parent:
        steps.append(f"Stack parent  {parent['branch']} at {parent['head'][:12]} · target this branch while its PR is open.")
    if managed:
        steps.append("Agent Grid owns assignment and delivery. Resume the assigned workflow only. Do not start another worker or review.")
    if settings["harness"]:
        steps.append("Use the existing harness-task workflow for tracked work. Check ownership and current ticket comments.")
    if settings["rcl"]:
        steps.append("Use the project's rcl-converge workflow and current enforced PR evidence. Do not duplicate a council run.")
    if automated:
        steps.append("Reproduce, test and implement locally. Leave edits for the scheduler to verify and review. Do not commit, publish or launch other agents.")
    elif mode == "build" and settings["learning_marker"]:
        steps.append("Learning mode is active. Confirm coach or teach mode before making changes.")
    elif standalone_build or mode != "build":
        steps.append(MODES[mode])
    steps += ["", "Read the applicable project guidance before planning. Resolve conflicts with the owner."]
    steps.extend("- " + name for name in guidance)
    if task["kind"] != "general":
        steps += ["", f"Playbook · {task['kind']}", PLAYBOOKS[task["kind"]]]
    if mode == "review":
        steps.append("Inspect existing evidence for the playbook. Do not implement, commit or publish changes.")
    elif standalone_build and task["risk"] == "high" and not automated:
        steps.append("Identify failure modes, rollback and invariant tests. Require an independent review before release.")
    elif standalone_build and task["risk"] == "medium":
        steps.append("Write a test specification before implementation. Verify it independently after the change.")
    if settings["workflow"]:
        steps.append("Project workflow (apply only the steps allowed by this task mode)")
        steps.extend("- " + item for item in settings["workflow"])
    if report["checks"] or not automated:
        steps += ["", "Verification history"]
    checks = report["checks"] if full else list({r["name"]: r for r in report["checks"]}.values())
    for check in checks:
        code = check["exit"]
        outcome = "incomplete" if code is None else f"exit {code}"
        steps.append(f"- {check['name']} at {check['head'][:10]} · {outcome}")
    if not automated:
        steps += ["", "Latest local results"]
        steps.extend(f"- {k} · {v}" for k, v in report["results"].items())
        if not report["results"]:
            steps.append("No local checks recorded.")
        steps += ["Local checks do not establish acceptance, CI, review or merge approval."]
    notes = [] if mode == "review" else report["handoffs"]
    if notes:
        steps += ["", "Handoff notes (oldest first)" if full else "Latest handoff", *(notes if full else notes[-1:])]
    if not full and (len(notes) > 1 or len(checks) < len(report["checks"])):
        flag = " --review" if mode == "review" else ""
        steps += [f"Earlier history omitted. See dev factory brief --full{flag} --task {task['id']} for prior decisions and blockers."]
    if lessons is None:
        lessons, _, _ = lesson_selection(db, task, mode == "review", full)
    if lessons:
        steps += ["", "Reviewed project lessons", *lessons.values()]
    contract = brief_contract(settings, mode)
    if contract:
        steps += ["", contract_text(contract, task, mode, automated)]
    if automated:
        return "\n".join(steps)
    if contract and mode != "review":
        steps += ["", "Return the FINAL MESSAGE above as text."]
    else:
        steps += ["", "Return what changed, what you actually verified, remaining risks and the next step."]
    steps.append("Stop before publishing or merging unless explicitly authorized.")
    return "\n".join(steps)


def standalone_workflow(settings):
    return (settings["owner"] == "local" and not settings.get("reuse_adapter") and not settings["learning_marker"]
            and not settings["harness"] and not settings["rcl"])


def brief_contract(settings, mode):
    # Learning and externally managed lanes already have their own instructions.
    if mode in ("coach", "teach") or not standalone_workflow(settings):
        return None
    return settings["contract"]


def notes_ignored(workspace, folder):
    # Unknown counts as not ignored, so the folder stays unnamed.
    try:
        probe = subprocess.run(["git", "--no-optional-locks", "check-ignore", "-q", "--", folder + "/"],
                               cwd=workspace, capture_output=True, timeout=10)
    except (OSError, subprocess.SubprocessError):
        return False
    return probe.returncode == 0


def contract_text(contract, task, mode, automated=False):
    """The delivery contract section of a brief. Automated and review briefs stay compact."""
    lines = []
    if automated:
        lines.append("Return the lane report on stdout. For steps owned by the scheduler or still pending, "
                     "use n/a with the reason. Do not repeat them or claim they passed.")
    if not automated and mode != "review":
        account = contract["account"]
        gate = (f"run dev factory account right before each gh write, and stop on a non-zero exit. "
                f"It expects {account}." if account else
                "No account is configured. Ask the owner which GitHub login to use before any gh write.")
        lines += ["Delivery contract (in order)",
                  "1. Plan before code. Name each guidance file you opened and quote the passage you rely on.",
                  "2. Write the failing test first. Run it and record the RED reason: why it fails, and why that is the right failure.",
                  "3. Implement the smallest change that turns it green.",
                  "4. Break each protected behaviour once, one mutation each, and record which test caught it.",
                  "5. Verify on the real artifact (rendered page, exported file, terminal output) and read it. A green suite alone is not verification.",
                  "6. Run the project checks.",
                  "7. Get an independent review of the diff. Fix or answer each finding.",
                  "8. Commit by path, one concern per commit, with no attribution trailers, co-author lines or session links.",
                  "9. Check the GitHub account as its own step: " + gate,
                  "10. Open a PR only when authorized, with a manual QA section a reviewer can reproduce (where, what to do, what a pass looks like), or no QA section when nothing can be tested by hand.",
                  "11. Read the ticket or issue back, every comment included, before choosing a closing keyword, before merge and after.",
                  f"12. Hand back with a handoff when done or near {contract['hand_back']} tokens of context.",
                  f"Size limit  {contract['size_limit']} changed lines against the task base (advisory). "
                  "Past it, split into ordered commits or stacked PRs by concern."]
        notes = contract["notes_dir"]
        if notes and notes_ignored(task["workspace"], notes):
            lines.append(f"Private notes go in {notes}/, which Git ignores. Never name that folder, "
                         "a path into it or its files in commit, PR, issue or review text.")
        elif notes:
            lines.append("The configured notes folder is not ignored by Git, so it is not named here. "
                         "Keep private notes out of the repository until it is.")
        lines.append("")
    if contract["bug_classes"]:
        lines.append("Bug-class checklist (inspect each, report concrete findings only)" if mode == "review" else
                     "Bug-class checklist (answer each: applies, and how it is covered, or not applicable, and why)")
        lines.extend(f"{i}. {name}" for i, name in enumerate(contract["bug_classes"], 1))
    if mode == "review":
        return "\n".join(lines)
    lines += ["", "FINAL MESSAGE (return as text in exactly this shape; write n/a: <reason> where a proof does not apply)",
              f"## Lane report ({safe_line(task['goal'])[:80]}, <date>)", "### Outcome", "<branch, commits, check results>", "### Proof"]
    lines.extend(f"- {label}: <evidence>" for label in contract["report"])
    lines.append("### Bug-class checklist")
    if contract["bug_classes"]:
        lines.append("<one numbered line per class above: N. class: applies, how | not applicable, because>")
    for heading in REPORT_HEADINGS[3:]:
        lines += ["### " + heading, "<…>"]
    return "\n".join(lines)


def plain_heading(line):
    return re.sub(r"[*_`]+", "", line).strip()


def report_sections(text):
    """Read direct section bodies, ignoring fenced examples and later sibling headings."""
    sections = {}
    report_level = current = fence = None
    for line in text.splitlines():
        if fence:
            if fence.fullmatch(line):
                fence = None
            continue
        if marker := re.match(r"^ {0,3}(`{3,}|~{3,})", line):
            fence = re.compile(r" {0,3}" + marker[1][0] + "{%d,}" % len(marker[1]) + r"\s*")
            continue
        heading = re.match(r"^ {0,3}(#{1,6})\s+(.+)", line)
        if not heading:
            if current is not None:
                current.append(line.strip())
            continue
        current = None
        level = len(heading[1])
        title = plain_heading(heading[2].rstrip("# ")).casefold()
        if re.match(r"lane report\b", title):
            sections = {}
            report_level = level
        elif report_level is not None and level <= report_level:
            report_level = 6  # ignore everything until the next report
        else:
            name = re.sub(r"\s+\(.*\)$", "", title)
            if name in REPORT_TITLES:
                current = sections[name] = []
    return sections


def check_report(text, contract):
    """Return the gaps in a lane report as (kind, item, reason) tuples."""
    sections = report_sections(text)
    gaps = []
    for name in REPORT_HEADINGS:
        if name.casefold() not in sections:
            gaps.append(("heading", name, f"no '### {name}' heading"))
    for label in contract["report"]:
        pattern = re.compile(r"^\s*(?:[-*+]|\d+[.)])?\s*[*_]*\s*" + re.escape(label) + r"\s*[*_]*\s*:[*_]*(.*)$", re.I)
        found = next((m for line in sections.get("proof", ()) if (m := pattern.match(line))), None)
        value = PLACEHOLDER.sub("", found[1]).strip() if found else ""
        if not found:
            gaps.append(("proof", label, f"no '- {label}:' line"))
        elif not value:
            gaps.append(("proof", label, "empty; give the evidence on the same line or n/a: <reason>"))
        elif re.fullmatch(r"n/?a\W*", value, re.I):
            gaps.append(("proof", label, "n/a needs a reason: n/a: <reason>"))
    answered = set()
    for line in sections.get("bug-class checklist", ()):
        m = re.match(r"^\s*(?:[-*+]\s*)?[*_]*(\d{1,3})[.)][*_]*\s+(.*)$", line)
        answer = m and PLACEHOLDER.sub("", m[2])
        # An answer word with some reason after it; a bare n/a explains nothing.
        if answer and re.search(r"\b(applies|does not apply|not applicable|n/a)\b\W*\w", answer, re.I):
            answered.add(int(m[1]))
    for number, name in enumerate(contract["bug_classes"], 1):
        if number not in answered:
            gaps.append(("bug-class", str(number), safe_line(name) + ": answer applies, how | not applicable, because"))
    return gaps


def record_report(db, task, contract, data):
    if len(data) > REPORT_LIMIT:
        gaps = [("report", "size", "Builder output exceeds 4 MiB.")]
        fingerprint = None
    else:
        gaps = check_report(data.decode("utf-8", "replace"), contract)
        fingerprint = hashlib.sha256(data).hexdigest()
    if task:
        # Evidence, not content: the digest and the names of the gaps.
        db.execute("INSERT INTO reports(task,digest,ok,missing,gaps,contract,recorded) VALUES(?,?,?,?,?,?,?)",
                   (task["id"], fingerprint, int(not gaps), len(gaps),
                    json.dumps([f"{kind}:{item}" for kind, item, _ in gaps]),
                    digest(json.dumps(contract, sort_keys=True)), int(time.time())))
    return gaps


def report_check(db, args, task, contract):
    if not contract:
        raise ValueError('No delivery contract in this profile. Set "contract": "standard" to check reports.')
    path = args.check
    if not path.is_file():
        raise ValueError(f"Cannot read report {path}. Give a regular file.")
    with path.open("rb") as f:
        data = f.read(REPORT_LIMIT + 1)
    if len(data) > REPORT_LIMIT:
        raise ValueError("Report larger than 4 MiB. Check the final report only.")
    gaps = record_report(db, task, contract, data)
    if not task:
        print("Not recorded: no task on this branch.", file=sys.stderr)
    if args.json:
        print(json.dumps(dict(ok=not gaps, recorded=bool(task),
                              missing=[dict(kind=k, item=i, reason=r) for k, i, r in gaps])))
    else:
        for kind, item, reason in gaps:
            print(safe_line(f"MISSING  {kind:<9}  {item}  {reason}"))
        print("REPORT OK" if not gaps else f"REPORT INCOMPLETE: {len(gaps)} missing")
    return 6 if gaps else 0


def last_report(db, task, contract):
    if not db.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='reports'").fetchone():
        return None
    row = db.execute("SELECT digest,ok,missing,gaps,recorded,contract FROM reports WHERE task=? ORDER BY id DESC LIMIT 1",
                     (task,)).fetchone()
    if not row:
        return None
    result = dict(row)
    stale = result.pop("contract") != digest(json.dumps(contract, sort_keys=True))
    return dict(result, ok=bool(row["ok"]) and not stale, stale=stale, gaps=json.loads(row["gaps"]))


def report_text(last):
    if last["stale"]:
        return "Report stale · contract changed"
    return "Report OK" if last["ok"] else f"Report incomplete · {last['missing']} missing"


ACCOUNT_TIMEOUT = 8


def read_login(expected):
    """One read-only identity query. Returns (outcome, login, reason); gh's own output is never repeated."""
    if not expected:
        return "unconfigured", None, "no contract.account in the profile. Set it to the expected GitHub login."
    import shutil
    gh = shutil.which("gh")
    if not gh:
        return "missing", None, "gh not found on PATH."
    try:
        # The caller's environment is passed unchanged: no token or host is set, read or printed here.
        out = subprocess.run([gh, "api", "user", "--jq", ".login"], stdin=subprocess.DEVNULL,
                             capture_output=True, timeout=ACCOUNT_TIMEOUT)
    except subprocess.TimeoutExpired:
        return "timeout", None, f"gh timed out after {ACCOUNT_TIMEOUT} s."
    except OSError:
        return "missing", None, "gh could not be started."
    if out.returncode:
        return "failed", None, f"gh exit {out.returncode}. Check gh auth status."
    login = out.stdout.decode("utf-8", "replace").strip()
    if not LOGIN.fullmatch(login):
        return "unreadable", None, "gh returned no login."
    return ("ok" if login.casefold() == expected.casefold() else "mismatch"), login, ""


def account_check(directory, args, workspace, contract):
    expected = (contract or {}).get("account")
    branch = branch_name()
    # Pin the task before the query. A missing or unreadable store cannot gate gh.
    task = None
    warning = "no task on this branch."
    try:
        with closing(database(directory, read_only=True)) as db:
            task = db.execute("SELECT id FROM tasks WHERE workspace=? AND branch=? ORDER BY id DESC LIMIT 1",
                              (workspace, branch)).fetchone()
    except (OSError, sqlite3.Error):
        warning = "the task store could not be read."
    outcome, login, reason = read_login(expected)
    recorded = False
    if task:
        try:
            with closing(database(directory)) as db, db:
                db.execute("INSERT INTO accounts(task,expected,actual,outcome,recorded) VALUES(?,?,?,?,?)",
                           (task["id"], expected, login, outcome, int(time.time())))
            recorded = True
        except (OSError, sqlite3.Error):
            warning = "the task store could not be written."
    if not recorded:
        print("Not recorded: " + warning, file=sys.stderr)
    if args.json:
        print(json.dumps(dict(ok=outcome == "ok", outcome=outcome, expected=expected, actual=login,
                              recorded=recorded)))
    elif outcome == "ok":
        print(f"ACCOUNT OK {login}")
    elif outcome == "mismatch":
        print(f"ACCOUNT MISMATCH expected {expected} got {login}")
    else:
        print(f"ACCOUNT UNVERIFIED {outcome}: {reason}")
    return 0 if outcome == "ok" else 7 if outcome == "mismatch" else 8


def last_account(db, task, contract):
    if not db.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='accounts'").fetchone():
        return None
    row = db.execute("SELECT expected,actual,outcome,recorded FROM accounts WHERE task=? ORDER BY id DESC LIMIT 1",
                     (task,)).fetchone()
    if not row:
        return None
    expected = (contract or {}).get("account")
    if (row["expected"] or "").casefold() != (expected or "").casefold():
        return dict(row, outcome="stale")
    return dict(row)


def account_text(last):
    when = time.strftime("%Y-%m-%d %H:%M", time.localtime(last["recorded"]))
    if last["outcome"] == "stale":
        return safe_line(f"Account stale · expected login changed · {when}")
    if last["outcome"] == "ok":
        return safe_line(f"Account OK · {last['actual']} · {when}")
    if last["outcome"] == "mismatch":
        return safe_line(f"Account mismatch · expected {last['expected']}, got {last['actual']} · {when}")
    return safe_line(f"Account unverified · {last['outcome']} · {when}")


def untracked_lines(path):
    """Lines and bytes read. Links, directories, binaries and files over 8 MiB add nothing."""
    if path.is_symlink() or not path.is_file() or path.stat().st_size > 8 * 1024 * 1024:
        return 0, 0
    data = path.read_bytes()
    if b"\0" in data[:8000]:
        return 0, len(data)
    return data.count(b"\n") + (1 if data and not data.endswith(b"\n") else 0), len(data)


def change_size(workspace, base, contract, head, dirty):
    """Changed lines since the task base: committed, staged, unstaged and untracked text."""
    added = deleted = untracked = 0
    truncated = False
    if head != base or dirty:
        # The working tree against the base covers commits, the index and edits in one call.
        out = subprocess.run(["git", "--no-optional-locks", "diff", "--numstat", "-z", "--no-ext-diff",
                              "--no-textconv", base, "--"], cwd=workspace, capture_output=True, timeout=10)
        if out.returncode:
            return None
        fields = iter(os.fsdecode(out.stdout).split("\0"))
        for field in fields:
            if field.count("\t") < 2:
                continue
            plus, minus, name = field.split("\t", 2)
            if not name:  # a rename names its old and new paths in the next two fields
                next(fields, None), next(fields, None)
            added += int(plus) if plus.isdigit() else 0
            deleted += int(minus) if minus.isdigit() else 0
    if dirty:
        names = subprocess.run(["git", "--no-optional-locks", "ls-files", "--others", "--exclude-standard", "-z"],
                               cwd=workspace, capture_output=True, timeout=10)
        if names.returncode:
            return None
        files, budget = UNTRACKED_LIMIT
        for count, name in enumerate(filter(None, os.fsdecode(names.stdout).split("\0"))):
            if count >= files or budget <= 0:
                truncated = True  # changed is then a lower bound
                break
            try:
                lines, read = untracked_lines(Path(workspace) / name)
            except OSError:
                continue
            untracked += lines
            budget -= read
    limit = contract["size_limit"] if contract else None
    changed = added + deleted + untracked
    return dict(added=added, deleted=deleted, untracked=untracked, changed=changed, limit=limit,
                over=limit is not None and changed > limit, truncated=truncated)


def safe_size(*args):
    try:
        return change_size(*args)
    except (OSError, subprocess.SubprocessError):
        return None


def size_text(size, base):
    text = (f"Size  {'at least ' if size['truncated'] else ''}{size['changed']} changed lines (+{size['added']} -{size['deleted']}, "
            f"{size['untracked']} untracked) since {base[:10]}")
    if size["limit"] is not None:
        text += f" · limit {size['limit']}" + (" · over size limit, split by concern" if size["over"] else "")
    return text


def save_brief(directory, text):
    with tempfile.NamedTemporaryFile(mode="w", dir=directory, suffix=".md", delete=False) as out:
        print(text, file=out)
    return out.name


@contextmanager
def workspace_lock(directory, workspace):
    # Exclude task replacement during delivery without blocking other worktrees.
    import fcntl
    directory.mkdir(parents=True, exist_ok=True)
    with (directory / (digest(workspace) + ".lock")).open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise ValueError("A task change or delivery is in progress for this worktree. Check for a running factory command.")
        yield lock.fileno()


def deliver(db, directory, task, head, text, request, mask):
    # The workspace lock spans the send. The DB transaction does not.
    # A crash leaves a durable unconfirmed receipt.
    window, stamp, tool, _review, resend, *flags = request
    if _review == "1" and (hold := review_hold(db, Path(task["workspace"]), task["branch"])):
        raise ValueError(hold + ". No review sent.")
    fingerprint = digest(text)
    if resend != "1":
        last = last_delivery(db, task["id"])
        if last and last["state"] == "unconfirmed":
            raise ValueError("Previous delivery unconfirmed. Inspect the agent before using --resend.")
        if db.execute("SELECT 1 FROM deliveries WHERE task=? AND tool=? AND fingerprint=? AND state='delivered'",
                      (task["id"], tool, fingerprint)).fetchone():
            print("Already delivered. No new message sent. Use --resend for an intentional repeat.")
            return
    path = save_brief(directory, text)
    pending = db.execute("INSERT INTO deliveries(task,tool,fingerprint,state,started) VALUES(?,?,?,'unconfirmed',?)",
                         (task["id"], tool, fingerprint, int(time.time()))).lastrowid
    db.commit()
    code = subprocess.call([*CLI, "__factory_start", window, stamp, task["branch"], head,
                            task["workspace"], "--brief", path, "--cmd", tool, "--", *flags], umask=mask)
    if code == 0:
        db.execute("UPDATE deliveries SET state='delivered' WHERE id=?", (pending,))
    elif code == 76:  # launcher refused before attempting any keystrokes
        db.execute("DELETE FROM deliveries WHERE id=?", (pending,))
        Path(path).unlink(missing_ok=True)
        return 1
    return code


# Board snapshots only consult open, stamped grids. Do not import transcripts
# or create task databases while browsing another project.
def state_base():
    state = Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state")
    return state / "dev-session-manager/factory"


def state_directory(common):
    return state_base() / digest(str(common))


def queued(db):
    if not db.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='queue'").fetchone():
        return []
    return [dict(r) for r in db.execute("SELECT id,goal FROM queue ORDER BY id")]


def queue_goals(db, args):
    if args.drop is not None:
        if args.goals or args.stdin:
            raise ValueError("Use --drop separately.")
        if not db.execute("DELETE FROM queue WHERE id=?", (args.drop,)).rowcount:
            raise ValueError("No such queued goal.")
    if args.stdin or args.goals:
        goals = args.goals + (sys.stdin.read().splitlines() if args.stdin else [])
        db.executemany("INSERT OR IGNORE INTO queue(goal) VALUES(?)", [(g.strip(),) for g in goals if g.strip()])
    items = queued(db)
    if args.json:
        print(json.dumps(items))
    else:
        print("\n".join(safe_line(f"{r['id']}  {r['goal']}") for r in items) or "Queue empty.")


def revision(root):
    """Fingerprint the commit, index, unstaged edits and nonignored new files."""
    head = git("rev-parse", "HEAD", cwd=root)
    h = hashlib.sha256(head.encode())
    h.update(os.fsencode(git("ls-files", "--stage", "-z", cwd=root)))
    paths = git("ls-files", "--modified", "--others", "--exclude-standard", "-z", cwd=root)
    for name in sorted(set(paths.split("\0")) - {""}):
        path = root / name
        item = hashlib.sha256()
        if path.is_symlink():
            item.update(b"link:" + os.fsencode(os.readlink(path)))
        elif path.is_file():
            item.update(str(path.stat().st_mode).encode())
            with path.open("rb") as f:
                for block in iter(lambda: f.read(131072), b""):
                    item.update(block)
        elif path.exists():
            raise ValueError("Inspect nested repositories or special files before automation.")
        h.update(os.fsencode(name) + b"\0" + item.digest())
    return h.hexdigest()


def recipe(settings):
    auto = settings["automation"]
    adapters = [auto["build"], auto["review"]] if auto else None
    inputs = [adapters, list(settings["checks"].items()), settings["workflow"], settings["requires"], settings["mode"]]
    # Profiles from before the contract keep their saved steps current.
    if settings.get("contract"):
        inputs.append(settings["contract"])
    return digest(json.dumps(inputs))


def last_step(db, task):
    if not db.execute("SELECT 1 FROM sqlite_master WHERE name='execution'").fetchone():
        return None
    row = db.execute("SELECT * FROM execution WHERE task=? ORDER BY id DESC LIMIT 1", (task,)).fetchone()
    return dict(row) if row else None


def checks_current(db, event, settings):
    # A manual rerun can supersede a successful check between scheduler invocations.
    if event["step"] == "build":
        return True
    for name in settings["checks"]:
        if event["step"] == "check " + name:
            break
        row = db.execute("SELECT exit FROM checks WHERE task=? AND name=? ORDER BY id DESC LIMIT 1",
                         (event["task"], name)).fetchone()
        if not row or row[0] != 0:
            return False
    return True


def execution_status(db, task, settings):
    event = last_step(db, task["id"])
    if not event:
        return None
    root = Path(task["workspace"])
    if event["state"] == "running":
        # An abruptly killed process leaves an ambiguous attempt. Never replay it.
        import fcntl
        lock = Path(db.execute("PRAGMA database_list").fetchone()[2]).parent / (digest(str(root)) + ".lock")
        if lock.exists():
            with lock.open() as f:
                try:
                    fcntl.flock(f, fcntl.LOCK_SH | fcntl.LOCK_NB)
                except BlockingIOError:
                    return event
        event["state"] = "interrupted"
    elif event["state"] in ("ready", "approved") and (
            event["recipe"] != recipe(settings) or event["revision"] != revision(root)
            or not checks_current(db, event, settings)):
        event.update(state="stale", detail="Inputs changed since the saved step.")
    return event


def checkpoint(db, task, step, state, rev, signature, runner="", detail=""):
    db.execute("""INSERT INTO execution(task,step,state,detail,revision,recipe,runner,recorded)
                  VALUES(?,?,?,?,?,?,?,?)""",
               (task["id"], step, state, detail, rev, signature, runner, int(time.time())))


def require_local_build(args, root, common):
    top, shared, local, branch = git("rev-parse", "--path-format=absolute", "--show-toplevel",
                                     "--git-common-dir", "--git-dir", "--abbrev-ref", "HEAD", cwd=root).splitlines()
    if root.resolve() != root or Path(top).resolve() != root or Path(shared).resolve() != common:
        raise ValueError(f"{root} is not a worktree root in this clone.")
    linked = Path(local).resolve() != common
    settings, guidance, missing = project(args, root, common, linked)
    if settings["mode"] != "build" or not standalone_workflow(settings):
        raise ValueError("Local automation disabled for managed workflows and learning or review modes.")
    if not settings["automation"]:
        raise ValueError("Configure automation and named checks in dev factory profile first.")
    if missing or (not linked and (settings["linked_only"] or (args.action == "run" and args.lane))):
        raise ValueError("Use a provisioned linked worktree. Missing: " + ", ".join(missing))
    if branch == "HEAD":
        raise ValueError("Automation needs a named branch.")
    return settings, guidance, branch


def popup_workspaces():
    # Match live AI popups to stamped paths without capturing any pane text.
    import shutil
    if not shutil.which("tmux"):
        return set()
    result = subprocess.run(["tmux", "list-windows", "-a", "-F",
                             "#{@dev_popup_kind}|#{@dev_ws_id}|#{@dev_workspace}"],
                            capture_output=True, timeout=5)
    if result.returncode:
        if os.environ.get("TMUX"):
            raise ValueError("Cannot confirm which tmux agents are open.")
        return set()
    rows = [line.split("|", 2) for line in os.fsdecode(result.stdout).splitlines()]
    ids = {stamp for kind, stamp, _ in rows if stamp and kind == "ai"}
    return {Path(os.fsdecode(bytes.fromhex(path[4:])) if path.startswith("hex:") else path).resolve()
            for _, stamp, path in rows if path and stamp in ids}


def external_registry(grid):
    # Read only path= from bounded regular files. Never source shell assignments
    # or run Git in a directory supplied only by a registry entry.
    registry = grid / "external-worktrees"
    if grid.is_symlink() or registry.is_symlink():
        raise ValueError("Cannot verify a symlinked Agent Grid registry.")
    entries = {}
    for file in sorted(registry.glob("*.env")):
        if not re.fullmatch(r"[1-9][0-9]*", file.stem):
            continue
        path = None
        try:
            if not file.is_symlink() and file.is_file() and file.stat().st_size <= 16384:
                with file.open("rb") as stream:
                    data = stream.read(16385)
                paths = [os.fsdecode(line[5:]) for line in data.splitlines() if line.startswith(b"path=")]
                if len(data) <= 16384 and len(paths) == 1 and os.path.isabs(paths[0]) and "\0" not in paths[0]:
                    path = os.path.normpath(paths[0])
        except OSError:
            pass
        entries.setdefault(path, []).append(file.stem)
    return entries


def inspect_lane(row, common, popups):
    path = Path(row["path"])
    holds = row["holds"]
    if popups is None:
        holds.append("popup status unknown")
    elif path in popups:
        holds.append("agent popup")
    if not path.is_dir() or path.is_symlink():
        holds.append("unavailable")
        return
    try:
        def read(*args):
            return subprocess.run(["git", "--no-optional-locks", "-c", "core.fsmonitor=false", *args],
                                  cwd=path, check=True, capture_output=True, timeout=5).stdout
        if (path / os.fsdecode(read("rev-parse", "--git-common-dir")).rstrip("\n")).resolve() != common:
            raise ValueError()
        if not (path / ".git").exists():
            raise ValueError()
        status = read("status", "--porcelain=v2", "--branch", "--untracked-files=normal").splitlines()
        fields = {key: value for key, value in (line[2:].split(b" ", 1) for line in status if line.startswith(b"# "))}
        if fields[b"branch.oid"].decode() != row["head"] or os.fsdecode(fields[b"branch.head"]) != (row["branch"] or "(detached)"):
            raise ValueError()
        row["dirty"] = any(not line.startswith(b"# ") for line in status)
        if row["dirty"]:
            holds.append("dirty")
        if not row["branch"]:
            holds.append("detached")
        elif b"branch.upstream" not in fields:
            holds.append("no upstream")
        elif b"branch.ab" not in fields:
            holds.append("upstream unknown")
        else:
            ahead, behind = map(int, fields[b"branch.ab"].split())
            row.update(upstream=os.fsdecode(fields[b"branch.upstream"]), ahead=ahead, behind=-behind)
            if ahead:
                holds.append("ahead")
            if behind:
                holds.append("behind")
    except (KeyError, OSError, ValueError, subprocess.SubprocessError):
        holds.append("unavailable")


def lane_inventory(root, common):
    if any(os.environ.get(k) for k in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_COMMON_DIR")):
        raise ValueError("Unset Git worktree overrides before inspecting lanes.")
    owner = capabilities(root, common)["owner"]
    grid = common.parent / ".agent-grid"
    registry = external_registry(grid) if owner == "agent-grid" else {}
    try:
        popups = popup_workspaces()
    except (OSError, ValueError, subprocess.SubprocessError):
        popups = None
    rows = []
    for record in git("worktree", "list", "--porcelain", "-z").split("\0\0"):
        if not record:
            continue
        fields = {k: v for k, _, v in (line.partition(" ") for line in record.split("\0"))}
        path = fields["worktree"]
        branch = fields.get("branch", "").removeprefix("refs/heads/") or None
        holds = []
        kind, identity = ("primary", "primary") if not rows else ("linked", "linked:" + digest(path)[:12])
        ids = registry.pop(path, [])
        if owner == "agent-grid" and Path(path).parent == grid / "worktrees":
            name = Path(path).name
            if re.fullmatch(r"agent-grid-[1-9][0-9]*", name):
                kind, identity = "slot", "slot:" + name.split("-")[-1]
                if any((grid / "locks" / (prefix + name + ".lock.json")).exists()
                       for prefix in ("", "provisioning-")):
                    holds.append("controller lock")
        if ids:
            if kind != "linked" or len(ids) != 1:
                holds.append("ambiguous registry")
            else:
                kind, identity = "external", "external:" + ids[0]
        if "locked" in fields:
            holds.append("git lock")
        row = dict(id=identity, kind=kind, path=path, branch=branch, head=fields.get("HEAD"),
                   dirty=None, owner=owner, holds=holds)
        inspect_lane(row, common, popups)
        rows.append(row)
    for path, ids in registry.items():
        for index in ids:
            rows.append(dict(id="external:" + index, kind="external", owner=owner, path=path,
                             branch=None, head=None, dirty=None,
                             holds=["stale registry" if path else "invalid registry"]))
    return rows


def show_lanes(args, root, common):
    rows = lane_inventory(root, common)
    with closing(database(state_directory(common), read_only=True)) as db:
        managed_tables = {r[0] for r in db.execute("SELECT name FROM sqlite_master WHERE type='table'")}
        for row in rows:
            if row["kind"] == "external" and "managed_parked" in managed_tables:
                if db.execute("SELECT 1 FROM adapter_requests WHERE workspace=? AND state='unconfirmed'",
                              (row["path"],)).fetchone():
                    row["reuse"] = "unconfirmed"
                elif db.execute("SELECT 1 FROM managed_parked WHERE workspace=? AND lane=? AND head=?",
                                (row["path"], row["id"], row["head"])).fetchone():
                    row["reuse"] = "changed" if row["branch"] else "parked"
                continue
            claim = reuse_claim(db, row["path"])
            if not claim:
                continue
            if claim["pending"]:
                row["reuse"] = "pending"
            elif "parked" in claim.keys() and claim["parked"]:
                exact = not row["branch"] and claim["parked"] == row["head"]
                row["reuse"] = "parked" if exact else "changed"
            else:
                row["task"] = claim["task"]
                task = db.execute("SELECT branch FROM tasks WHERE id=?", (claim["task"],)).fetchone()
                row["reuse"] = "active" if task and task["branch"] == row["branch"] else "changed"
                parent = stack_parent(db, claim["task"])
                if parent:
                    row["parent"] = parent["branch"]
    if args.json:
        print(json.dumps(rows))
        return
    print("Local worktrees · confirm ownership and running jobs before reuse")
    for row in rows:
        state = ", ".join(row["holds"]) or "clean · verify idle"
        label = row["branch"] or ("detached" if row["head"] else "unknown")
        if "reuse" in row:
            label += " · " + row["reuse"]
            if "task" in row:
                label += f" #{row['task']}"
            if "parent" in row:
                label += " on " + row["parent"]
        print(safe_line(f"{row['id']}  {label}  {(row['head'] or '')[:10]}  ·  {state}"))
        print(safe_line(f"  {row['path'] or 'unknown path'}  ·  {row['owner']}"))


def next_step(args, db, task, event, rev, settings):
    first = "check " + next(iter(settings["checks"]))
    if args.action == "run":
        if event:
            raise ValueError("Already scheduled. Inspect status and use resume.")
        return "build"
    if not event:
        raise ValueError("No saved execution to resume.")
    step, state = event["step"], event["state"]
    valid = checks_current(db, event, settings)
    if args.recheck:
        if step == "build" and state not in ("running", "failed"):
            raise ValueError("No build attempt yet. Use resume.")
        if snapshot(task["workspace"]) == (task["base"], False):
            raise ValueError("No edits to verify. Inspect the workspace before retrying.")
        if rev == event["revision"] and (state == "changes" or (
                state == "approved" and valid and recipe(settings) == event["recipe"])):
            raise ValueError("Nothing changed since the last verdict.")
        return first
    if state == "changes":
        raise ValueError("Address the review findings, then resume --recheck.")
    if state in ("failed", "running") and not args.retry:
        raise ValueError(f"Inspect the failed or interrupted {step} before resume --retry.")
    if not valid or rev != event["revision"] or recipe(settings) != event["recipe"]:
        if step != "build":
            raise ValueError("Stale inputs. Inspect edits and resume --recheck.")
        if not args.retry or state == "ready":
            raise ValueError("Build inputs changed. Inspect the checkout first.")
    return None if state == "approved" else step


def require_executables(lane, settings, step, through):
    import shutil
    auto = settings["automation"]
    plan = [("build", auto["build"])]
    plan.extend(("check " + name, argv) for name, argv in settings["checks"].items())
    plan.append(("review", auto["review"]))
    path = os.pathsep.join(str(lane / item) for item in os.get_exec_path())
    active = False
    for label, argv in plan:
        active = active or step == label
        if active:
            command = str(lane / argv[0]) if "/" in argv[0] else argv[0]
            if not shutil.which(command, path=path):
                raise ValueError(f"Missing executable for {label}: {argv[0]}")
        if (through == "build" and label == "build") or (through == "checks" and label == plan[-2][0]):
            break


def lane_processes(root, *, approved=(), register=None):
    # A second shell, server or worker is enough to veto the switch. Never read
    # command arguments or pane contents. Exclude this foreground command's ancestry.
    processes = subprocess.run(["ps", "-axo", "pid=,ppid="], capture_output=True, check=True, timeout=5)
    parents = dict(line.split() for line in processes.stdout.splitlines())
    pid = str(os.getpid()).encode()
    ancestors = set()
    while pid and pid not in ancestors:
        ancestors.add(pid)
        pid = parents.get(pid)
    if sys.platform == "darwin":
        result = subprocess.run(["lsof", "-nP", "-a", "-u", str(os.getuid()), "-d", "cwd", "-F0pn"],
                                cwd="/", capture_output=True, check=True, timeout=10)
        for field in result.stdout.split(b"\0"):
            field = field.lstrip(b"\n")
            if field.startswith(b"p"):
                pid = field[1:]
            elif field.startswith(b"n/") and pid not in ancestors and Path(os.fsdecode(field[1:])).is_relative_to(root):
                yield pid
    elif sys.platform.startswith("linux") and Path("/proc/self/cwd").exists():
        for pid in parents.keys() - ancestors:
            cwd = Path("/proc") / pid.decode() / "cwd"
            try:
                if cwd.parent.stat().st_uid != os.getuid():
                    continue
                try:
                    if cwd.lstat().st_uid != os.getuid():
                        continue
                    current = Path(os.readlink(cwd))
                except PermissionError:
                    # A protected user service can deny readlink even on a
                    # user-owned link. Pin only those present at enrollment.
                    # Field 22 is start time in ticks. A comm can contain ')'.
                    fields = (cwd.parent / "stat").read_bytes().rsplit(b")", 1)[-1].split()
                    if len(fields) < 20 or not fields[19].isdigit():
                        raise ValueError("Cannot verify a protected process.")
                    boot = Path("/proc/sys/kernel/random/boot_id").read_bytes()
                    key = hashlib.sha256(boot + pid + b":" + fields[19]).hexdigest()
                    if register is not None:
                        register.add(key)
                    elif key not in approved:
                        raise ValueError("New protected process. Verify lane ownership before renewing approval.")
                    continue
                if current.is_relative_to(root):
                    yield pid
            except (FileNotFoundError, ProcessLookupError):
                continue
    else:
        raise ValueError("Cannot verify local jobs on this platform.")


def reuse_identity(root, common):
    admin = Path(git("rev-parse", "--absolute-git-dir", cwd=root)).resolve()
    if common.name != ".git" or admin.parent != common / "worktrees" or not (root / ".git").is_file():
        raise ValueError("Reuse requires a dedicated linked worktree, never the primary checkout.")
    repo = github_origin(root)
    if not repo:
        remotes = git("remote", cwd=root).splitlines()
        if remotes and "origin" not in remotes:
            raise ValueError("Configure origin before approving a remote lane.")
        url = git("remote", "get-url", "origin", cwd=root) if remotes else None
        if url and re.search(r"(?:^|[/@])github[.]com[.:/]", url, re.I):
            raise ValueError("Use a recognized GitHub origin URL. Git-only approval cannot bypass PR evidence.")
        repo = "git:" + digest(url) if url else "local"
    profile = profile_path(common)
    identity = [repo, str(admin), profile.read_text() if profile.exists() else None]
    for path in (admin, root):
        info = path.stat()
        identity.extend([info.st_dev, info.st_ino])
    return repo, digest(json.dumps(identity))


def handoff_holds(root, row, *, parked=False):
    # A merged topic's remote ref may have been deleted. Exact head and merge
    # proof are required separately even if the local upstream looks current.
    holds = [h for h in row["holds"] if h not in ("no upstream", "upstream unknown")]
    if parked and "detached" in holds:
        holds.remove("detached")  # caller has pinned and verified the parked SHA
    admin = Path(git("rev-parse", "--absolute-git-dir", cwd=root))
    if any((admin / name).exists() for name in ("index.lock", "HEAD.lock", "MERGE_HEAD", "CHERRY_PICK_HEAD",
            "REVERT_HEAD", "BISECT_START", "rebase-apply", "rebase-merge", "sequencer")):
        holds.append("Git operation or lock")
    # Both assume-unchanged and skip-worktree can hide edits from git status.
    if any(entry[:1].islower() or entry.startswith("S ") for entry in
           git("ls-files", "-v", "-z", cwd=root).split("\0")):
        holds.append("hidden index entries")
    return holds


def check_lane(root, common, branch, head, *, idle=True, approved=(), register=None):
    row = next((r for r in lane_inventory(root, common) if r["path"] == str(root)), None)
    if not row or row["kind"] != "linked" or row["owner"] != "local" or (row["branch"], row["head"]) != (branch, head):
        raise ValueError("Lane ownership, branch or HEAD changed.")
    holds = handoff_holds(root, row, parked=branch is None)
    if holds:
        raise ValueError("Reuse held: " + ", ".join(holds))
    if idle and next(lane_processes(root, approved=approved, register=register), None):
        raise ValueError("Another local process is using this worktree. Stop it before reuse.")


def reuse_task(db, root, branch, base, *, latest=False):
    sql = "SELECT * FROM tasks WHERE workspace=?" + ("" if latest else " AND branch=?")
    params = (str(root),) if latest else (str(root), branch)
    task = db.execute(sql + " ORDER BY id DESC LIMIT 1", params).fetchone()
    if not task or task["branch"] != branch or task["mode"] != "build" or branch == base:
        raise ValueError("Expected the latest build task on its assigned topic branch.")
    return task["id"]


def reuse_claim(db, root):
    if db.execute("SELECT 1 FROM sqlite_master WHERE name='reuse_lanes'").fetchone():
        return db.execute("SELECT * FROM reuse_lanes WHERE workspace=? AND identity<>''", (str(root),)).fetchone()


class AwaitingEvidence(ValueError):
    """Only local queue or closeout changes can wake a waiting handoff."""


def completed_task(db, task):
    if (event := last_step(db, task)) and event["state"] != "approved":
        raise AwaitingEvidence("Finish the current scheduled task and its review first.")
    if (delivery := last_delivery(db, task)) and delivery["state"] == "unconfirmed":
        raise AwaitingEvidence("Unconfirmed delivery. Inspect the current agent first.")


def closeout(db, repo, branch, head, task, base):
    completed_task(db, task)
    pulls = [p for p in tracked(db, repo, branch=branch) if p["local_branch"]]
    matches = [p for p in pulls if p["head"] == head and p["state"] == "merged" and p["base"] == base]
    if len(matches) != 1 or any(p["state"] == "open" for p in pulls):
        raise AwaitingEvidence(f"Need one confirmed merge to {base} for this exact HEAD and no open PR. Check dev factory follow.")
    item, = matches
    if item["holds"]:
        raise AwaitingEvidence("Closeout held: " + ", ".join(item["holds"]))
    evidence = item["evidence"]
    if not 0 <= int(time.time()) - evidence["observed_at"] <= FOLLOW_TTL:
        raise AwaitingEvidence("Closeout is stale. Import a fresh owner snapshot.")
    if item["review"] != "approved" or evidence["review"]["gate"] != "passed" or not evidence.get("ci"):
        raise AwaitingEvidence("Missing approved review, gate or CI evidence.")
    if db.execute("SELECT 1 FROM turnovers WHERE repo=? AND pr=?", (repo, item["pr"])).fetchone():
        raise ValueError("This PR already handed off its lane.")
    return item


def next_branch(goal):
    # Preserve an explicit project ticket. Never invent a tracker number.
    words = re.findall(r"[A-Za-z0-9]+", goal["goal"])
    ticket = re.match(r"[A-Z][A-Z0-9]*-[1-9][0-9]*\b", goal["goal"])
    prefix = ticket[0] if ticket else "dsm/task-" + str(goal["id"])
    slug = "-".join(words[2:] if ticket else words).lower()[:60].strip("-")
    return prefix + ("-" + slug if slug else "")


def stack_parent(db, task):
    if not db.execute("SELECT 1 FROM sqlite_master WHERE name='lane_links'").fetchone():
        return None
    return db.execute("""SELECT t.branch,l.head,l.pr,l.parent FROM lane_links l JOIN tasks t ON t.id=l.parent
                         WHERE l.child=?""", (task,)).fetchone()


def stack_members(db, task, root):
    # Walk both ways so switching to a parent cannot hide unfinished children.
    rows = db.execute("""WITH RECURSIVE family(id) AS (
        SELECT ? UNION SELECT CASE WHEN l.parent=f.id THEN l.child ELSE l.parent END
        FROM family f JOIN lane_links l ON l.parent=f.id OR l.child=f.id)
        SELECT id,branch FROM tasks JOIN family USING(id) WHERE workspace=? ORDER BY id""", (task, str(root)))
    return {row["id"]: row["branch"] for row in rows}


def check_stack(db, task, root):
    seen = set()
    while parent := stack_parent(db, task):
        if task in seen or git("rev-parse", "--verify", "refs/heads/" + parent["branch"], cwd=root) != parent["head"]:
            raise ValueError("Stack parent changed. Reconcile the child before continuing.")
        if parent["pr"]:
            pulls = tracked(db, github_origin(root), parent["pr"])
            if (not pulls or pulls[0]["head"] != parent["head"] or pulls[0]["branch"] != parent["branch"]
                    or pulls[0]["state"] not in ("open", "merged") or not pulls[0]["local_branch"]):
                raise ValueError("Stack parent changed. Inspect dev factory follow before continuing.")
        seen.add(task)
        task = parent["parent"]


def github_lane(repo):
    return repo != "local" and not repo.startswith("git:")


def reuse_plan(db, root, common, args, base):
    claim = reuse_claim(db, root)
    if not claim:
        raise ValueError("Dedicated lane approval required. Inspect ownership before reuse --enable.")
    if claim["pending"]:
        raise ValueError("Interrupted handoff. Inspect the branch and queued goal before reuse --disable. " + claim["pending"])
    repo, identity = reuse_identity(root, common)
    parked = claim["parked"] if "parked" in claim.keys() else None
    branch, head = branch_name(root), git("rev-parse", "HEAD", cwd=root)
    op = args.operation or "reset"
    task = claim["task"]
    if identity != claim["identity"]:
        raise ValueError("Lane, task or profile changed. Review before renewing approval.")
    if parked:
        if branch != "HEAD@" + parked or head != parked or op != "reset":
            raise ValueError("Expected a parked lane at its recorded commit. Only reset can take a new goal.")
        branch = None
        members = {}
    else:
        if task != reuse_task(db, root, branch, base):
            raise ValueError("Lane task changed. Review before renewing approval.")
        members = stack_members(db, task, root) if "parked" in claim.keys() else {task: branch}
    plan = dict(repo=repo, identity=identity, task=task, branch=branch, head=head, op=op,
                base_ref=base, name=None, goal=None, target=None, sources=[], parked=parked,
                protected=json.loads(claim["protected"]) if "protected" in claim.keys() else [])
    if op == "resume":
        target = next((i for i in members if str(i) == args.resume), None)
        if not target or target == task:
            raise ValueError("Choose a different task in this stack. Use dev factory resume on the current task.")
        check_stack(db, target, root)
        plan.update(name=members[target], target=target)
    if op == "stack":
        check_stack(db, task, root)
        completed_task(db, task)
    for member, ref in members.items():
        if (op == "stack" and member != task) or (op == "resume" and member not in (task, plan["target"])):
            continue
        if member != task:
            if member != reuse_task(db, root, ref, base):
                raise ValueError("A task in this stack was replaced. Inspect its history.")
            if git("for-each-ref", "--format=%(worktreepath)", "refs/heads/" + ref, cwd=root):
                raise ValueError("A stack branch is checked out in another worktree.")
        tip = git("rev-parse", "--verify", "refs/heads/" + ref, cwd=root)
        item = None
        if op == "resume":
            event, delivery = last_step(db, member), last_delivery(db, member)
            if (event and event["state"] == "running") or (delivery and delivery["state"] == "unconfirmed"):
                raise ValueError("Inspect the interrupted job or unconfirmed delivery before switching.")
        elif op == "stack" and github_lane(repo):
            pulls = [p for p in tracked(db, repo, branch=ref) if p["local_branch"] and p["state"] == "open"]
            if len(pulls) != 1 or pulls[0]["head"] != tip or pulls[0]["freshness"] != "current":
                raise ValueError("Stack needs one current open parent PR at this exact HEAD. Refresh dev factory follow.")
            item = pulls[0]
        elif op != "stack":
            if github_lane(repo):
                item = closeout(db, repo, ref, tip, member, base)
            else:
                completed_task(db, member)
                if (args.next or args.watch) and db.execute(
                        "SELECT 1 FROM tasks WHERE id=? AND base=?", (member, tip)).fetchone():
                    raise ValueError("Git-only task unchanged since assignment. Check completion before manual --reset.")
        plan["sources"].append(dict(task=member, branch=ref, head=tip, item=item))
    if op in ("stack", "reset"):
        goals = queued(db)
        if not goals:
            raise AwaitingEvidence("Queue empty. Add an independent goal with dev factory queue.")
        goal = goals[0] if op == "reset" else next((g for g in goals if str(g["id"]) == args.stack), None)
        if not goal:
            raise ValueError("Choose a queued goal ID from dev factory queue.")
        if db.execute("SELECT 1 FROM reuse_lanes WHERE goal=?", (goal["id"],)).fetchone():
            raise ValueError("This goal is reserved by an interrupted handoff. Inspect its lane.")
        name = next_branch(goal)
        if name == base or db.execute("SELECT 1 FROM tasks WHERE branch=?", (name,)).fetchone():
            raise ValueError("A previous task used this destination. Choose a new queued goal.")
        if git("for-each-ref", "--format=%(refname)", "refs/heads/" + name, "refs/remotes/origin/" + name, cwd=root):
            raise ValueError("Destination branch already exists. Inspect the queued goal.")
        plan.update(name=name, goal=goal)
    return plan


def verify_pull(repo, item, stacking):
    from urllib.parse import quote
    try:
        live = github_observation(repo, item["pr"], verify_ci=not stacking)
    except (OSError, ValueError, TypeError, KeyError, AttributeError, RecursionError, subprocess.SubprocessError):
        raise ValueError("Cannot verify the live PR. Refresh with dev factory follow before reuse.") from None
    if any(live[key] != item[key] for key in ("state", "branch", "head", "base", "merge", "merged_at", "local_branch")):
        raise ValueError("PR changed. Refresh before reusing the lane.")
    if stacking:
        if item["evidence"] and item["evidence"].get("handoff") and item["evidence"]["handoff"]["parent"]:
            if ci_result(live, item["evidence"]) != "passed":
                raise ValueError("Parent CI changed. Keep the current task until verification.")
        return
    if ci_result(live, item["evidence"]) != "passed":
        raise ValueError("Live CI does not match the approved checks.")
    ref = repo.split("/")[0] + ":" + quote(item["branch"], safe="")
    if github_read(f"repos/{repo}/pulls?state=open&head={ref}") != []:
        raise ValueError("Another PR may still need this branch.")


def verify_remote(plan, root, fds):
    op, name, repo = plan["op"], plan["name"], plan["repo"]
    for source in plan["sources"]:
        if source["item"]:
            verify_pull(repo, source["item"], op == "stack")

    def remote(*argv):
        result = subprocess.run(["git", *argv], cwd=root, stdin=subprocess.DEVNULL, capture_output=True,
                                env=dict(os.environ, GIT_TERMINAL_PROMPT="0"), timeout=90, pass_fds=fds)
        if result.returncode:
            raise ValueError("Cannot verify the remote base. Inspect origin and retry.")
        return os.fsdecode(result.stdout)

    base_ref = plan["base_ref"]
    if repo != "local":
        names = {s["branch"] for s in plan["sources"]} | {base_ref}
        if name:
            names.add(name)
        refs = dict(line.split("\t")[::-1] for line in remote(
            "ls-remote", "--heads", "origin", *("refs/heads/" + n for n in names)).splitlines())
        if plan["goal"] and "refs/heads/" + name in refs:
            raise ValueError("Remote destination already exists.")
        for source in plan["sources"]:
            remote_head = refs.get("refs/heads/" + source["branch"])
            if remote_head != source["head"] and (remote_head or op in ("stack", "resume")):
                raise ValueError("Remote topic missing or changed. Push or reconcile before switching.")
    if op == "resume":
        return next(s["head"] for s in plan["sources"] if s["task"] == plan["target"])
    if op == "stack":
        return plan["head"]
    branch_ref = "refs/heads/" + base_ref
    if repo == "local":
        base = git("rev-parse", "--verify", branch_ref, cwd=root)
    else:
        tracking = "refs/remotes/origin/" + base_ref
        remote("fetch", "--no-tags", "--no-prune", "--no-recurse-submodules", "--no-write-fetch-head",
               "origin", branch_ref + ":" + tracking)
        base = git("rev-parse", tracking, cwd=root)
        if base != refs.get(branch_ref):
            raise ValueError("Remote base changed during fetch. Retry after inspection.")
    if plan["parked"] and subprocess.run(["git", "merge-base", "--is-ancestor", plan["parked"], base],
                                         cwd=root, capture_output=True).returncode:
        raise ValueError("Configured base no longer contains the parked commit. Inspect its history.")
    for source in plan["sources"]:
        commit = source["item"]["merge"] if source["item"] else source["head"]
        if subprocess.run(["git", "merge-base", "--is-ancestor", commit, base], cwd=root, capture_output=True).returncode:
            raise ValueError("Cannot prove the previous work merged into the selected base.")
    return base


def prepare_reuse(args, db, root, common, plan, fds, mask):
    settings, _, missing = project(args, root, common, True)
    if not standalone_workflow(settings) or settings["mode"] != "build" or missing:
        raise ValueError("Check workflow ownership, mode and required files.")
    op, goal, name = plan["op"], plan["goal"], plan["name"]
    if reuse_plan(db, root, common, args, settings["reuse_base"]) != plan:
        raise ValueError("Handoff changed. Preview again.")
    check_lane(root, common, plan["branch"], plan["head"], approved=plan["protected"])
    base = verify_remote(plan, root, fds)
    incoming = set(git("ls-tree", "-r", "--name-only", "-z", base, "--",
                       "bin/agent-grid", ".agents/skills", ".claude", "docs/rules", cwd=root).split("\0"))
    if not standalone_workflow(capabilities(root, common, incoming=incoming)):
        raise ValueError("A managed workflow or learning mode owns the new base. No switch made.")
    check_lane(root, common, plan["branch"], plan["head"], approved=plan["protected"])
    queued_id = goal["id"] if goal else None
    pending = json.dumps(dict(operation=op, previous=plan["branch"], head=plan["head"], target=name,
                              base=base, goal=queued_id))
    with db:
        db.execute("BEGIN IMMEDIATE")
        if reuse_plan(db, root, common, args, settings["reuse_base"]) != plan:
            raise ValueError("Handoff changed during verification.")
        db.execute("UPDATE reuse_lanes SET goal=?,pending=? WHERE workspace=?", (queued_id, pending, str(root)))
    # The reservation above survives checkout, preparation and process failure.
    if op == "park":
        switch = ["--detach", base]
    elif op == "resume":
        switch = ["--no-guess", name, "--"]
    else:
        switch = ["--no-track", "-b", name, base]
    result = subprocess.run(["git", "checkout", "--no-overwrite-ignore", "--no-recurse-submodules", *switch],
                            cwd=root, stdin=subprocess.DEVNULL, capture_output=True, pass_fds=fds, umask=mask)
    if result.returncode:
        raise ValueError("Branch switch failed. Inspect dev factory reuse before recovery.")
    check_lane(root, common, name, base, idle=False)
    if not standalone_workflow(capabilities(root, common)) or reuse_identity(root, common)[1] != plan["identity"]:
        raise ValueError("Workflow or profile changed on the new base. Inspect before continuing.")
    if op == "reset" and settings["reuse_prepare"]:
        result = subprocess.run(settings["reuse_prepare"], cwd=root, stdin=subprocess.DEVNULL, pass_fds=fds, umask=mask)
        if result.returncode:
            raise ValueError("Lane preparation failed. Inspect dev factory reuse before recovery.")
    check_lane(root, common, name, base, approved=plan["protected"])
    current, _, missing = project(args, root, common, True)
    if not standalone_workflow(current) or missing:
        raise ValueError("Workflow changed or required files are missing after preparation.")
    return base


def finish_reuse(db, root, common, plan, task):
    op, repo = plan["op"], plan["repo"]
    if (reuse_identity(root, common)[1] != plan["identity"] or snapshot(root) != (plan["base"], False)
            or branch_name(root) != (plan["name"] or "HEAD@" + plan["base"])):
        raise ValueError("Handoff inputs changed. Inspect dev factory reuse.")
    for source in plan["sources"]:
        item, ref, head = source["item"], source["branch"], source["head"]
        if git("rev-parse", "--verify", "refs/heads/" + ref, cwd=root) != head:
            raise ValueError("Source branch changed during handoff.")
        if op == "stack":
            if item and tracked(db, repo, item["pr"]) != [item]:
                raise ValueError("Parent PR changed during handoff.")
            db.execute("INSERT INTO lane_links VALUES(?,?,?,?)",
                       (task, source["task"], head, item["pr"] if item else None))
        elif item:
            if closeout(db, repo, ref, head, source["task"], plan["base_ref"]) != item:
                raise ValueError("Closeout changed during handoff.")
            db.execute("INSERT INTO turnovers VALUES(?,?,?,?,?)",
                       (repo, item["pr"], source["task"], None if op == "park" else task, item["merge"]))
    db.execute("UPDATE reuse_lanes SET goal=NULL,pending=NULL,task=?,parked=? WHERE workspace=?",
               (task, plan["base"] if op == "park" else None, str(root)))


def goal_task(lane, branch, base, goal):
    return dict(workspace=str(lane), branch=branch, goal=goal["goal"], acceptance=goal["goal"],
                base=base, kind="general", mode="build", risk="high")


def assign_goal(db, goal, task, reuse=None, common=None):
    task["id"] = db.execute("""INSERT INTO tasks(workspace,branch,goal,acceptance,mode,risk,base,kind)
        VALUES(:workspace,:branch,:goal,:acceptance,:mode,:risk,:base,:kind)""", task).lastrowid
    if reuse:
        finish_reuse(db, Path(task["workspace"]), common, reuse, task["id"])
    if not db.execute("DELETE FROM queue WHERE id=? AND goal=?", (goal["id"], task["goal"])).rowcount:
        raise ValueError("Queue changed. Preview again.")


# Managed handoffs consume the existing owner's PR snapshots. There is no
# second queue, task, retro or local model dispatch.
ALLOCATOR = "allocator-one/allocator-one"
ALLOCATOR_BRANCH = re.compile(r"(IO-[1-9][0-9]*)/[a-z0-9]+(?:-[a-z0-9]+)*")


def managed_pool(common):
    primary = common.parent
    if common.name != ".git":
        raise ValueError("Managed reuse requires a primary checkout.")
    settings, _, _ = project(argparse.Namespace(action="managed"), primary, common, False)
    if settings["owner"] != "agent-grid":
        raise ValueError("Managed reuse requires Agent Grid. Use factory reuse for a standalone worktree.")
    repo = github_origin(primary)
    if not repo:
        raise ValueError("Cannot identify the controller's GitHub repository.")
    rows = [r for r in lane_inventory(primary, common) if r["kind"] == "external" or "ambiguous registry" in r["holds"]]
    adapter = settings["reuse_adapter"]
    identity = [repo, str(common), adapter]
    holds = []
    if settings["learning_marker"] or settings["mode"] != "build":
        holds.append("learning or non-build mode")
    if not rows or (repo == ALLOCATOR and len(rows) > 3):
        holds.append("check external lane capacity")
    if repo == ALLOCATOR:
        if settings["reuse_base"] != "main":
            holds.append("Allocator One requires main")
        if not settings["harness"] or not settings["rcl"]:
            holds.append("Check Harness and RCL ownership")
    if not adapter:
        holds.append("configure a trusted reuse_adapter")
    else:
        # Bind the actual executable and any absolute hook files to approval.
        for arg in adapter:
            if not Path(arg).is_absolute():
                continue
            path = Path(arg).resolve()
            if (not path.is_file() or path.is_relative_to(primary)
                    or any((parent / ".git").exists() for parent in path.parents)
                    or any(r["path"] and path.is_relative_to(Path(r["path"])) for r in rows)
                    or (arg == adapter[0] and not os.access(path, os.X_OK))):
                holds.append("check trusted adapter paths outside worktrees")
                break
            identity.append([str(path), hashlib.sha256(path.read_bytes()).hexdigest()])
    grid = primary / ".agent-grid"
    for row in sorted(rows, key=lambda r: r["id"]):
        if row["kind"] != "external" or not row["head"] or "unavailable" in row["holds"]:
            holds.append("invalid, ambiguous or stale external registry")
            continue
        lane = Path(row["path"])
        index = row["id"].split(":")[1]
        record = grid / "external-worktrees" / (index + ".env")
        if (lane.resolve() != lane or record.is_symlink() or not record.is_file()
                or record.stat().st_size > 16384):
            raise ValueError("Check external worktree registration.")
        data = record.read_bytes()
        if repo == ALLOCATOR:
            names = [line[9:] for line in data.splitlines() if line.startswith(b"database=")]
            if names != [f"allocator_one_wt_{index}_dev".encode()]:
                holds.append("lane database identity mismatch")
        origin, fingerprint = reuse_identity(lane, common)
        if origin != repo:
            holds.append("lane origin differs from controller")
        identity.append([row["id"], str(lane), fingerprint, hashlib.sha256(data).hexdigest()])
    token = digest(json.dumps(identity, sort_keys=True))[:24] if not holds else None
    return settings, repo, rows, token, holds


def managed_approval(db):
    if db.execute("SELECT 1 FROM sqlite_master WHERE name='managed_approval'").fetchone():
        return db.execute("SELECT * FROM managed_approval").fetchone()


def managed_decision(db, common, settings, repo, row, approval):
    if not row["head"] or row["kind"] != "external" or not row["path"]:
        raise ValueError("Invalid external worktree.")
    root = Path(row["path"])
    if (common.parent / ".agent-grid/external-worktrees.lock").exists():
        raise ValueError("Agent Grid registry locked.")
    if capabilities(root, common)["learning_marker"]:
        raise ValueError("Learning mode.")
    if any(not (root / name).is_file() for name in settings["requires"]):
        raise ValueError("Check required lane files before handoff.")
    if reuse_claim(db, root):
        raise ValueError("Inspect existing standalone approval.")
    if db.execute("SELECT 1 FROM sqlite_master WHERE name='adapter_requests'").fetchone():
        held = db.execute("SELECT request FROM adapter_requests WHERE workspace=? AND state='unconfirmed'",
                          (str(root),)).fetchone()
        if held:
            raise ValueError("Unconfirmed controller request " + held["request"])
    parked = None
    if not row["branch"] and db.execute("SELECT 1 FROM sqlite_master WHERE name='managed_parked'").fetchone():
        parked = db.execute("SELECT * FROM managed_parked WHERE workspace=?", (str(root),)).fetchone()
        if parked and (parked["head"] != row["head"] or parked["lane"] != row["id"]):
            raise ValueError("Parked lane identity changed.")
    if holds := handoff_holds(root, row, parked=bool(parked)):
        raise ValueError(", ".join(holds))
    pulls = (tracked(db, repo, parked["pr"]) if parked else tracked(db, repo, branch=row["branch"]))
    matches = [p for p in pulls if p["local_branch"] and (parked or p["head"] == row["head"])
               and p["state"] in ("open", "merged")]
    if len(matches) != 1 or any(p["state"] == "open" and p not in matches for p in pulls):
        raise ValueError("Need one matching tracked PR at the exact head.")
    item, = matches
    evidence = item["evidence"] or {}
    handoff = evidence.get("handoff")
    if (not handoff or handoff["lane"] != row["id"] or evidence["source"] != "agent-grid"
            or evidence.get("review_owner", "controller") != "controller"):
        raise ValueError("Waiting for Agent Grid handoff.")
    if item["freshness"] != "current" or not 0 <= int(time.time()) - evidence["observed_at"] <= FOLLOW_TTL:
        raise ValueError("Stale or offline owner evidence.")
    if approval and not db.execute("""SELECT 1 FROM pull_history WHERE repo=? AND pr=?
            AND rowid>? AND receipt=?""", (repo, item["pr"], approval["since"], json.dumps(evidence))).fetchone():
        raise ValueError("Waiting for a handoff after approval.")
    if not handoff["idle"] or handoff["dependents"]:
        raise ValueError("Controller reports active jobs or dependent work.")
    target = handoff["target"]
    if repo == ALLOCATOR:
        if (not ALLOCATOR_BRANCH.fullmatch(item["branch"]) or item["ticket"] != item["branch"].split("/")[0]
                or (target and not ALLOCATOR_BRANCH.fullmatch(target))):
            raise ValueError("Allocator One requires a matching IO ticket and IO-123/short-name branch.")
    if item["state"] == "merged":
        if db.execute("SELECT 1 FROM turnovers WHERE repo=? AND pr=?", (repo, item["pr"])).fetchone():
            raise ValueError("This PR already handed off its lane.")
        if item["base"] != settings["reuse_base"] or handoff["parent"] is not None:
            raise ValueError("Check merged PR base and parent.")
        if item["holds"]:
            raise ValueError(", ".join(item["holds"]))
        if (item["review"] != "approved" or evidence["review"]["gate"] != "passed" or not evidence.get("ci")
                or any(set(c["checks"].values()) != {"success"} for c in evidence["ci"])):
            raise ValueError("Missing CI or attested review gate.")
        if parked and not target:
            raise ValueError("Parked. Waiting for an independent assignment.")
        op = "reset" if target else "park"
    else:
        if parked or not target or not evidence.get("ticket") or evidence["ticket"]["state"] != "open":
            raise ValueError("Keep the open PR in its lane.")
        if any(h in item["holds"] for h in ("scope decision", "ticket read-back", "unanswered ticket questions")):
            raise ValueError("Check Harness read-back and scope.")
        if target == item["branch"] and handoff["parent"] is None:
            op = "resume"
        elif handoff["parent"] == item["pr"] and target != item["branch"]:
            if item["ci"] != "passed" or item["review"] in ("changes", "failed") or evidence.get("review", {}).get("gate") == "failed":
                raise ValueError("Parent CI or review needs attention. Keep its branch.")
            op = "stack"
        else:
            raise ValueError("Stacking requires an explicit open parent PR.")
    if op in ("reset", "stack"):
        if repo == ALLOCATOR:
            ticket = target.split("/")[0]
            if ticket == item["ticket"] or git("for-each-ref", "--format=%(worktreepath)",
                                               "refs/heads/" + ticket + "/", cwd=root):
                raise ValueError("This IO ticket is already assigned to a worktree.")
        if (target == settings["reuse_base"] or target == item["branch"]
                or git("for-each-ref", "--format=%(refname)", "refs/heads/" + target,
                       "refs/remotes/origin/" + target, cwd=root)):
            raise ValueError("Destination is reserved or already exists.")
    payload = dict(version=2, repository=repo, lane=row["id"], kind="external", workspace=str(root),
                   operation=op, branch=row["branch"], head=row["head"], pr=item["pr"], target=target,
                   merge=item["merge"], base=settings["reuse_base"])
    # Observation timestamps and retries must never mint another authorization.
    payload["request_id"] = digest(json.dumps(payload, sort_keys=True))
    if approval and db.execute("SELECT 1 FROM adapter_requests WHERE request=?", (payload["request_id"],)).fetchone():
        raise ValueError("Already handled by controller.")
    return payload, item


def managed_send(db, common, payload, item, token, mask):
    directory = state_directory(common)
    root = Path(payload["workspace"])
    with ExitStack() as locks:
        fds = tuple(locks.enter_context(workspace_lock(directory, key))
                    for key in ("managed", str(root), f"github:{payload['repository']}:{item['pr']}"))

        def check():
            settings, repo, rows, current, _ = managed_pool(common)
            approval = managed_approval(db)
            if not approval or current != token or approval["token"] != token:
                raise ValueError("Pool approval changed. Preview again.")
            row = next((r for r in rows if r["path"] == str(root)), None)
            if not row or managed_decision(db, common, settings, repo, row, approval) != (payload, item):
                raise ValueError("Handoff changed. Preview again.")
            if next(lane_processes(root, approved=json.loads(approval["protected"])), None):
                raise ValueError("Another process is using this worktree.")
            return settings["reuse_adapter"]

        check()
        op = payload["operation"]
        plan = dict(op="stack" if op == "resume" else op, name=payload["target"],
                    repo=payload["repository"], base_ref=payload["base"], head=payload["head"],
                    parked=payload["head"] if not payload["branch"] else None, goal=op in ("stack", "reset"),
                    sources=[dict(item=item, branch=item["branch"], head=item["head"])])
        base = verify_remote(plan, root, fds)
        with db:
            db.execute("BEGIN IMMEDIATE")
            adapter = check()
            db.execute("INSERT INTO adapter_requests VALUES(?,?,'unconfirmed')",
                       (payload["request_id"], str(root)))
        request = dict(payload, start=base, expires=item["evidence"]["observed_at"] + FOLLOW_TTL)
        result = controller_exchange(adapter, common, request, fds, mask)
        expected = payload["target"] or "HEAD@" + base
        if (result.get("head") != base or result.get("branch") != payload["target"]
                or branch_name(root) != expected or snapshot(root) != (base, False)):
            raise ValueError("Unconfirmed controller result. Inspect " + payload["request_id"])
        with db:
            db.execute("UPDATE adapter_requests SET state='completed' WHERE request=?", (payload["request_id"],))
            # A park may be followed by one assignment. After a reset the
            # merge is spent, even if the owner checks out the old branch.
            if op == "reset":
                db.execute("INSERT INTO turnovers(repo,pr,landed) VALUES(?,?,?)",
                           (payload["repository"], item["pr"], item["merge"]))
            if op == "park":
                db.execute("INSERT OR REPLACE INTO managed_parked VALUES(?,?,?,?)",
                           (str(root), payload["lane"], base, payload["pr"]))
            else:
                db.execute("DELETE FROM managed_parked WHERE workspace=?", (str(root),))
        return dict(payload, start=base, state="completed")


def observation_read(*argv):
    # Keep provider output (including ticket prose and diagnostics) out of
    # the report, task database, agent prompts and handoff protocol.
    env = dict(os.environ, GH_PROMPT_DISABLED="1", GH_NO_UPDATE_NOTIFIER="1", NO_UPDATE_NOTIFIER="1")
    proc = subprocess.run(argv, stdin=subprocess.DEVNULL, capture_output=True, timeout=15, env=env)
    require_field(not proc.returncode and len(proc.stdout) <= 4 * 1024 * 1024)
    return json.loads(proc.stdout, object_pairs_hook=unique_keys)


def observe_pr(item, read, *, branch=None, head=None, number=None):
    ticket = item["ticket"]
    holds = item["holds"]
    fields = "number,state,headRefName,headRefOid,baseRefName,baseRefOid,isCrossRepository,mergeCommit"
    options = ["-R", "github.com/" + ALLOCATOR, "--json", fields]
    source = "GitHub"
    try:
        if number is None:
            pulls = read("gh", "pr", "list", *options, "--head", branch, "--state", "all", "--limit", "10")
            require_field(isinstance(pulls, list))
            matches = [p for p in pulls if p["headRefName"] == branch and p["headRefOid"] == head]
            if len(matches) != 1 or len(pulls) >= 10:
                holds.append("no unique PR at local head" if pulls else "no PR on branch")
                return
            pr = matches[0]
        else:
            pr = read("gh", "pr", "view", str(number), *options)
            match = ALLOCATOR_BRANCH.fullmatch(pr["headRefName"])
            require_field(pr["number"] == number and pr["state"] == "MERGED" and match and match[1] == ticket)
        number, head = pr["number"], pr["headRefOid"]
        state = pr["state"].lower()
        merged = state == "merged"
        require_field(positive(number) and valid_sha(head) and valid_sha(pr["baseRefOid"])
                      and pr["isCrossRepository"] is False and state in ("open", "closed", "merged")
                      and (not merged or valid_sha(pr["mergeCommit"]["oid"])))
        item.update(pr=number, state=state, head=head)
        if pr["baseRefName"] != "main":
            holds.append("check parent branch")
        if not merged:
            holds.append("PR " + state)

        source = "Harness"
        issue = read("infraone", "harness", "show", ticket, "--no-images", "--json")
        links = [p for p in issue["pull_requests"] if p["repo"] == ALLOCATOR and positive(p["number"])
                 and p["number"] == number]
        require_field(issue["identifier"] == ticket and len(links) == 1 and links[0]["state"] == state
                      and type(issue["blocked"]) is bool)
        phase = issue["state"]["type"]
        require_field(phase in ("backlog", "unstarted", "started", "completed", "canceled", "triage"))
        item.update(harness=phase, blocked=issue["blocked"])
        if issue["blocked"] or (merged and phase != "completed"):
            holds.append("Harness blocked" if issue["blocked"] else "ticket incomplete")

        source = "RCL"
        review = read("infraone", "harness", "review", "status", f"{ALLOCATOR}#{number}", "--json")
        ref, gate = review["head"], review["enforced"]
        require_field(review["repo"] == ALLOCATOR and positive(review["pr_number"]) and review["pr_number"] == number
                      and ref["is_cross_repository"] is False and ref["merged"] is merged
                      and ref["sha"] == head and ref["base_ref"] == pr["baseRefName"]
                      and ref["base_sha"] == pr["baseRefOid"] and gate["head_sha"] == head
                      and (gate["base_mismatch"] is None or gate["base_mismatch"] is False)
                      and (not merged or (ref["reviewed_head_sha"] == head
                                          and ref["merge_commit_sha"] == pr["mergeCommit"]["oid"])))
        verdict = gate["status"]
        require_field(verdict in ("converged", "stale", "pending", "running", "failed", "blocked", "missing")
                      and (verdict != "converged" or gate["conclusive"] is True))
        item["rcl"] = verdict
        if verdict != "converged":
            holds.append("RCL " + verdict)
    except (OSError, subprocess.SubprocessError, ValueError, KeyError, TypeError, AttributeError, RecursionError):
        holds.append(source + " unavailable or mismatched")


def observe_allocator(args, common):
    # Separate path from approval, receipt import and controller dispatch.
    settings, repo, rows, _, holds = managed_pool(common)
    if repo != ALLOCATOR or not settings["harness"] or not settings["rcl"]:
        raise ValueError("Observation requires Allocator One with Harness and RCL.")
    if (common.parent / ".agent-grid/external-worktrees.lock").exists() or any(
            reason != "configure a trusted reuse_adapter" for reason in holds):
        raise ValueError("Check managed pool holds before contacting services.")
    entries, invalid = read_ledger(args.ledger) if args.ledger else ({}, 0)
    report = dict(repository=repo, mode="observe", observed_at=int(time.time()), lanes=[],
                  unverified=["owner handoff", "CI", "QA"])
    cache = {}

    def read(*argv):
        if argv not in cache:
            cache[argv] = observation_read(*argv)
        return cache[argv]

    merged = {}
    for row in rows:
        item = dict(lane=row["id"], head=row["head"], holds=[])
        report["lanes"].append(item)
        match = ALLOCATOR_BRANCH.fullmatch(row["branch"] or "")
        if not match:
            item["holds"] = row["holds"] + ["detached or unknown branch"]
            continue
        item["ticket"] = match[1]
        observe_pr(item, read, branch=row["branch"], head=row["head"])
        if item.get("state") == "merged":
            merged[item["pr"], item["ticket"]] = {k: v for k, v in item.items() if k != "lane"}
        item["holds"] = row["holds"] + item["holds"]
    if args.ledger:
        last = report["closeout"] = dict(holds=[])
        number = next(reversed(entries), None)
        matches = entries.get(number, set())
        if invalid or len(matches) != 1 or not re.fullmatch(r"IO-[1-9][0-9]*", next(iter(matches))[0]):
            last["holds"].append("empty, invalid or ambiguous ledger")
        else:
            ticket, retro = next(iter(matches))
            last.update(ticket=ticket, retro=retro)
            known = merged.get((number, ticket))
            if known:
                last.update(known)
            else:
                observe_pr(last, read, number=number)
            if retro == "pending":
                last["holds"].append("retro pending")
    # A developer can switch, edit or re-register a lane during network reads.
    # Discard its stale association, keeping independent PR history separate.
    current = {r["id"]: r for r in lane_inventory(common.parent, common) if r["kind"] == "external"}
    for row, item in zip(rows, report["lanes"]):
        if current.get(row["id"]) != row or (common.parent / ".agent-grid/external-worktrees.lock").exists():
            item.clear()
            item.update(lane=row["id"], holds=["lane changed during observation"])
    if args.json:
        print(json.dumps(report))
        return
    print("Allocator One · observation only · " + ", ".join(report["unverified"]) + " unverified")
    for item in report["lanes"] + ([report["closeout"]] if args.ledger else []):
        parts = [item.get("lane", "Last ledger entry"), item.get("ticket", "")]
        if "pr" in item:
            parts.append(f"#{item['pr']}" + (" merged" if item["state"] == "merged" else ""))
        for key, name in (("harness", "Harness"), ("rcl", "RCL"), ("retro", "retro")):
            if key in item and name + " " + item[key] not in item["holds"]:
                parts.append(name + " " + item[key])
        if item["holds"]:
            parts.append("Hold · " + ", ".join(item["holds"]))
        print(safe_line(" · ".join(filter(None, parts))))


def managed(args, root, common, mask):
    directory = state_directory(common)
    active = args.once or args.watch
    if (active or args.approve is not None or args.disable or args.observe) and root != common.parent:
        raise ValueError("Run the managed controller from the primary checkout.")
    if args.observe:
        return observe_allocator(args, common)
    if args.disable:
        with workspace_lock(directory, "managed"), closing(database(directory)) as db, db:
            db.execute("DELETE FROM managed_approval")
        print("Managed handoffs disabled. Receipts and worktrees retained.")
        return
    with closing(database(directory, read_only=not (active or args.approve))) as db:
        previous = None
        while True:
            version = db.execute("PRAGMA data_version").fetchone()[0]
            if args.watch:
                cursor = db.execute("SELECT MAX(rowid) FROM pull_history").fetchone()[0]
            settings, repo, rows, token, holds = managed_pool(common)
            approval = managed_approval(db)
            approved = bool(approval and token and approval["token"] == token)
            if args.approve is not None:
                if not token or token != args.approve:
                    raise ValueError("Managed profile or registry changed. Preview again.")
                if approved:
                    print("Already approved. Existing handoffs retained.")
                    return
                with workspace_lock(directory, "managed"), db:
                    protected = set()
                    list(lane_processes(common.parent, register=protected))
                    db.execute("BEGIN IMMEDIATE")
                    db.execute("DELETE FROM managed_approval")
                    db.execute("INSERT INTO managed_approval SELECT ?,COALESCE(MAX(rowid),0),? FROM pull_history",
                               (token, json.dumps(sorted(protected))))
                print("Managed handoffs approved for future owner snapshots. No work started.")
                return
            if active and not approved:
                if previous and not approval:
                    print("Managed approval revoked. Watch stopped.", file=sys.stderr)
                    return
                raise ValueError("Managed handoffs require current approval. Preview dev factory managed.")
            report = dict(repository=repo, approved=approved, approval=token, holds=holds, lanes=[],
                          adapter=(settings["reuse_adapter"] or [None])[0])
            failed = False
            for row in rows:
                lane = dict(lane=row["id"], branch=row["branch"], head=row["head"])
                report["lanes"].append(lane)
                try:
                    payload, item = managed_decision(db, common, settings, repo, row, approval if approved else None)
                    lane.update(operation=payload["operation"], target=payload["target"], pr=item["pr"])
                    if active:
                        lane.update(managed_send(db, common, payload, item, token, mask))
                except (ValueError, OSError, subprocess.SubprocessError) as exc:
                    lane["hold"] = safe_line(str(exc))
                    failed |= "operation" in lane or str(exc).startswith("Unconfirmed controller request")
            if report != previous:
                if args.json:
                    print(json.dumps(report), flush=True)
                else:
                    print("Agent Grid · " + ("approved" if approved else "observe only") + " · " + repo)
                    if report["adapter"]:
                        print(safe_line("Controller · " + report["adapter"]))
                        if "--seed-dev" in settings["reuse_adapter"]:
                            print("Reset will erase and reseed the external lane's local development database.")
                    for hold in holds:
                        print("Hold · " + hold)
                    for lane in report["lanes"]:
                        status = lane.get("hold") or lane["operation"] + " " + (lane["target"] or "")
                        print(safe_line(f"{lane['lane']}  {lane['branch'] or 'detached'} · {status} {lane.get('state','')}").rstrip())
                    if token and not approved:
                        print("Review this external pool, adapter and settings, then dev factory managed --approve " + token)
                    sys.stdout.flush()
                previous = report
            if not args.watch:
                return int(args.once and failed)
            # Unrelated task, check or lesson writes never cause a GitHub read.
            while True:
                while db.execute("PRAGMA data_version").fetchone()[0] == version:
                    time.sleep(1)
                version = db.execute("PRAGMA data_version").fetchone()[0]
                if (db.execute("SELECT MAX(rowid) FROM pull_history").fetchone()[0] != cursor
                        or managed_approval(db) != approval):
                    break


def controller_exchange(adapter, common, payload, fds, mask):
    key = payload["request_id"]
    legacy = payload["version"] == 1
    try:
        result = subprocess.run(adapter, cwd=common.parent, input=json.dumps(payload).encode(),
                                capture_output=True, timeout=30 if legacy else 600, pass_fds=fds, umask=mask, check=True)
        receipt = json.loads(result.stdout, object_pairs_hook=unique_keys)
        if (not isinstance(receipt, dict) or receipt.get("request_id") != key
                or receipt.get("state") != ("accepted" if legacy else "completed")):
            raise ValueError()
        return receipt
    except (OSError, ValueError, RecursionError, subprocess.SubprocessError):
        raise ValueError("Request unconfirmed. Check the controller before resolving " + key) from None


def request_handoff(args, root, common, settings, mask, preview):
    # The controller revalidates ownership and authorizes the transition.
    # DSM records only the request receipt, never a parallel task or queue.
    adapter = settings["reuse_adapter"]
    program = Path(adapter[0]).resolve()
    if (program.is_relative_to(root) or program.is_relative_to(common.parent)
            or not program.is_file() or not os.access(program, os.X_OK)):
        raise ValueError("Use a trusted controller executable outside the checkout.")
    directory = state_directory(common)
    with (workspace_lock(directory, str(root)) if not preview else nullcontext()) as lock:
        row = next((r for r in lane_inventory(root, common) if r["path"] == str(root)), None)
        if not row or row["kind"] == "primary" or not row["head"]:
            raise ValueError("Select an existing controller-owned linked lane.")
        holds = handoff_holds(root, row)
        if holds:
            raise ValueError("Controller handoff held: " + ", ".join(holds))
        payload = dict(version=1, operation=args.operation, target=args.stack or args.resume,
                       workspace=str(root), lane=row["id"], kind=row["kind"], branch=row["branch"], head=row["head"])
        key = digest(json.dumps(payload, sort_keys=True))
        payload["request_id"] = key
        print(safe_line(f"Controller request · {row['id']} · {args.operation} {payload['target'] or ''} · {key}"))
        if preview:
            return
        with closing(database(directory)) as db:
            with db:
                if managed_approval(db):
                    raise ValueError("Managed automation owns requests. Inspect dev factory managed.")
                claim = reuse_claim(db, root)
                if claim and claim["pending"]:
                    raise ValueError("Inspect interrupted local handoff before contacting the controller.")
                held = db.execute("SELECT request FROM adapter_requests WHERE workspace=? AND state='unconfirmed'",
                                  (str(root),)).fetchone()
                if held:
                    raise ValueError("Check the controller before resolving unconfirmed request " + held["request"])
                if not db.execute("INSERT OR IGNORE INTO adapter_requests VALUES(?,?,'unconfirmed')",
                                  (key, str(root))).rowcount:
                    print("Request already accepted. Inspect the controller for progress.")
                    return
            controller_exchange(adapter, common, payload, (lock,), mask)
            with db:
                db.execute("UPDATE adapter_requests SET state='accepted' WHERE request=?", (key,))
            print("Request accepted. Inspect the controller for progress.")


def reuse_lane(args, root, common, settings, mask):
    directory = state_directory(common)
    args.operation = next((op for op in ("reset", "stack", "resume", "park") if getattr(args, op)), None)
    if args.git_only and not args.enable:
        raise ValueError("Use --git-only with --enable.")
    if any(value is not None and not value.strip() for value in (args.stack, args.resume, args.resolve_request)):
        raise ValueError("Specify a goal or task.")
    if args.dry_run and (args.enable or args.disable or args.watch or args.resolve_request):
        raise ValueError("Preview reset, stack, resume or park separately.")
    if args.resolve_request:
        with workspace_lock(directory, str(root)), closing(database(directory)) as db, db:
            if not db.execute("DELETE FROM adapter_requests WHERE workspace=? AND request=? AND state='unconfirmed'",
                              (str(root), args.resolve_request)).rowcount:
                raise ValueError("Expected an unconfirmed request ID for this worktree.")
            print("Cleared the request hold. No controller action taken.")
            return
    preview = args.dry_run or not (args.enable or args.disable or args.next or args.watch or args.operation)
    if not args.disable and (not standalone_workflow(settings) or settings["mode"] != "build"):
        owner = "Agent Grid" if settings["owner"] == "agent-grid" else "project"
        message = f"{owner} controller owns this handoff. Keep its queue, checks and workspace lifecycle."
        if (args.operation and settings["reuse_adapter"] and settings["mode"] == "build"
                and not settings["learning_marker"]):
            return request_handoff(args, root, common, settings, mask, preview)
        if not preview:
            raise ValueError(message)
        print(message)
        row = next((r for r in lane_inventory(root, common) if r["path"] == str(root)), None)
        if not row:
            raise ValueError("No matching registered checkout.")
        print(safe_line(f"{row['id']} · {row['branch']} · {row['head']} · " + (", ".join(row["holds"]) or "verify idle")))
        if row["kind"] == "external":
            print("Return the persistent lane to its controller. Never use numbered slot recycling.")
            print("Inspect owner handoffs with dev factory managed.")
        elif row["kind"] == "slot":
            print("Keep the slot for related work. Only its owner can authorize assignment closeout.")
        with closing(database(directory, read_only=True)) as db:
            if row["kind"] == "external" and settings["reuse_adapter"] and (repo := github_origin(root)):
                try:
                    payload, _ = managed_decision(db, common, settings, repo, row, managed_approval(db))
                    print(safe_line(f"Owner proposal · {payload['operation']} {payload['target'] or ''} · verify approval in primary"))
                except ValueError as exc:
                    print(safe_line("Hold · " + str(exc)))
            for item in tracked(db, github_origin(root), branch=row["branch"]) if row["branch"] else []:
                print(follow_text(item))
                if item["head"] != row["head"] or not item["local_branch"]:
                    print("Hold · PR does not match this local head.")
        return
    with closing(database(directory, read_only=preview)) as db:
        if args.disable:
            with workspace_lock(directory, str(root)), db:
                # Keep a disabled parked marker so the same idle checkout can be reapproved.
                db.execute("DELETE FROM reuse_lanes WHERE workspace=? AND (parked IS NULL OR pending IS NOT NULL)",
                           (str(root),))
                db.execute("UPDATE reuse_lanes SET identity='',protected='[]' WHERE workspace=?", (str(root),))
                print("Reuse disabled. Files and queued goals unchanged.")
            return
        if args.enable or (preview and not reuse_claim(db, root)):
            with workspace_lock(directory, str(root)) if args.enable else nullcontext(), db:
                if reuse_claim(db, root):
                    raise ValueError("Already registered. Inspect dev factory reuse before reuse --disable.")
                if preview:
                    print("Dedicated lane approval required. Use reuse --enable only after checking exclusive ownership.")
                repo, identity = reuse_identity(root, common)
                if args.enable and args.git_only == github_lane(repo):
                    raise ValueError("GitHub requires PR evidence. Other projects require explicit --enable --git-only.")
                branch = branch_name(root)
                parked = None
                if branch.startswith("HEAD@"):
                    prefix = "refs/heads/" if repo == "local" else "refs/remotes/origin/"
                    parked = git("rev-parse", "--verify", prefix + settings["reuse_base"], cwd=root)
                    if "parked" in {col["name"] for col in db.execute("PRAGMA table_info(reuse_lanes)")}:
                        marker = db.execute("SELECT parked FROM reuse_lanes WHERE workspace=? AND identity=''",
                                            (str(root),)).fetchone()
                    else:
                        marker = None
                    if marker and branch == "HEAD@" + marker["parked"]:
                        parked = marker["parked"]
                    elif branch != "HEAD@" + parked or db.execute(
                            "SELECT 1 FROM tasks WHERE workspace=?", (str(root),)).fetchone():
                        raise ValueError("Only a new, unused lane detached at the configured base can start parked.")
                    branch = None
                protected = set()
                check_lane(root, common, branch, git("rev-parse", "HEAD"), register=protected)
                task = 0 if parked else reuse_task(db, root, branch, settings["reuse_base"], latest=True)
                if protected:
                    print(f"Cannot inspect {len(protected)} protected user process(es). Confirm exclusive lane ownership.")
                if preview:
                    print(safe_line(f"{repo} · {branch} · local checks passed. Closeout still required."))
                    return
                db.execute("DELETE FROM reuse_lanes WHERE workspace=? AND identity=''", (str(root),))
                db.execute("INSERT INTO reuse_lanes(workspace,identity,task,protected,parked) VALUES(?,?,?,?,?)",
                           (str(root), identity, task, json.dumps(sorted(protected)), parked))
                print(safe_line(f"Approved {root}. Preview with dev factory reuse."))
                return
        claim = reuse_claim(db, root)
        if claim and not claim["pending"] and "parked" in claim.keys() and claim["parked"]:
            if branch_name(root) != "HEAD@" + claim["parked"] or reuse_identity(root, common)[1] != claim["identity"]:
                raise ValueError("Parked lane or approved profile changed.")
            print(f"Lane parked at {claim['parked'][:12]}.")
            if preview and not queued(db) and not args.operation:
                check_lane(root, common, None, claim["parked"], approved=json.loads(claim["protected"]))
                return
        previous = None
        while True:
            version = db.execute("PRAGMA data_version").fetchone()[0]
            try:
                plan = reuse_plan(db, root, common, args, settings["reuse_base"])
                break
            except AwaitingEvidence as exc:
                if not args.watch:
                    raise
                if str(exc) != previous:
                    print(safe_line(str(exc)), flush=True)
                    previous = str(exc)
                while db.execute("PRAGMA data_version").fetchone()[0] == version:
                    time.sleep(1)
        base = ("" if plan["repo"] == "local" else "origin/") + plan["base_ref"]
        source = plan["branch"] or "parked"
        target = plan["name"] or "detached"
        start = f"{source} via {base}" if plan["op"] in ("reset", "park") else source
        goal = " · " + plan["goal"]["goal"] if plan["goal"] else ""
        print(safe_line(f"{plan['op']} · {start} → {target}{goal}"), flush=True)
        if preview:
            check_lane(root, common, plan["branch"], plan["head"], approved=plan["protected"])
            print("Local preview only. Live evidence and preparation checks still required.")
            return
        if args.operation:
            with workspace_lock(directory, "scheduler") as lease, workspace_lock(directory, str(root)) as lock:
                plan["base"] = prepare_reuse(args, db, root, common, plan, (lease, lock), mask)
                with db:
                    db.execute("BEGIN IMMEDIATE")
                    if plan["goal"]:
                        task = goal_task(root, target, plan["base"], plan["goal"])
                        assign_goal(db, plan["goal"], task, plan, common)
                        result = f"Task #{task['id']} ready. Use dev factory brief or dev factory run."
                    else:
                        finish_reuse(db, root, common, plan, plan["target"] or plan["task"])
                        result = ("Lane parked." if args.park else
                                  f"Task #{plan['target']} restored. Inspect dev factory status before continuing.")
                print(result)
                return
        if not settings["automation"]:
            raise ValueError("Configure automation before dispatch or use --reset for manual work.")
        args.lane, args.through, args.dry_run = [root], "review", False
        return schedule(args, db, directory, common, root, mask, reuse=plan)


def schedule(args, db, directory, common, root, original_mask, *, reuse=None):
    from concurrent.futures import ThreadPoolExecutor
    expected = os.environ.pop("DEV_FACTORY_RUN_EXPECT", "")
    if any(os.environ.get(k) for k in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_COMMON_DIR")):
        raise ValueError("Unset Git worktree overrides before scheduling.")
    paths = args.lane or [root]
    if len(set(paths)) != len(paths):
        raise ValueError("Use each worktree only once.")
    assign = reuse is not None or (args.action == "run" and args.lane)
    with ExitStack() as locks:
        # A single foreground coordinator per clone enforces the shared slot cap.
        lease = locks.enter_context(workspace_lock(directory, "scheduler"))
        busy = popup_workspaces()
        goals = queued(db) if assign else []
        if assign and not goals:
            raise ValueError("Queue empty. Add goals with dev factory queue.")
        plans = []
        branches = set()
        for index, lane in enumerate(paths):
            if assign and index >= len(goals):
                break
            lock = locks.enter_context(workspace_lock(directory, str(lane)))
            if reuse:
                reuse["base"] = prepare_reuse(args, db, lane, common, reuse, (lease, lock), original_mask)
            elif (claim := reuse_claim(db, lane)) and claim["pending"]:
                raise ValueError("Interrupted handoff. Inspect dev factory reuse.")
            settings, _, branch = require_local_build(args, lane, common)
            if index == 0:
                signature = recipe(settings)
            elif recipe(settings) != signature:
                raise ValueError("Automation configuration changed during preflight.")
            if branch in branches or lane in busy:
                raise ValueError(f"Branch {branch} already in use. Close its agent before scheduling.")
            branches.add(branch)
            task = db.execute("SELECT * FROM tasks WHERE workspace=? AND branch=? ORDER BY id DESC LIMIT 1",
                              (str(lane), branch)).fetchone()
            if assign:
                if task:
                    raise ValueError(f"Existing task in {lane}. Choose a free lane.")
                task = goal_task(lane, branch, git("rev-parse", "HEAD", cwd=lane), goals[index])
            elif not task or task["mode"] != "build":
                raise ValueError(f"Begin a build task in {lane} first.")
            else:
                task = dict(task)
                check_stack(db, task["id"], lane)
                if last_delivery(db, task["id"]):
                    raise ValueError("Task already dispatched interactively. Inspect it before starting a new task.")
            rev = revision(lane)
            event = last_step(db, task["id"]) if not assign else None
            if expected and json.loads(expected) != [
                    task.get("id"), branch, git("rev-parse", "HEAD", cwd=lane), str(lane),
                    recipe(settings), event["id"] if event else None]:
                raise ValueError("Task or automation changed since confirmation. Refresh the board.")
            step = "build" if reuse else next_step(args, db, task, event, rev, settings)
            if (reuse or args.action == "run") and snapshot(lane) != (task["base"], False):
                raise ValueError(f"Start on a clean unchanged branch in {lane}.")
            if step:
                require_executables(lane, settings, step, args.through)
                plans.append((index, task, step, rev, (lease, lock)))
            print(safe_line(f"{branch} · {task['goal']} · {step or 'already approved'}"), flush=True)
        if not plans:
            return
        auto = settings["automation"]
        jobs = auto["jobs"]
        print("Build:", safe_line(auto["build"][0]), "· fresh review:", safe_line(auto["review"][0]))
        print(f"{jobs} slot(s) · checks: {', '.join(settings['checks'])} · through {args.through}", flush=True)
        if args.dry_run:
            return
        db.execute("BEGIN IMMEDIATE")
        for index, task, step, rev, _ in plans:
            if assign:
                assign_goal(db, goals[index], task, reuse, common)
            checkpoint(db, task, step, "ready", rev, signature)
        db.commit()
        import signal
        import threading
        stop = threading.Event()
        for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
            locks.callback(signal.signal, sig, signal.signal(sig, lambda *_: stop.set()))
        with ThreadPoolExecutor(max_workers=jobs) as pool:
            futures = [pool.submit(advance, args, directory, common, task, step, rev, signature, fds, original_mask, stop)
                       for _, task, step, rev, fds in plans]
            return max(f.result() for f in futures)


def invoke(argv, root, prompt, output, fds, mask, stop):
    import signal
    # The child retains the lane and coordinator locks even on abrupt parent death.
    with subprocess.Popen(argv, cwd=root, stdin=subprocess.PIPE, stdout=output,
                          pass_fds=fds, umask=mask, start_new_session=True) as proc:
        data = prompt.encode()
        while not stop.is_set():
            try:
                proc.communicate(data, timeout=.5)
                return proc.returncode
            except subprocess.TimeoutExpired:
                data = None
        try:
            os.killpg(proc.pid, signal.SIGTERM)
            try:
                proc.wait(timeout=2)
            except subprocess.TimeoutExpired:
                os.killpg(proc.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        raise ValueError("Interrupted. Inspect partial work before resume --retry.")


def invoke_capture(argv, root, prompt, limit, fds, mask, stop):
    """Drain stdout while sending stdin. Keep one overflow byte, never a raw output file."""
    import select
    import threading
    from concurrent.futures import ThreadPoolExecutor

    done = threading.Event()

    def drain(stream):
        data = bytearray()
        while True:
            # A stray descendant may keep stdout open after the adapter exits.
            # Read completion *before* polling. The last write can arrive between
            # a timeout and this thread waking up to see the adapter has exited.
            finished = done.is_set()
            if not select.select([stream], [], [], 0 if finished else .2)[0]:
                if finished:
                    break
                continue
            chunk = os.read(stream.fileno(), 65536)
            if not chunk:
                break
            data.extend(chunk[:limit + 1 - len(data)])
            if finished and len(data) > limit:
                break
        return data

    reader, writer = os.pipe()
    with os.fdopen(reader, "rb") as stream, ThreadPoolExecutor(max_workers=1) as pool:
        result = pool.submit(drain, stream)
        try:
            with os.fdopen(writer, "wb") as output:
                code = invoke(argv, root, prompt, output, fds, mask, stop)
        finally:
            done.set()
        return code, result.result()


def advance(args, directory, common, task, step, rev, signature, fds, mask, stop):
    root = Path(task["workspace"])
    tag = f"#{task['id']} {task['branch']}"
    with closing(database(directory)) as db:
        runner = ""
        def save(state, detail=""):
            checkpoint(db, task, step, state, rev, signature, runner, detail)
            db.commit()
            print(safe_line(f"{tag} · {step} · {state} {detail}").rstrip(), flush=True)

        def validate():
            check_stack(db, task["id"], root)
            settings, guidance, branch = require_local_build(args, root, common)
            if (branch != task["branch"] or recipe(settings) != signature
                    or root in popup_workspaces()):
                raise ValueError("Lane, profile or agent changed. Inspect before resuming.")
            return settings, guidance

        try:
            while not stop.is_set():
                checking = step.startswith("check ")
                if (args.through == "build" and step != "build") or (
                        args.through == "checks" and step == "review"):
                    return 0
                settings, guidance = validate()
                if revision(root) != rev:
                    raise ValueError("Workspace changed. Inspect before resuming.")
                checks, auto = settings["checks"], settings["automation"]
                contract = settings["contract"]
                if step == "review" and (hold := review_hold(db, root, task["branch"])):
                    print(safe_line(f"{tag} · {hold}. Inspect dev factory follow before resuming."), flush=True)
                    return 9
                if step == "review" and contract:
                    last = last_report(db, task["id"], contract)
                    if not last or not last["ok"]:
                        issue = report_text(last) if last else "Report missing"
                        print(safe_line(f"{tag} · {issue}. Run dev factory report --check FILE, then resume."), flush=True)
                        return 6  # keep review ready, without a second build or check run
                name = step[6:] if checking else None
                argv = checks[name] if checking else auto[step]
                runner = Path(argv[0]).name
                save("running")
                if checking:
                    options = argparse.Namespace(name=name, argv=[])
                    code = run_check(db, options, task, checks, mask,
                                     lambda cmd: invoke(cmd, root, "", None, fds, mask, stop))
                    # A completed check is evidence even if the step fails or validation stops.
                    db.commit()
                elif step == "build":
                    report = evidence(db, task, checks)
                    prompt = render(db, task, report, guidance, settings, False, automated=True)
                    if contract:
                        code, data = invoke_capture(argv, root, prompt, REPORT_LIMIT, fds, mask, stop)
                    else:
                        code = invoke(argv, root, prompt, subprocess.DEVNULL, fds, mask, stop)
                else:
                    # Fresh process, no builder output, handoffs or prior review opinions.
                    prompt = "\n".join([
                        "Independent read-only review. Follow applicable project guidance.",
                        "Goal: " + task["goal"],
                        "Acceptance: " + task["acceptance"] if task["acceptance"] != task["goal"] else "",
                        "Inspect git diff " + task["base"] + " and untracked files against the goal.",
                        "Check correctness, regressions, tests and simplifications. Do not edit or dispatch.",
                        contract_text(contract, task, "review") if contract else "",
                        "Local checks passed: " + ", ".join(checks),
                        "Reply on one line only: APPROVE or CHANGES: <file, line, failure and reproduction>.",
                    ])
                    code, raw = invoke_capture(argv, root, prompt, 2048, fds, mask, stop)
                    verdict = raw.decode("utf-8").strip() if len(raw) <= 2048 else ""
                if code:
                    raise ValueError(f"exit {code}. Inspect before resume --retry.")
                validate()
                after = revision(root)
                if step == "build":
                    if after == rev:
                        raise ValueError("No changes from builder. Inspect before retrying.")
                    if contract:
                        gaps = record_report(db, task, contract, data)
                        del data
                        for kind, item, reason in gaps:
                            print(safe_line(f"{tag} · MISSING {kind} {item} {reason}"), flush=True)
                    rev = after
                    step = "check " + next(iter(checks))
                elif after != rev:
                    raise ValueError("Workspace changed during verification. Inspect and resume --recheck.")
                elif checking:
                    names = list(checks)
                    i = names.index(name) + 1
                    step = "check " + names[i] if i < len(names) else "review"
                elif verdict == "APPROVE":
                    save("approved", "Local review only.")
                    return 0
                elif re.fullmatch(r"CHANGES: [^\r\n]+", verdict):
                    save("changes", safe_line(verdict[9:]))
                    return 1
                else:
                    raise ValueError("Invalid verdict. Inspect before resume --retry.")
                runner = ""
                save("ready")
            return 130
        except (ValueError, OSError, sqlite3.Error, subprocess.SubprocessError) as exc:
            db.rollback()
            save("failed", str(exc))
            return 1


def recent_tasks():
    # Consult only our own stores. A recorded path is a hint, never authority
    # to start a session, open a file, or run a command after a restart.
    from contextlib import closing
    items = []
    for path in state_base().glob("*/tasks.sqlite3"):
        if not re.fullmatch("[a-f0-9]{64}", path.parent.name) or path.is_symlink() or path.parent.is_symlink():
            continue
        try:
            modified = path.stat().st_mtime_ns
            with closing(sqlite3.connect(path.as_uri() + "?mode=ro", uri=True, timeout=.25)) as db:
                db.row_factory = sqlite3.Row
                rows = db.execute("""
                    SELECT t.id,t.workspace,t.branch,t.goal,t.mode,c.name AS last_check,c.exit
                    FROM tasks t LEFT JOIN checks c ON c.id=(SELECT max(id) FROM checks WHERE task=t.id)
                    WHERE t.id IN (SELECT max(id) FROM tasks GROUP BY workspace,branch)
                    ORDER BY t.id DESC""")
                for r in rows:
                    item = dict(r)
                    event = last_step(db, r["id"])
                    if event:
                        item.update(last_step=event["step"], last_state=event["state"])
                    items.append((modified, item))
        except (OSError, sqlite3.Error):
            print("Skipped an unreadable factory store.", file=sys.stderr)
    return [r for _, r in sorted(items, key=lambda pair: pair[0], reverse=True)]


def recent_text(items):
    lines = []
    for r in items:
        result = "no checks"
        if r["last_check"]:
            code = r["exit"]
            result = r["last_check"] + (" incomplete" if code is None else f" exit {code}")
        if r.get("last_step"):
            result += f" · last recorded {r['last_step']} {r['last_state']}"
        lines += [f"#{r['id']}  {r['goal']}  ·  {result}", f"  {r['workspace']}  ({r['branch']})"]
    return safe_lines(lines) if lines else "No tasks recorded."


def board_task(args, row):
    root = Path(row["path"]).resolve()
    info = subprocess.run(["git", "-C", str(root), "rev-parse", "--path-format=absolute",
                           "--git-common-dir", "--git-dir", "--show-toplevel"],
                          check=True, capture_output=True, text=True, timeout=4)
    common, local, top = map(Path, info.stdout.splitlines())
    if top.resolve() != root:
        raise ValueError("Workspace is not a repository root")
    settings, _, missing = project(args, root, common.resolve(), common != local)
    row.update(owner=settings["owner"], harness=settings["harness"], rcl=settings["rcl"],
               guarded_merge=settings["guarded_merge"],
               setup_needed=not settings["configured"],
               default_mode=settings["mode"])
    row["configured"] = settings["checks"]
    if settings["automation"]:
        row["recipe"] = recipe(settings)
        row["adapters"] = [Path(settings["automation"][role][0]).name for role in ("build", "review")]
    if missing or (settings["linked_only"] and common == local):
        row["blocked"] = "Missing " + ", ".join(missing) if missing else "Build in a linked worktree"
    store = state_directory(common.resolve()) / "tasks.sqlite3"
    if not store.is_file():
        return
    branch = row["branch"]
    if branch.startswith("(detached "):
        branch = "HEAD@" + row["head"]
    from contextlib import closing
    with closing(sqlite3.connect(store.as_uri() + "?mode=ro", uri=True, timeout=.25)) as db:
        db.row_factory = sqlite3.Row
        pulls = branch_pulls(db, root, branch, row["head"], row["dirty"] != 0)
        if pulls:
            row["pulls"] = pulls
        task = db.execute("SELECT * FROM tasks WHERE workspace=? AND branch=? ORDER BY id DESC LIMIT 1",
                          (str(root), branch)).fetchone()
        if task:
            data = evidence(db, task, settings["checks"], (row["head"], bool(row["dirty"])))
            event = execution_status(db, task, settings)
            if event:
                row["execution"] = {k: event[k] for k in ("id", "step", "state", "runner")}
                row["execution_detail"] = event["detail"]
            row.update(goal=task["goal"], acceptance=task["acceptance"], task=task["id"],
                       mode=task["mode"], risk=task["risk"], kind=dict(task).get("kind", "general"),
                       base=task["base"], results=data["results"], delivery=data["delivery"])
            # The row's change count is from the same refresh. None means unknown, so look.
            # Refreshes pay for the size reading only where a contract asks for it.
            size = settings["contract"] and safe_size(str(root), task["base"], settings["contract"],
                                                      row["head"], row["dirty"] != 0)
            if size:
                row["size"] = size
            if settings["contract"] and (last := last_account(db, task["id"], settings["contract"])):
                row["account"] = last
            if settings["contract"] and (last := last_report(db, task["id"], settings["contract"])):
                row["report"] = last


def board_rows(args, target=None):
    ids = [target["session"], target["window"]] if target else []
    proc = subprocess.run([*CLI, "__board_rows", *ids], capture_output=True, timeout=30, check=True)
    rows = []
    for line in proc.stdout.decode("utf-8", "replace").split("\n"):
        if not line:
            continue
        (session, window, repo, reason, tab, label, path, branch, changes, agent, ctx, _detail,
         tool, _sid, head, upstream, ahead, behind) = line.split("\x1f")
        row = dict(project=Path(repo).name, repo=repo, session=session, window=window, tab=int(tab),
                   label=label, path=path, branch=branch, dirty=int(changes) if changes.isdigit() else None,
                   agent=agent, ctx=int(ctx) if ctx.isdigit() else None, tool=tool, head=head,
                   upstream=upstream or None, ahead=int(ahead) if ahead else None,
                   behind=int(behind) if behind else None, goal="", results={}, configured={}, blocked="")
        if head:
            try:
                board_task(args, row)
            except (OSError, ValueError, sqlite3.Error, subprocess.SubprocessError):
                row["blocked"] = "Cannot load task or profile. Check factory doctor."
                reason = reason or "unavailable"
        else:
            row["blocked"] = "Workspace unavailable. Check the worktree before starting a task."
        states = row["results"].values()
        issue = next((v for v in ("failed", "incomplete", "stale", "missing") if v in states), "")
        waiting = (row.get("delivery") or {}).get("state") == "unconfirmed"
        execution = row.get("execution", {}).get("state")
        if execution in ("changes", "failed", "interrupted", "stale"):
            issue = execution
        elif execution == "running" and issue in ("missing", "incomplete"):
            issue = ""
        if not issue and any(item["holds"] for item in row.get("pulls", [])):
            issue = "PR"
        if not issue and row.get("account", {}).get("outcome", "ok") != "ok":
            issue = "account"
        if not issue and row.get("report") and not row["report"]["ok"]:
            issue = "report"
        row["attention"] = (reason or issue or ("unconfirmed" if waiting else "setup" if row["blocked"] else None)
                            or ("size" if row.get("size", {}).get("over") else None))
        rows.append(row)
    return sorted(rows, key=lambda r: (r["project"].casefold(), r["session"], r["tab"]))


def safe_line(value):
    return "".join(c if c.isprintable() else " " for c in str(value))


def safe_lines(lines):
    return "\n".join(map(safe_line, lines))


def board(args):
    if args.json or args.once or not (sys.stdin.isatty() and sys.stdout.isatty()):
        rows = [r for r in board_rows(args) if not args.attention or r["attention"]]
        if args.json:
            private = {"configured", "recipe", "execution_detail", "adapters"}
            print(json.dumps([{k: v for k, v in row.items() if k not in private} for row in rows]))
            return
        for row in rows:
            run = "{step} · {state}  ".format(**row["execution"]) if "execution" in row else ""
            # A higher-priority attention reason must not hide an oversized lane.
            size = row.get("size") or {}
            over = f"  {size['changed']}/{size['limit']} lines over size limit" if size.get("over") else ""
            print(safe_line("{project}  {tab} {branch}  {tool} {agent}  {goal}  ".format(**row) + run
                            + (row["attention"] or "·") + over))
        if not rows:
            print("No matching workspaces." if args.attention else "No open grids. Run dev grid in a repository.")
        return
    try:
        import curses
    except ImportError as exc:
        raise ValueError("Interactive mode needs Python curses. Try dev board --once.") from exc
    try:
        chosen = curses.wrapper(board_ui, args)
    except KeyboardInterrupt:
        return 130
    except curses.error as exc:
        raise ValueError("Cannot open the terminal. Try dev board --once.") from exc
    if chosen:
        # Use stable session and window IDs even after a renumber. A popup
        # belongs to a transient client. Move the original client instead.
        client = os.environ.get("DEV_BOARD_CLIENT")
        target = chosen["session"] + ":" + chosen["window"]
        if client or os.environ.get("TMUX"):
            opts = ["-c", client] if client else []
            return subprocess.call(["tmux", "switch-client", *opts, "-t", target])
        return subprocess.call(["tmux", "attach-session", "-t", target])



def task_diff(row):
    # Compare against the task's starting commit, including subsequent commits.
    # Only tracked files have a patch. Untracked files are listed by name.
    base = row.get("base") or row["head"]
    if not re.fullmatch("[0-9a-f]{40,64}", base):
        return "No baseline commit available."
    lines = ["Changes since " + base[:10] + (" · task start" if row.get("base") else " · HEAD")]
    for command in (["ls-files", "--others", "--exclude-standard", "--directory"],
                    ["diff", "--no-ext-diff", "--no-textconv", "--no-color", base, "--"]):
        with subprocess.Popen(["git", "--no-optional-locks", *command], cwd=row["path"],
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT) as process:
            output = process.stdout.read(256 * 1024 + 1)
            clipped = len(output) > 256 * 1024
            if clipped:
                process.kill()
            content = output[:256 * 1024].decode("utf-8", "replace").splitlines()
            if process.wait() and not clipped:
                return "Cannot read changes. " + " ".join(content[:2])
            lines.extend(("? " if command[0] == "ls-files" else "") + line for line in content)
            if clipped:
                lines.append("… truncated at 256 KiB. Open the worktree for the full diff.")
    return "\n".join(lines) if len(lines) > 1 else "No changes since " + base[:10]


def board_command(row, *args):
    env = dict(os.environ, DEV_GRID=row["repo"], NO_COLOR="1")
    if args[:2] == ("agent", "start"):
        env["DEV_FACTORY_EXPECT"] = json.dumps([row["task"], row["branch"], row["head"], row["path"]])
    proc = subprocess.run([*CLI, *args], cwd=row["path"], env=env, stdin=subprocess.DEVNULL,
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")
    return re.sub(r"\x1b\[[0-9;]*m", "", proc.stdout).strip()


def board_ui(screen, args):
    import curses as c
    import textwrap
    from concurrent.futures import ThreadPoolExecutor

    try:
        c.curs_set(0)
    except c.error:
        pass
    c.set_escdelay(35)
    screen.timeout(150)
    bold, muted = c.A_BOLD, c.A_DIM
    blue, green, amber, red, selected = [bold] * 4 + [c.A_REVERSE]
    if c.has_colors() and c.COLORS >= 8:
        try:
            c.use_default_colors()
            for i, color in enumerate((c.COLOR_CYAN, c.COLOR_GREEN, c.COLOR_YELLOW, c.COLOR_RED), 1):
                c.init_pair(i, color, -1)
            c.init_pair(5, c.COLOR_BLACK, c.COLOR_CYAN)
            blue, green, amber, red, selected = [c.color_pair(i) | bold for i in range(1, 6)]
        except c.error:
            pass

    def put(y, x, text, style=0, limit=None):
        height, width = screen.getmaxyx()
        cells = min(width - x - 1, width if limit is None else limit)
        if cells <= 0 or not 0 <= y < height:
            return
        text = safe_line(text)
        if len(text) > cells:
            text = text[:cells-1] + "…"
        try:
            screen.addstr(y, x, text, style)
        except c.error:
            pass  # The terminal may resize between getmaxyx and addstr.

    def prompt(label, choices=""):
        value = ""
        while True:
            y, width = screen.getmaxyx()
            put(y-1, 0, " " * (width-1), selected)
            put(y-1, 1, label + " " + value[-max(1, width-len(label)-6):] + ("_" if not choices else ""), selected)
            screen.refresh()
            try:
                ch = screen.get_wch()
            except c.error:
                continue
            if ch in ("\x1b", "\x03"):
                return None
            if choices:
                if isinstance(ch, str) and ch in choices:
                    return ch
            elif ch in ("\n", "\r", c.KEY_ENTER):
                return value.strip()
            elif ch in ("\b", "\x7f", c.KEY_BACKSPACE):
                value = value[:-1]
            elif isinstance(ch, str) and ch.isprintable():
                value += ch

    def summary(r):
        text = [r["goal"] or "No active task", ""]
        if r.get("setup_needed"):
            text.append("o review project setup · one-time approval")
        if r.get("owner") == "agent-grid":
            text += ["Agent Grid owns dispatch · Enter to visit"]
        text += [follow_text(item) for item in r.get("pulls", [])]
        if r.get("guarded_merge"):
            text.append("p check PR · project guard dry run")
        if r.get("delivery"):
            text.append("Brief " + r["delivery"]["state"] + " · " + r["delivery"]["tool"])
        if r.get("execution"):
            text.append("Automation · {step} · {state}".format(**r["execution"]))
            text.append(r["execution_detail"])
        elif r.get("adapters") and r["goal"]:
            text.append("x run · " + " → checks → ".join(r["adapters"]))
        if r["goal"]:
            text += [f"#{r['task']}   {r['kind']} · {r['mode']} · {r['risk']} risk", ""]
            if r["acceptance"] != r["goal"]:
                text += ["ACCEPTANCE", r["acceptance"], ""]
        if r["blocked"]:
            text += ["SETUP", r["blocked"], ""]
        text += ["WORKSPACE", r["path"], r["branch"] + " · " + (r["head"][:10] or "unavailable")]
        if r["ahead"] is not None:
            text.append(f"+{r['ahead']} / -{r['behind']}  vs  {r['upstream']}")
        if r["ctx"] is not None:
            text.append(f"Context {r['ctx']}%")
        if r.get("size"):
            text.append(size_text(r["size"], r["base"]))
        if r.get("account"):
            text.append(account_text(r["account"]))
        if r.get("report"):
            text.append(report_text(r["report"]))
        text += ["", "LOCAL CHECKS"]
        text += [f"{k}   {v}" for k,v in r["results"].items()] or ["No results recorded"]
        if not r["goal"]:
            text += ["", "n quick goal · N detailed task · R recent"]
        return "\n".join(text)

    def draw(rows, index, notice):
        screen.erase()
        height, width = screen.getmaxyx()
        if height < 11 or width < 46:
            put(1, 1, "Resize to 46 × 11 or larger · q quit", amber)
            screen.refresh()
            return 1
        side = width >= 96
        left = min(64, width * 46 // 100) if side else width
        projects = len({r["repo"] for r in all_rows})
        alerts = sum(bool(r["attention"]) for r in all_rows)
        working = sum(r["agent"] == "working" for r in all_rows)
        put(0, 1, "DEV  /  FACTORY", blue)
        project_count = f"{projects} project" + ("" if projects == 1 else "s")
        tab_count = f"{len(all_rows)} tab" + ("" if len(all_rows) == 1 else "s")
        counts = (f"{project_count}   {tab_count}   {working} working   {alerts} flagged"
                  if width >= 75 else f"{tab_count}   {working} active   ! {alerts}")
        put(0, 19, counts, bold)
        put(1, 1, "─" * (width-2), muted)
        if view in ("Recent", "Setup", "Local lanes", "Cached PRs"):
            lines = [part for line in detail.splitlines()
                     for part in textwrap.wrap(safe_line(line), width-4, drop_whitespace=False)]
            capacity = height - 6
            offset = min(scroll, max(0, len(lines)-capacity))
            put(2, 1, "PROJECT SETUP   ·   " + rows[index]["branch"] if view == "Setup" else
                "RECENT TASKS   ·   last recorded checks" if view == "Recent" else view.upper(), blue)
            for i, line in enumerate(lines[offset:offset+capacity]):
                put(3+i, 1, line)
            actions = "y save   m manual   c contract   Esc cancel   J/K scroll" if view == "Setup" else "J/K scroll   Esc return   q quit"
            put(height-1, 1, actions, blue)
            screen.refresh()
            return offset, capacity
        heading = "ATTENTION" if attention else "WORKSPACES"
        if query:
            heading += "   /" + query
        put(2, 1, heading + f"   {index+1 if rows else 0}/{len(rows)}", blue, left-2)
        bottom = height - 3
        start = 3
        if not rows:
            put(4, 2, "Reading grids…" if loading else ("No matches. Esc resets filters." if all_rows else
                "No grids open. w lanes · P PRs · R recent · dev grid"), muted)
        if rows:
            current = rows[index]
            end = bottom if side else (start if view != "Summary" else min(bottom-3, 3 + max(2, (height-7)//4*2)))
            slots = max(0, (end-start)//2)
            first = max(0, min(index - slots//2, len(rows)-slots))
            for num, row in enumerate(rows[first:first+slots]):
                y = start + num*2
                active = num+first == index
                title = row["goal"] or ("No task" if row["label"] == row["project"] else row["label"])
                name = f"{row['project']}  {row['tab']}  {title}"
                put(y, 1, (("› " if active else "  ") + name).ljust(left-3), selected if active else bold, left-3)
                change = f" · {row['dirty']} changed" if row["dirty"] else ""
                state = "ready to start" if row["agent"] == "none" else row["agent"]
                if row.get("execution"):
                    state = "{step} · {state}".format(**row["execution"])
                tag = "! " + row["attention"] + "  " if row["attention"] else ""
                put(y+1, 3, f"{tag}{row['tool']} · {state} · {row['branch']}{change}",
                    amber if tag else green if state == "working" else muted, left-5)
            x = left+2 if side else 1
            top = 2 if side else end
            if side:
                for y in range(2, bottom):
                    put(y, left, "│", muted)
            content = summary(current) if view == "Summary" else detail
            lines = []
            for line in content.splitlines():
                lines.extend(textwrap.wrap(safe_line(line), max(8, width-x-2), replace_whitespace=False,
                                           drop_whitespace=False) or [""])
            capacity = max(1, bottom-top-1)
            offset = min(scroll, max(0, len(lines)-capacity))
            put(top, x, f"{view.upper()}   {current['project']} / {current['branch']}   {offset+1}–{min(offset+capacity,len(lines))}/{len(lines)}", blue)
            for i, line in enumerate(lines[offset:offset+capacity]):
                style = 0
                if line.startswith("+") or line.endswith("   passed"):
                    style = green
                elif line.startswith("-") or line.endswith("   failed"):
                    style = red if view == "Diff" or line.endswith("   failed") else 0
                elif line.startswith(("@@", "diff --git", "#")) or line.isupper():
                    style = blue
                elif i+offset == 0:
                    style = bold
                put(top+1+i, x, line, style)
        else:
            offset, capacity = 0, 1
        put(bottom, 1, "─" * (width-2), muted)
        if side:
            nav = "j/k move   / filter   ! attention   Enter visit   d diff   b brief   J/K scroll   Esc reset"
            actions = "n quick  s send  r review  x run/resume  w lanes  P PRs  f follow  R recent  ? help  q quit"
        else:
            nav = "j/k move  / find  ! focus  Enter go  d diff  b brief" if width >= 58 else "j/k move  / find  Enter go  d diff"
            actions = "n new  s send  r review  h note  v check  ? help  q quit" if width >= 58 else "n new  s send  r review  ? help  q quit"
        put(height-2, 1, notice or nav, amber if notice else bold)
        put(height-1, 1, actions, blue)
        screen.refresh()
        return offset, capacity

    def quick_task(row):
        if row["blocked"]:
            return row["blocked"]
        goal = prompt("Goal (include the expected result)")
        if not goal:
            return ""
        mode = row["default_mode"]
        send = row["owner"] == "local" and row["agent"] in ("none", "idle", "dead")
        label = ("s send to " + row["tool"] + " · " if send else "") + "l local · Esc cancel"
        choice = prompt(f"{label}   {mode} · high · {row['project']}/{row['branch']}", "sl" if send else "l")
        if not choice or (row["goal"] and prompt("Archive current task? y/n", "yn") != "y"):
            return ""
        latest = find_current(row)
        if not latest or any(latest.get(k) != row.get(k) for k in ("agent", "tool", "owner", "default_mode")):
            return "Workspace or agent changed. Refresh and try again."
        result = board_command(row, "factory", "begin", "--mode", mode,
                               *(["--new"] if row["goal"] else []), "--", goal)
        if choice == "l" or not result.startswith("Task "):
            return result
        task_id = int(result.split()[1])
        selected = find_current(dict(row, task=task_id))
        if not selected or selected["goal"] != goal or selected["agent"] != row["agent"] or selected["tool"] != row["tool"]:
            return "Workspace changed. Nothing sent."
        return board_command(selected, "agent", "start", row["path"], "--factory", "--cmd", row["tool"])

    def new_task(row):
        kind = prompt("1 bug  2 feature  3 refactor  4 perf  5 investigate", "12345")
        if not kind:
            return ""
        name = ("bug", "feature", "refactor", "performance", "investigate")[int(kind)-1]
        goal = prompt("Goal")
        accept = goal and prompt("Acceptance")
        if not accept:
            return ""
        mode = "r" if name == "investigate" else prompt("b build   c coach   t teach   r review", "bctr")
        risk = mode and prompt("l low risk   m medium   h high", "lmh")
        if not risk or (row["goal"] and prompt("Archive current task? y/n", "yn") != "y"):
            return ""
        if not find_current(row):
            return "The selected task changed. Check the workspace and retry."
        return board_command(row, "factory", "begin", goal, "--kind", name, "--accept", accept,
                             "--mode", dict(b="build", c="coach", t="teach", r="review")[mode],
                             "--risk", dict(l="low", m="medium", h="high")[risk],
                             *(["--new"] if row["goal"] else []))

    def dispatch(row, review):
        if row.get("execution"):
            return "Already scheduled. Use x to continue or inspect factory status."
        if row.get("owner") == "agent-grid":
            return "Agent Grid owns this work. Enter to visit or b to inspect the brief."
        if not row["goal"]:
            return "Create a task with n first."
        if row["agent"] not in ("idle", "dead", "none"):
            return "Agent not idle. Open the workspace to check its screen."
        tool = row["tool"]
        if row["agent"] != "idle":
            key = prompt("0 current   1 Claude   2 Codex   3 Kimi   4 agy", "01234")
            if not key:
                return ""
            tool = (tool, "claude", "codex", "kimi", "agy")[int(key)]
        mode = "review" if review else row["mode"]
        if prompt(f"Send {mode} #{row['task']} to {tool}? y/n   {row['project']}/{row['branch']}", "yn") != "y":
            return ""
        latest = find_current(row)
        if not latest or latest["agent"] != row["agent"] or latest["tool"] != row["tool"]:
            return "Workspace or agent changed. Refresh and try again."
        return board_command(row, "agent", "start", row["path"], "--factory", "--cmd", tool,
                             *(["--review"] if review else []))

    def find_current(row):
        fields = ("window", "session", "path", "branch", "head", "task")
        return next((other for other in board_rows(args, row)
                     if all(row.get(k) == other.get(k) for k in fields)), None)

    def verify(row):
        if not row["goal"] or not row["configured"]:
            return "Define a task and named checks in the local factory profile first."
        names = list(row["configured"])
        choice = prompt("Check (" + ", ".join(names) + ")")
        if not choice:
            return ""
        if choice not in names:
            return "Unknown check."
        if prompt(f"Run {choice} in {row['project']}/{row['branch']}? y/n", "yn") != "y":
            return ""
        latest = find_current(row)
        if not latest or row["configured"] != latest["configured"]:
            return "Workspace or checks changed. Try again."
        return foreground(row, ["check", choice], choice)

    def setup_flags():
        return (["--manual"] if manual else []) + (["--contract"] if contract else [])

    def setup_preview(row):
        output = board_command(row, "factory", "onboard", "--json", *setup_flags())
        try:
            return json.loads(output)
        except ValueError:
            raise ValueError(output or "Cannot read project setup.")

    def automate(row):
        if not row.get("adapters") or row.get("mode") != "build":
            return "Configure automation in the local profile and begin a build task first."
        event = row.get("execution", {})
        if event and event["state"] != "ready":
            return "Inspect dev factory status. Resolve any issues before retrying from the CLI."
        action = "resume" if event else "run"
        plan = " → checks → ".join(row["adapters"])
        if prompt(f"Confirm {action} #{row['task']} · {row['branch']} · {plan}? y/n", "yn") != "y":
            return ""
        if not find_current(row):
            return "Workspace changed. Refresh the board."
        expected = [row["task"], row["branch"], row["head"], row["path"], row["recipe"], event.get("id")]
        return foreground(row, [action], action, dict(os.environ, DEV_FACTORY_RUN_EXPECT=json.dumps(expected)))

    def foreground(row, command, label, env=None):
        c.def_prog_mode()
        c.endwin()
        try:
            code = subprocess.call([*CLI, "factory", *command], cwd=row["path"], env=env)
            input("Press Enter to return to the board ")
            return f"{label} exited {code}"
        except KeyboardInterrupt:
            return "Interrupted. Inspect the workspace."
        finally:
            c.reset_prog_mode()
            screen.clearok(True)

    def read_key():
        try:
            return screen.get_wch()
        except c.error:
            return None

    all_rows, selected_id, query = [], None, ""
    setup_plan, manual, contract = None, False, False
    view, detail, scroll = "Summary", "", 0
    attention, notice, next_read = args.attention, "", 0
    pool = ThreadPoolExecutor(max_workers=1)
    pending = None
    try:
        while True:
            if pending and pending.done():
                try:
                    snapshot_rows = pending.result()
                    if view == "Summary":
                        all_rows = snapshot_rows
                except (OSError, ValueError, subprocess.SubprocessError) as exc:
                    notice = str(exc)
                pending = None
                next_read = time.monotonic() + 5
            if pending is None and time.monotonic() >= next_read and view == "Summary":
                pending = pool.submit(board_rows, args)
            loading = pending is not None
            rows = [r for r in all_rows if (not attention or r["attention"]) and
                    query.casefold() in " ".join(str(r.get(k,"")) for k in
                    ("project", "branch", "label", "tool", "agent", "goal", "kind", "attention")).casefold()]
            index = next((i for i,r in enumerate(rows) if r["window"] == selected_id), 0)
            row = rows[index] if rows else None
            if (row and row["window"]) != selected_id:
                selected_id, view, scroll = row and row["window"], "Summary", 0
            screen.timeout(150 if loading else 500)
            position = draw(rows, index, notice)
            key = read_key()
            if key is None or key == c.KEY_RESIZE:
                continue
            notice = ""
            if key in ("q", "\x03"):
                break
            if key in (c.KEY_NPAGE, c.KEY_PPAGE, "J", "K"):
                if isinstance(position, tuple):
                    offset, size = position
                    scroll = max(0, offset + {c.KEY_NPAGE: size, c.KEY_PPAGE: -size, "J": 1, "K": -1}[key])
                continue
            if view in ("Recent", "Local lanes", "Cached PRs"):
                if key in ("R", "\x1b"):
                    view, scroll = "Summary", 0
                continue
            if view == "Setup":
                if key in ("\x1b", "n"):
                    view, scroll = "Summary", 0
                    continue
                if key not in ("y", "m", "c") or not isinstance(position, tuple):
                    continue
            if key in ("w", "P") and not all_rows and not loading:
                local = {"repo": str(Path.cwd()), "path": str(Path.cwd())}
                detail = board_command(local, "factory", "lanes" if key == "w" else "follow")
                view, scroll = ("Local lanes" if key == "w" else "Cached PRs"), 0
                continue
            if key == "R":
                detail = recent_text(recent_tasks())
                view, scroll = "Recent", 0
                continue
            if key == "/":
                value = prompt("Filter")
                if value is not None:
                    query = value
            elif key == "!":
                attention = not attention
            elif key == "\x1b":
                query, attention = "", False
            elif key == "?":
                if view != "Help" and row:
                    detail = """NAVIGATE
j/k or arrows    Select a workspace
g/G              First or last
/                Filter by project, task, branch or tool
!                Only workspaces needing attention
Enter            Visit this tmux workspace
Space            Reload all projects
                 The summary shows changed lines since task start and any size limit,
                 and the latest report and account checks
Esc              Clear filters and return to summary

INSPECT
d                Diff since task start, otherwise HEAD
b                Compact task brief
R                Recent tasks including closed grids
w                All local worktrees and reuse holds
u                Preview reuse or controller handoff (local only)
P                Tracked PRs and closeout holds (cached)
f                Follow or refresh one PR from GitHub
p                Inspect PR via opt-in project guard
+                Add a local goal to the queue
t                View queue, press t again to take a goal
J/K or PgDn/Up   Scroll the right pane

ACT
n                One goal, then s send or l local only
N                Detailed task with playbook and risk
s                Send its brief to an agent
r                Request read-only review
o                Review project setup and save once for all worktrees
                 (in setup: y save, m manual, c add the delivery contract)
x                Confirm a local build, checks and fresh review, or resume
                 If held for a report, run dev factory report --check FILE first
h                Record a handoff
v                Run a configured check
q                Quit"""
                    view, scroll = "Help", 0
                    continue
            elif row:
                try:
                    if key in ("j", "k", c.KEY_DOWN, c.KEY_UP, "g", "G"):
                        index = 0 if key == "g" else len(rows)-1 if key == "G" else max(0, min(
                            len(rows)-1, index + (1 if key in ("j", c.KEY_DOWN) else -1)))
                        selected_id = rows[index]["window"]
                    elif key == "u":
                        detail = board_command(row, "factory", "reuse", "--dry-run")
                        view, scroll = "Reuse", 0
                        continue
                    elif key in ("w", "P"):
                        detail = board_command(row, "factory", "lanes" if key == "w" else "follow")
                        view, scroll = ("Lanes" if key == "w" else "Pull requests"), 0
                        continue
                    elif key in ("d", "b"):
                        new_view = "Diff" if key == "d" else "Brief"
                        if new_view != view:
                            detail = task_diff(row) if key == "d" else board_command(row, "factory", "brief")
                            view, scroll = new_view, 0
                            continue
                    elif key in ("\n", "\r", c.KEY_ENTER):
                        if not find_current(row):
                            notice = "Workspace changed. Select again."
                        else:
                            return row
                    elif key == "f":
                        number = prompt("Read GitHub PR number (Enter to refresh, Esc cancel)")
                        if number and re.fullmatch("[1-9][0-9]*", number) and find_current(row):
                            detail = board_command(row, "factory", "follow", number, "--refresh")
                            view, scroll = "Pull requests", 0
                            continue
                        if number:
                            notice = "Check the PR number and workspace."
                    elif key == "p":
                        if not row.get("guarded_merge"):
                            notice = "Enable guarded_merge in a trusted local profile first."
                        else:
                            pr = prompt("PR number")
                            if pr and re.fullmatch("[1-9][0-9]*", pr) and prompt(
                                    f"Run bin/guarded-merge {pr} --dry-run in {row['project']}? y/n", "yn") == "y":
                                if find_current(row):
                                    detail = board_command(row, "factory", "gate", pr)
                                    view, scroll = "PR guard", 0
                                    continue
                                notice = "Workspace changed. Retry."
                    elif key in ("+", "t"):
                        if row.get("owner") == "agent-grid" or row.get("harness"):
                            notice = "Use the existing Agent Grid or Harness queue."
                        elif key == "t" and view != "Queue":
                            detail = board_command(row, "factory", "queue")
                            view, scroll = "Queue", 0
                            continue
                        else:
                            value = prompt("Goal to queue" if key == "+" else "Take goal number")
                            if value and find_current(row):
                                if key == "+":
                                    notice = board_command(row, "factory", "queue", "--", value)
                                elif value.isdecimal():
                                    notice = board_command(row, "factory", "take", value)
                    elif key == "n":
                        notice = quick_task(row)
                    elif key == "N":
                        notice = new_task(row)
                    elif key == "h":
                        note = row["goal"] and prompt("Handoff")
                        if note:
                            notice = (board_command(row, "factory", "handoff", note) if find_current(row)
                                      else "The task changed. Check the workspace and retry.")
                        elif not row["goal"]:
                            notice = "Create a task with n first."
                    elif key in ("s", "r"):
                        notice = dispatch(row, key == "r")
                    elif key == "v":
                        notice = verify(row)
                    elif key == "y" and view == "Setup":
                        if not find_current(row):
                            notice = "Workspace changed. Preview setup again."
                        else:
                            notice = board_command(row, "factory", "onboard", "--approve",
                                                   setup_plan["approval"], *setup_flags())
                    elif key == "o" or (key == "x" and row.get("setup_needed")) or (key in ("m", "c") and view == "Setup"):
                        # o starts plain; m and c each add their option to the preview shown.
                        if key == "m":
                            manual = True
                        elif key == "c":
                            contract = True
                        else:
                            manual = contract = False
                        setup_plan = setup_preview(row)
                        if setup_plan["state"] == "configured":
                            notice = setup_text(setup_plan)
                        else:
                            view, detail, scroll = "Setup", setup_text(setup_plan), 0
                            continue
                    elif key == "x":
                        notice = automate(row)
                    elif key != " ":
                        continue
                    if key in ("n", "N", "+", "t", "s", "r", "h", "v", "x", "o", "y", "m", "c", " "):
                        # Never display a success message with the old selection
                        # or let a poll started before the action undo this refresh.
                        if pending:
                            pending.cancel()
                            pending = None
                        all_rows = board_rows(args)
                        next_read = time.monotonic() + 5
                except (OSError, ValueError, subprocess.SubprocessError) as exc:
                    notice = str(exc)
            view, scroll = "Summary", 0
    finally:
        pool.shutdown(wait=False, cancel_futures=True)


def main():
    if sys.version_info < (3, 9):
        raise ValueError("Python 3.9 or later is required.")
    p = parser()
    if len(sys.argv) == 1:
        p.print_help()
        return
    # Private bridge used by agent start after resolving the tmux workspace.
    request = sys.argv[2:] if sys.argv[1] == "__deliver" else None
    if request is not None and len(request) < 5:
        raise ValueError("Missing delivery target.")
    args = p.parse_args(["brief"] + (["--review"] if request[3] == "1" else [])) if request else p.parse_args()
    action = args.action
    if action == "board":
        return board(args)
    if action == "recent":
        items = recent_tasks()
        print(json.dumps(items) if args.json else recent_text(items))
        return
    root = Path(git("rev-parse", "--show-toplevel")).resolve()
    if action in ("run", "resume"):
        args.lane = [p.resolve() for p in args.lane]
    if action == "report":
        args.check = args.check.resolve()
    if action in ("retro", "managed") and args.ledger:
        if action == "managed" and not args.observe:
            raise ValueError("Use --ledger with managed --observe.")
        if action == "retro" and not args.merges:
            raise ValueError("Use --ledger with retro --merges.")
        args.ledger = args.ledger.absolute()
    if action == "follow" and args.import_file:
        args.import_file = args.import_file.absolute()
    os.chdir(root)
    common = Path(git("rev-parse", "--git-common-dir")).resolve()
    linked = Path(git("rev-parse", "--git-dir")).resolve() != common
    original_mask = os.umask(0o077)
    if action == "onboard" or (action == "run" and not profile_path(common).exists()):
        return onboard(args, root, common)
    if action == "managed":
        return managed(args, root, common, original_mask)
    if action == "lanes":
        return show_lanes(args, root, common)
    if action == "follow":
        return follow(args, state_directory(common))
    if action == "reuse" and args.disable:
        # Revocation must work even when the approved profile no longer parses.
        return reuse_lane(args, root, common, None, original_mask)
    context = project(args, root, common, linked)
    if context is None:
        return
    settings, guidance, missing = context
    if action == "reuse":
        return reuse_lane(args, root, common, settings, original_mask)
    if action == "gate":
        if not settings["guarded_merge"]:
            raise ValueError("Set guarded_merge to true in the trusted local profile first.")
        if args.pr < 1:
            raise ValueError("Expected a positive PR number.")
        # Never run the PR branch's copy or reimplement its CI/RCL decisions.
        primary = common.parent
        guard = primary / "bin/guarded-merge"
        if common.name != ".git" or not guard.is_file() or guard.resolve() != guard:
            raise ValueError("Expected bin/guarded-merge in the primary checkout.")
        return subprocess.call([str(guard), str(args.pr), "--dry-run"], cwd=primary, umask=original_mask)
    if settings["reuse_adapter"] and (request or action in ("queue", "take")):
        raise ValueError("Use the configured controller for assignments and dispatch.")
    if request and settings["owner"] == "agent-grid":
        raise ValueError("Agent Grid owns this workspace. Use the existing controller. No brief sent.")
    if action in ("queue", "take") and (settings["owner"] == "agent-grid" or settings["harness"]):
        raise ValueError("Use the existing Agent Grid or Harness queue. No local assignment created.")
    starting = action in ("begin", "take")
    if starting:
        args.mode = "review" if args.kind == "investigate" else args.mode or settings["mode"]

    def require_workspace():
        if settings["linked_only"] and not linked:
            raise ValueError("Use a provisioned linked worktree for builds and checks.")
        if missing:
            raise ValueError("Missing required files: " + ", ".join(missing))

    if action == "check" or (starting and args.mode != "review"):
        require_workspace()
    directory = state_directory(common)
    if action == "account":
        return account_check(directory, args, str(root), settings["contract"])
    read_only = action in ("status", "timeline", "history", "retro", "lessons", "brief") or (
        action == "practice" and not args.grade) or (
        action == "queue" and not args.goals and not args.stdin and args.drop is None)
    guard = workspace_lock(directory, str(root)) if starting or request or action == "check" else nullcontext()
    with guard, database(directory, read_only and not request) as db:
        if (starting or request or action == "check") and (claim := reuse_claim(db, root)):
            if claim["pending"]:
                raise ValueError("Interrupted handoff. Inspect dev factory reuse.")
            if "parked" in claim.keys() and claim["parked"]:
                raise ValueError("Lane parked. Use dev factory reuse --reset to begin the next task.")
        if action in ("run", "resume"):
            return schedule(args, db, directory, common, root, original_mask)
        if action == "queue":
            return queue_goals(db, args)
        if action in ("lessons", "practice", "promote", "retire"):
            return learning(db, args)
        if action == "retro":
            return retrospective(db, args)
        branch = branch_name()
        workspace = str(root)
        if action == "history":
            for row in db.execute("SELECT id,branch,goal FROM tasks WHERE workspace=? ORDER BY id DESC", (workspace,)):
                print(f"#{row[0]}  {row[1]}  {row[2]}")
            return
        if starting:
            db.execute("BEGIN IMMEDIATE")
            if action == "take":
                item = db.execute("SELECT goal FROM queue WHERE id=?", (args.id,)).fetchone()
                if not item:
                    raise ValueError("No such queued goal.")
                args.goal = item[0]
                db.execute("DELETE FROM queue WHERE id=?", (args.id,))
            if args.accept is None:
                args.accept = args.goal
        task = db.execute("SELECT * FROM tasks WHERE workspace=? AND branch=? ORDER BY id DESC LIMIT 1",
                          (workspace, branch)).fetchone()
        if starting:
            if task and not args.new:
                raise ValueError("Task already active. Use --new to archive it and start another.")
            if not args.goal.strip() or not args.accept.strip():
                raise ValueError("Goal and acceptance must be nonempty.")
            record = db.execute("INSERT INTO tasks(workspace,branch,goal,acceptance,mode,risk,base,kind) VALUES(?,?,?,?,?,?,?,?)",
                                (workspace, branch, args.goal, args.accept, args.mode, args.risk, git("rev-parse", "HEAD"), args.kind))
            print(f"Task {record.lastrowid} · {args.mode} · {args.goal}")
            return
        if action == "brief" and args.task is not None:
            task = db.execute("SELECT * FROM tasks WHERE workspace=? AND branch=? AND id=?",
                              (workspace, branch, args.task)).fetchone()
        if action == "report":
            return report_check(db, args, task, settings["contract"])
        if not task:
            if action == "status":
                print('{"task": null}' if args.json else "No active task.")
                return
            raise ValueError("No matching task on this branch. Use dev factory begin.")
        if action == "timeline":
            events = []
            if last_step(db, task["id"]):
                events = [dict(r) for r in db.execute("SELECT * FROM execution WHERE task=? ORDER BY id", (task["id"],))]
            if args.json:
                print(json.dumps(events))
            else:
                for event in events:
                    when = time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(event["recorded"]))
                    print(when, safe_line("{step} · {state} {runner} {detail}".format(**event)).strip())
            return
        if action == "handoff":
            if not args.note.strip():
                raise ValueError("Write a handoff note.")
            db.execute("INSERT INTO notes VALUES(?,?)", (task["id"], args.note))
            print(f"Handoff saved for task {task['id']}.")
            return
        if action == "learn":
            if not args.lesson.strip() or not args.exercise.strip():
                raise ValueError("Both a lesson and a practice question are required.")
            if args.scope is not None and not re.fullmatch(r"\w{1,64}", args.scope):
                raise ValueError("Lesson scope must be one word or a playbook kind.")
            record = db.execute("INSERT INTO lessons(task,lesson,exercise,scope) VALUES(?,?,?,?)",
                                (task["id"], args.lesson, args.exercise, args.scope.casefold() if args.scope else None))
            print(f"Candidate lesson {record.lastrowid}. Review before promoting.")
            return
        if action == "check":
            return run_check(db, args, task, settings["checks"], original_mask)
        report = evidence(db, task, settings["checks"])
        if action == "status":
            pulls = branch_pulls(db, root, branch, report["head"], report["dirty"])
            if pulls:
                report["pulls"] = pulls
            report["execution"] = execution_status(db, task, settings)
            report["size"] = safe_size(task["workspace"], task["base"], settings["contract"],
                                       report["head"], report["dirty"])
            report["report"] = last_report(db, task["id"], settings["contract"])
            report["account"] = last_account(db, task["id"], settings["contract"])
            if args.json:
                print(json.dumps(report))
            else:
                print(f"#{task['id']}  {task['mode']}  {task['goal']}")
                print(branch, report["head"][:10], "dirty" if report["dirty"] else "clean")
                for item in pulls:
                    print(follow_text(item))
                if report["execution"]:
                    print(safe_line("Automation {step} · {state} {detail}".format(**report["execution"])))
                if report["delivery"]:
                    print("Brief", report["delivery"]["state"], "·", report["delivery"]["tool"])
                for name, result in report["results"].items():
                    print(f"  {name}  {result}")
                if report["size"]:
                    print(size_text(report["size"], task["base"]))
                if last := report["report"]:
                    print(report_text(last),
                          "·", time.strftime("%Y-%m-%d %H:%M", time.localtime(last["recorded"])))
                if last := report["account"]:
                    print(account_text(last))
                if report["handoffs"]:
                    print(report["handoffs"][-1])
            return
        if task["mode"] != "review" and not args.review:
            require_workspace()
        task = {"kind": "general", **dict(task)}
        mode = "review" if args.review else task["mode"]
        selected, skipped, size = lesson_selection(db, task, mode == "review", args.full)
        # Compare histories under the same lesson budget. An oversized lesson
        # must never slip back in just because the omission notice costs bytes.
        history = render(db, task, report, guidance, settings, args.review, True, lessons=selected)
        text = history
        if not args.full:
            compact = render(db, task, report, guidance, settings, args.review, lessons=selected)
            if len(compact.encode()) < len(history.encode()):
                text = compact
        if request:
            check_stack(db, task["id"], root)
            if last_step(db, task["id"]):
                raise ValueError("Task already scheduled. Inspect factory status before starting another task.")
            expected = os.environ.pop("DEV_FACTORY_EXPECT", "")
            if expected and json.loads(expected) != [task["id"], branch, report["head"], workspace]:
                raise ValueError("Task or workspace changed after confirmation. No brief sent.")
            return deliver(db, directory, task, report["head"], text, request, original_mask)
        if args.stats:
            contract = brief_contract(settings, mode)
            section = contract_text(contract, task, mode) if contract else ""
            complete = history
            if "budget" in skipped.values():
                complete = render(db, task, report, guidance, settings, args.review, True)
            kept_notes = 0 if mode == "review" else len(report["handoffs"]) if text == history else min(1, len(report["handoffs"]))
            print(json.dumps(dict(bytes=len(text.encode())+1, full_bytes=len(complete.encode())+1,
                                  included_lessons=list(selected), omitted_lessons=skipped, lesson_bytes=size,
                                  contract_bytes=len(section.encode()),
                                  omitted_checks=0 if text == history else len(report["checks"])-len({r["name"] for r in report["checks"]}),
                                  omitted_handoffs=len(report["handoffs"])-kept_notes)))
            return
        if args.save:
            print(save_brief(directory, text))
        else:
            print(text)


try:
    sys.exit(main())
except KeyboardInterrupt:
    sys.exit(130)
except (ValueError, OSError, sqlite3.Error, subprocess.SubprocessError) as exc:
    sys.exit(f"dev factory: {exc}")
DEV_FACTORY_PY
}

# Dev session manager
# Usage: dev <command> [args]
dev() {
    local cmd="$1"
    local box_width=56
    local RED GREEN YELLOW BLUE NC
    _dev_set_colors

    case "$cmd" in
        help|h|-h|--help)
            local title="Dev session manager"
            local centered_title=$(_dev_center_text "$title" "$box_width")

            echo -e "${GREEN}╔$(printf '═%.0s' {1..56})╗${NC}"
            echo -e "${GREEN}║${NC}${centered_title}${GREEN}║${NC}"
            echo -e "${GREEN}╚$(printf '═%.0s' {1..56})╝${NC}"

            _dev_show_prerequisites

            echo -e "${YELLOW}Commands:${NC}"
            echo -e "  ${BLUE}dev <name>${NC}         Create or attach to a dev session"
            echo -e "  ${BLUE}dev attach <name>${NC}  Attach to an existing dev session"
            echo -e "  ${BLUE}dev ls${NC}             List all dev sessions"
            echo -e "  ${BLUE}dev ls --all${NC}       ...and the popup sessions under each"
            echo -e "  ${BLUE}dev kill <name>${NC}    Kill a dev session and its popups"
            echo -e "  ${BLUE}dev clean${NC}          Remove popups whose session is gone"
            echo -e "  ${BLUE}dev${NC}                In a git repo: same as dev grid"
            echo -e "  ${BLUE}dev config list${NC}    Settings, and where each comes from"
            echo -e "  ${BLUE}dev config set <k> <v>${NC}  Change a setting (also: get <k>, unset <k>, path)"
            echo -e "  ${BLUE}dev board${NC}          All open grids, task diffs and checks (--attention --once --json)"
            echo -e "  ${BLUE}dev factory onboard${NC} Review one-time project setup (--preview, --manual or --contract)"
            echo -e "  ${BLUE}dev factory report --check <f>${NC} Check a lane report against the delivery contract (--json)"
            echo -e "  ${BLUE}dev factory account${NC}          Check the signed-in GitHub login before a gh write (--json)"
            echo -e "  ${BLUE}dev factory reuse${NC}            Preview a handoff (--enable, --watch, --next, --disable)"
            echo -e "  ${BLUE}dev factory reuse --reset${NC}    Take the next goal on a fresh branch, or --park to wait"
            echo -e "  ${BLUE}dev factory reuse --stack ID${NC} Branch a queued goal here, or --resume TASK to switch back"
            echo -e "  ${BLUE}dev factory managed${NC}          Inspect Agent Grid handoffs (--approve TOKEN, --once, --watch)"
            echo -e "  ${BLUE}dev factory managed --observe${NC} Read Allocator One status once (optional --ledger FILE)"
            echo -e "  ${BLUE}dev factory lanes${NC}            Inspect worktrees and reuse holds (--json)"
            echo -e "  ${BLUE}dev factory follow <PR>${NC}      Read cached PR evidence (--refresh or --import FILE)"
            echo -e "  ${BLUE}dev factory retro --merges${NC}   Show outstanding QA and retros for tracked merges"
            echo -e "  ${BLUE}dev factory --help${NC}  Queue tasks, run checks, resume work and review results"
            echo -e "  ${BLUE}dev agent status${NC}   Each tab's agent (working, idle, waiting, dead) and conversation (--json)"
            echo -e "                     --lanes shows tool, HEAD and tracking counts; --attention filters actionable tabs"
            echo -e "  ${BLUE}dev agent start <t>${NC} Start tab t's agent (--cmd <tool>, --factory [--review] [--resend], -- <flags>)"
            echo -e "  ${BLUE}dev agent send <t>${NC}  Brief tab t's agent and confirm it arrived (never into an open question)"
            echo -e "  ${BLUE}dev agent watch${NC}    One line per agent change (--notify --json --for <s>)"
            echo -e "  ${BLUE}dev agent reset <t>${NC} Tab t's next agent starts a new conversation, flags cleared (--cmd <tool> --force)"
            echo -e "  ${BLUE}dev agent reset coordinator${NC} The coordinator's next start is a new conversation (--force)"
            echo -e "  ${BLUE}dev agent history <t>${NC} Tab t's conversations, newest first, each with its claude --resume"
            echo -e "  ${BLUE}dev agent resume <t>${NC} Tab t goes back to an earlier conversation and keeps it ([id] --force)"
            echo -e "  ${BLUE}dev agent switch <t>${NC} Switch tab t's AI tool (${(j: / :)_DEV_AI_TOOLS})"
            echo -e "  ${BLUE}dev agent dashboard${NC} The prefix O dashboard, in this terminal"
            echo -e "  ${BLUE}dev grid${NC}           One tab per git worktree of this repo"
            echo -e "                     (--filter <text>  --limit <1-9>  --session <name>)"
            echo -e "  ${BLUE}dev grid status${NC}    Each tab's branch and changes"
            echo -e "  ${BLUE}dev grid add <br>${NC}  New worktree for a branch, as a new tab"
            echo -e "  ${BLUE}dev grid close <t>${NC}  Close tab t and its popups; keep its worktree"
            echo -e "  ${BLUE}dev grid remove <t>${NC} Delete tab t's worktree, close the tab (asks first)"
            echo -e "  ${BLUE}dev grid sync${NC}      Add tabs for new worktrees (--dry-run)"
            echo -e "  ${BLUE}dev grid prune${NC}     Remove tabs of removed worktrees (--dry-run, --force)"
            echo -e "  ${BLUE}dev grid kill${NC}      Close the grid and its popups (--fresh --force --dry-run)"
            echo -e "  ${BLUE}dev reload${NC}         Reload popup keybindings"
            echo -e "  ${BLUE}dev help${NC}           Show this help"
            echo -e "  ${BLUE}dev tmux${NC}           Show tmux commands reference"
            echo -e "  ${BLUE}dev version${NC}        Show version"
            echo ""
            echo -e "Reserved names (not usable as session names): ${DEV_RESERVED_NAMES[*]}"
            echo -e "${BLUE}Tip: 'dev attach <name>' reaches a session whose name is one of these${NC}"
            echo ""
            echo -e "${YELLOW}Examples:${NC}"
            echo -e "  ${BLUE}dev myproject${NC}      Create 'dev-myproject' session"
            echo -e "  ${BLUE}dev 1${NC}              Create 'dev-1' session"
            echo -e "  ${BLUE}dev attach 1${NC}       Attach to 'dev-1'"
            echo -e "  ${BLUE}dev kill 1${NC}         Kill 'dev-1'"
            echo ""
            local -a windows=(${(f)"$(_dev_window_names 2>/dev/null)"})
            local layout="" i
            for (( i = 1; i <= ${#windows}; i++ )); do
                layout+="  ${i}. ${windows[i]}"
            done
            echo -e "${YELLOW}'dev <name>' windows (all start at $(_dev_cfg home_dir); set DEV_WINDOWS to change):${NC}"
            echo -e "${layout}"
            echo ""
            echo -e "${YELLOW}Popup keybindings (inside tmux):${NC}"
            local conflicts="$(_dev_text_get -g @dev_key_conflicts)" setting k label held
            for setting label in key_agent "AI assistant ($(_dev_cfg ai_cmd))" \
                    key_agent_switch "Switch this tab's AI tool (${(j: / :)_DEV_AI_TOOLS})" key_kb "Kanban board (kb)" \
                    key_git "Git UI (lazygit)" key_term "Terminal (shell)" key_new "New branch as a grid tab" \
                    key_coordinator "Grid coordinator agent" key_overview "Dashboard: every tab, its agent's state" key_factory "Factory board across projects" \
                    key_remove "Remove this tab's worktree (asks first)" \
                    key_close "Close this tab, keep its worktree"; do
                k="$(_dev_cfg "$setting")"
                held=""
                [[ ";${conflicts};" == *";${k}="* ]] && held="${${conflicts#*${k}=}%%;*}"
                if [[ -n "$held" ]]; then
                    printf "  ${BLUE}%-17s${NC} %s ${YELLOW}(not bound: taken by %s; dev config set %s <key>)${NC}\n" "Prefix ${k}" "$label" "$held" "$setting"
                else
                    printf "  ${BLUE}%-17s${NC} %s\n" "Prefix ${k}" "$label"
                fi
            done
            printf "  ${BLUE}%-17s${NC} %s\n" "Prefix 1-9" "Tab N; inside an agent or the coordinator, tab N's agent"
            echo ""
            ;;

        version|v|-v|--version)
            echo -e "Dev session manager ${GREEN}v${DEV_VERSION}${NC}"
            echo -e "https://github.com/jeryldev/dev-session-manager"
            ;;

        ls|list)
            if ! _dev_check_tmux; then
                return 1
            fi

            echo -e "${GREEN}Active dev sessions:${NC}"
            local sessions=$(tmux list-sessions 2>/dev/null | grep "^${DEV_SESSION_PREFIX}")
            if [[ "$2" == "--all" ]]; then
                local orphan_rows=$(_dev_orphan_popups)
                if [[ -n "$orphan_rows" ]]; then
                    echo -e "${YELLOW}Orphaned popups (parent gone, 'dev clean' removes them):${NC}"
                    local id parent name
                    while IFS='|' read -r id parent name; do
                        echo "  $name"
                    done <<< "$orphan_rows"
                    echo ""
                fi
            fi
            if [ -z "$sessions" ]; then
                echo -e "  ${YELLOW}No dev sessions found${NC}"
            else
                # Declared outside the loop: zsh prints `name=value` when a
                # second `local name` runs on a name that is already local.
                local popup_id
                while IFS= read -r line; do
                    echo "  ${line#${DEV_SESSION_PREFIX}}"
                    if [[ "$2" == "--all" ]]; then
                        for popup_id in ${(f)"$(_dev_popup_descendants "$(tmux display-message -p -t "=${line%%:*}:" '#{session_id}')")"}; do
                            echo "    ↳ $(tmux display-message -p -t "$popup_id" '#{session_name}')"
                        done
                    fi
                done <<< "$sessions"
                echo ""
                echo -e "${BLUE}Tip: Use 'dev attach <name>' to attach or 'dev kill <name>' to kill${NC}"
            fi
            ;;

        attach|a)
            if ! _dev_check_tmux; then
                return 1
            fi

            if [ -z "$2" ]; then
                echo -e "${RED}Usage: dev attach <name>${NC}"
                echo -e "${YELLOW}Example: dev attach myproject${NC}"
                return 1
            fi

            if ! _dev_validate_name "$2"; then
                return 1
            fi

            local session_name=$(_dev_normalize_session_name "$2")
            local display_name=$(_dev_display_name "$session_name")

            if tmux has-session -t "=${session_name}" 2>/dev/null; then
                _dev_attach_session "$session_name" "Attaching to: ${display_name}"
            else
                _dev_session_not_found "$display_name"
            fi
            ;;

        kill|k)
            if ! _dev_check_tmux; then
                return 1
            fi

            if [ -z "$2" ]; then
                echo -e "${RED}Usage: dev kill <name>${NC}"
                echo -e "${YELLOW}Example: dev kill myproject${NC}"
                return 1
            fi

            if ! _dev_validate_name "$2"; then
                return 1
            fi

            local session_name=$(_dev_normalize_session_name "$2")
            local display_name=$(_dev_display_name "$session_name")

            if tmux has-session -t "=${session_name}" 2>/dev/null; then
                # The trailing ':' matters: display-message takes a pane target,
                # where a bare '=name' resolves to nothing, silently.
                # Popups first, by id: the session-closed hook would race us
                # for them otherwise, and a leaked popup's name may not be
                # targetable at all.
                local session_id=$(tmux display-message -p -t "=${session_name}:" '#{session_id}')
                local -a popups=(${(f)"$(_dev_popup_descendants "$session_id")"})
                _dev_kill_session_tree "$session_id" "${popups[@]}"
                if (( ${#popups} )); then
                    echo -e "${GREEN}✓ Killed session: ${display_name} (and $(_dev_plural ${#popups} popup))${NC}"
                else
                    echo -e "${GREEN}✓ Killed session: ${display_name}${NC}"
                fi
                if [[ -n "$REPLY" ]]; then
                    tmux kill-session -t "$REPLY"
                fi
            else
                _dev_session_not_found "$display_name"
            fi
            ;;

        grid)
            if ! _dev_check_tmux; then
                return 1
            fi
            case "$2" in
                ""|--*) shift; _dev_grid_build "$@" ;;
                status) _dev_grid_status ;;
                sync) shift 2; _dev_grid_sync "$@" ;;
                prune) shift 2; _dev_grid_prune "$@" ;;
                kill) shift 2; _dev_grid_kill "$@" ;;
                close|remove)
                    local grid_fn="_dev_grid_$2"
                    shift 2
                    if [[ "$1" == --pane && "$#" -eq 2 ]]; then
                        _dev_grid_key_prompt "$grid_fn" "$@"
                    else
                        "$grid_fn" "$@"
                    fi
                    ;;
                add) _dev_grid_add "$3" ;;
                *)
                    echo -e "${RED}Unknown grid command: $2${NC}"
                    echo -e "${YELLOW}Usage: dev grid [status | add <branch> | close [<tab>] | remove [<tab>] | sync | prune | kill] [--dry-run]${NC}"
                    return 1
                    ;;
            esac
            ;;

        board)
            shift
            _dev_factory board "$@"
            ;;

        factory)
            shift
            _dev_factory "$@"
            ;;

        config)
            _dev_config "$2" "$3" "$4"
            ;;

        agent)
            if ! _dev_check_tmux; then
                return 1
            fi
            case "$2" in
                start) shift 2; _dev_agent_start "$@" ;;
                reset) shift 2; _dev_agent_reset "$@" ;;
                history) shift 2; _dev_agent_history "$@" ;;
                resume) shift 2; _dev_agent_resume "$@" ;;
                switch) shift 2; _dev_agent_switch "$@" ;;
                send) shift 2; _dev_agent_send "$@" ;;
                status) shift 2; _dev_agent_status "$@" ;;
                watch) shift 2; _dev_agent_watch "$@" ;;
                overview|dashboard)
                    local here="${TMUX_PANE:-$(tmux display-message -p '#{pane_id}' 2>/dev/null)}"
                    _dev_dashboard "$here" "$(tmux display-message -p '#{client_name}' 2>/dev/null)"
                    ;;
                *)
                    echo -e "${RED}Usage: dev agent start|send|status|watch|reset|history|resume|switch|dashboard ...${NC}"
                    return 1
                    ;;
            esac
            ;;

        # Keys run these through run-shell, and tmux shows a non-zero exit as
        # "... returned 1" over the user's window; the message already said why.
        __coordinator)
            _dev_coordinator "$2" "$3" || true
            ;;

        # __overview: what 3.0.0's prefix O ran, until the key is rebound.
        __dashboard|__overview)
            _dev_dashboard "$2" "$3" || true
            ;;

        __board)
            local -x DEV_BOARD_CLIENT="$2"
            _dev_factory board
            ;;
        __board_rows) _dev_board_rows "$2" "$3" ;;
        __factory_start)
            local factory_window="$2" factory_stamp="$3" factory_branch="$4" factory_head="$5" factory_typing=0
            shift 5
            _dev_agent_start "$@" && return 0
            (( factory_typing )) && return 1
            return 76
            ;;
        __dialog) shift; _dev_dialog "$@" ;;

        # A popup key pressed inside another dev popup, and what opens after.
        __hop) _dev_hop "$2" "$3" "$4" || true ;;
        __popup) _dev_popup_open "$2" "$3" "$4" ;;

        # What prefix 1-9 runs inside an agent popup or the coordinator.
        __switch)
            _dev_switch_agent "$2" "$3" "$4" || true
            ;;

        __in)
            _dev_popup_in "$2" "$3"
            ;;

        __agent)
            # What the agent popup runs; not a user command.
            _dev_agent_exec "$2"
            ;;

        clean)
            if ! _dev_check_tmux; then
                return 1
            fi
            local dry_run=0
            [[ "$2" == "--dry-run" ]] && dry_run=1

            local orphan_rows=$(_dev_orphan_popups)
            local -a doomed
            local id parent name
            if [[ -n "$orphan_rows" ]]; then
                while IFS='|' read -r id parent name; do
                    doomed+=("$id" ${(f)"$(_dev_popup_descendants "$id")"})
                done <<< "$orphan_rows"
            fi

            if (( ! ${#doomed} )); then
                echo -e "${GREEN}✓ No orphaned popups${NC}"
            elif (( dry_run )); then
                echo -e "${YELLOW}Would remove $(_dev_plural ${#doomed} "orphaned popup"):${NC}"
                for id in "${doomed[@]}"; do
                    echo "  $(tmux display-message -p -t "$id" '#{session_name}')"
                done
            else
                for id in "${doomed[@]}"; do
                    tmux kill-session -t "$id" 2>/dev/null
                done
                echo -e "${GREEN}✓ Removed $(_dev_plural ${#doomed} "orphaned popup")${NC}"
            fi

            # Unstamped popups from before v2.4 are only ours by name, and a
            # name is not proof: report them, never kill them.
            local legacy_rows=$(tmux list-sessions -F '#{session_id}|#{@dev_parent}|#{session_name}' 2>/dev/null |
                grep -E '^[^|]*\|\|(ai|kb|lg|term)-')
            if [[ -n "$legacy_rows" ]]; then
                echo ""
                echo -e "${YELLOW}Popup sessions from before v2.4 (not removed; they carry no owner stamp):${NC}"
                while IFS='|' read -r id parent name; do
                    echo "  $name    tmux kill-session -t '$id'"
                done <<< "$legacy_rows"
            fi
            ;;

        reload)
            if ! tmux list-sessions &>/dev/null; then
                echo -e "${YELLOW}No active tmux server. Start a session first.${NC}"
                return 1
            fi
            echo -e "${BLUE}Reloading dev configuration...${NC}"
            if _dev_setup_popup_keybindings force; then
                echo -e "${GREEN}✓ Popup keybindings updated${NC}"
                _dev_has_command kb || echo -e "${YELLOW}  kb is not installed, so prefix $(_dev_cfg key_kb) is not bound${NC}"
                _dev_has_command lazygit || echo -e "${YELLOW}  lazygit is not installed, so prefix $(_dev_cfg key_git) is not bound${NC}"
            else
                echo -e "${YELLOW}⚠ Some keybindings were skipped${NC}"
            fi
            ;;

        tmux|t)
            local title="Tmux commands reference"
            local centered_title=$(_dev_center_text "$title" "$box_width")

            echo -e "${GREEN}╔$(printf '═%.0s' {1..56})╗${NC}"
            echo -e "${GREEN}║${NC}${centered_title}${GREEN}║${NC}"
            echo -e "${GREEN}╚$(printf '═%.0s' {1..56})╝${NC}"
            echo ""
            echo -e "${YELLOW}Note: These examples use Ctrl+b as the prefix (default).${NC}"
            echo -e "${YELLOW}Your prefix may differ. Check with: tmux show-option -g prefix${NC}"
            echo ""
            echo -e "${YELLOW}Detach and exit:${NC}"
            echo -e "  ${BLUE}Prefix d${NC}          ${GREEN}Detach${NC} from session (keeps running)"
            echo -e "  ${BLUE}exit${NC}              ${RED}Exit${NC} shell (closes pane/window)"
            echo -e "  ${BLUE}dev kill <name>${NC}   ${RED}Kill${NC} entire session"
            echo ""
            echo -e "${YELLOW}Window navigation:${NC}"
            echo -e "  ${BLUE}Prefix n${NC}          Next window"
            echo -e "  ${BLUE}Prefix p${NC}          Previous window"
            echo -e "  ${BLUE}Prefix 0-9${NC}        Jump to window number"
            echo -e "  ${BLUE}Prefix w${NC}          Show window list"
            echo ""
            echo -e "${YELLOW}Window management:${NC}"
            echo -e "  ${BLUE}Prefix c${NC}          Create new window"
            echo -e "  ${BLUE}Prefix ,${NC}          Rename current window"
            echo -e "  ${BLUE}Prefix &${NC}          Kill current window"
            echo ""
            echo -e "${YELLOW}Pane splits:${NC}"
            echo -e "  ${BLUE}Prefix %${NC}          Split vertically (side by side)"
            echo -e "  ${BLUE}Prefix \"${NC}         Split horizontally (top/bottom)"
            echo -e "  ${BLUE}Prefix z${NC}          Toggle pane zoom (fullscreen)"
            echo -e "  ${BLUE}Prefix x${NC}          Close current pane"
            echo ""
            echo -e "${YELLOW}Pane navigation:${NC}"
            echo -e "  ${BLUE}Prefix arrow${NC}      Navigate with arrow keys"
            echo -e "  ${BLUE}Prefix o${NC}          Cycle through panes"
            echo ""
            echo -e "${YELLOW}Copy mode (scrollback):${NC}"
            echo -e "  ${BLUE}Prefix [${NC}          Enter copy mode"
            echo -e "  ${BLUE}q${NC}                 Exit copy mode"
            echo ""
            echo -e "${YELLOW}Session management:${NC}"
            echo -e "  ${BLUE}Prefix \$${NC}         Rename session"
            echo -e "  ${BLUE}Prefix s${NC}          Show all sessions"
            echo -e "  ${BLUE}Prefix (${NC}          Switch to previous session"
            echo -e "  ${BLUE}Prefix )${NC}          Switch to next session"
            echo ""
            echo -e "${YELLOW}Dev popups and grid keys (default keys; dev help shows yours):${NC}"
            echo -e "  ${BLUE}Prefix a${NC}          AI assistant popup (prefix d hides it; /exit stops it)"
            echo -e "  ${BLUE}Prefix A${NC}          Switch this tab's AI tool (${(j: / :)_DEV_AI_TOOLS})"
            echo -e "  ${BLUE}Prefix k${NC}          Kanban board popup"
            echo -e "  ${BLUE}Prefix g${NC}          Git UI popup"
            echo -e "  ${BLUE}Prefix j${NC}          Terminal popup"
            echo -e "  ${BLUE}Prefix 1-9${NC}        Tab N; inside an agent popup, tab N's agent"
            echo -e "  ${BLUE}Prefix N${NC}          New branch as a grid tab"
            echo -e "  ${BLUE}Prefix X${NC}          Remove this tab's worktree (asks first)"
            echo -e "  ${BLUE}Prefix W${NC}          Close this tab, keep its worktree"
            echo -e "  ${BLUE}Prefix S${NC}          The grid's coordinator agent"
            echo -e "  ${BLUE}Prefix O${NC}          Dashboard: the grid as a tree of its agents"
            echo -e "  ${BLUE}Prefix F${NC}          Factory board (o for setup, n for a task, x to run or resume)"
            echo ""
            echo -e "${GREEN}Quick reference:${NC}"
            echo -e "  ${BLUE}Detach${NC} = Prefix d (session stays alive, can reattach)"
            echo -e "  ${BLUE}Exit${NC}   = type 'exit' (closes current pane/window)"
            echo -e "  ${BLUE}Kill${NC}   = dev kill <name> (destroys entire session)"
            echo ""
            ;;

        "")
            # Inside a repo the shortest command opens its grid.
            if _dev_repo_root &>/dev/null; then
                _dev_check_tmux || return 1
                _dev_grid_build
                return
            fi
            echo -e "${RED}Usage: dev <command> [args]${NC}"
            echo -e "${YELLOW}Run 'dev help' for more information${NC}"
            echo -e "${YELLOW}Run 'dev' alone inside a git repo to open its grid${NC}"
            return 1
            ;;

        *)
            # Check tmux before creating session
            if ! _dev_check_tmux; then
                return 1
            fi

            # Create or attach to session
            if ! _dev_validate_name "$1"; then
                return 1
            fi

            local -a windows
            windows=(${(f)"$(_dev_window_names)"}) || return 1

            local session_name=$(_dev_normalize_session_name "$1")
            local display_name=$(_dev_display_name "$session_name")

            # Check if session already exists
            if tmux has-session -t "=${session_name}" 2>/dev/null; then
                if [[ ! -t 0 ]]; then
                    echo -e "${RED}Error: Session '${display_name}' already exists (non-interactive, cannot prompt)${NC}"
                    return 1
                fi
                echo -e "${YELLOW}⚠ Session '${display_name}' already exists!${NC}"
                echo -ne "${GREEN}Attach to it? (y/n) ${NC}"
                read -r choice
                case "$choice" in
                    y|Y)
                        _dev_attach_session "$session_name" "Attaching to: ${display_name}"
                        ;;
                    *)
                        echo -e "${RED}Operation cancelled${NC}"
                        echo -e "${BLUE}Tip: Use 'dev kill $1' to kill the session${NC}"
                        ;;
                esac
                return 0
            fi

            # Create new session
            echo -e "${GREEN}Creating session: ${display_name}${NC}"

            local home_dir="$(_dev_cfg home_dir)"
            tmux new-session -d -s "$session_name" -n "${windows[1]}" -c "$home_dir"
            _dev_number_from_one "$session_name"
            local i
            for (( i = 2; i <= ${#windows}; i++ )); do
                tmux new-window -t "=${session_name}:${i}" -n "${windows[i]}" -c "$home_dir"
            done
            tmux select-window -t "=${session_name}:1"

            _dev_attach_session "$session_name" "Created $(_dev_plural ${#windows} window), starting at ${windows[1]}"
            ;;
    esac
}

_dev_validate_ai_cmd() {
    local ai_cmd="$(_dev_cfg ai_cmd)"
    if [[ "$ai_cmd" == *" "* ]]; then
        echo -e "${RED}Error: DEV_AI_CMD cannot contain spaces ('${ai_cmd}'); put flags in DEV_AI_ARGS${NC}"
        return 1
    fi
    if ! _dev_ai_cmd_ok "$ai_cmd"; then
        echo -e "${RED}Error: DEV_AI_CMD is a command name or path, not '${ai_cmd}'${NC}"
        return 1
    fi
    return 0
}

# The popup key's name for the pane it is pressed in: the tab's workspace id
# in a grid, else the session, window index and window name.
_dev_popup_key_format() {
    local slug='[^a-zA-Z0-9_-]/-/'
    print -r -- '#{?#{@dev_ws_id},#{@dev_ws_id},#{s/'"${slug}"':session_name}-#{window_index}-#{s/'"${slug}"':window_name}}'
}

# The shell script a popup key runs. tmux expands its #{...} formats at key
# press time, then hands it to sh.
#
# The popup's key is the window's workspace id when it has one (grid tabs, and
# popups, which inherit it), so renaming the tab or cd-ing elsewhere reaches
# the same popup and a popup opened inside a popup is not nested. Otherwise it
# is session-index-window, both names slugged there, not here: they are only
# known at key press, and tmux keeps ':' and '.' in a session name but cannot
# target one that has them. Every value spliced in is slug-safe or an id.
#
# The new popup is stamped in the tmux command that creates it: with its
# parent's session id (`prefix $` renames sessions; an id survives that), its
# key, and the pane its workspace started from, so dev can find the workspace
# again without copying paths through sh. The id is single-quoted because sh
# reads `$1` as a positional parameter. '=' makes every lookup exact: tmux
# otherwise prefix-matches, and term-x-0-edit would find term-x-0-edit2.
#
# Pass "nodisplay" as the fourth argument to create the popup's session
# without showing it: `dev agent start` makes exactly what the key would.
# The popup starts through `dev __in <pane id>`, which reads the pane's
# directory from tmux as data and changes to it: a directory name never passes
# through sh (a repo can name one `x$(cmd)` via .dev-grid) or through tmux's
# format expansion (`#S` in a -c path became the session name).
_dev_popup_script() {
    local prefix="$1" cmd="$2" suffix="${3:+-$3}" display="${4:-display}"
    local key="$(_dev_popup_key_format)"
    local origin='#{?#{@dev_origin},#{@dev_origin},#{pane_id}}'
    # An agent is found by its marks, not its name: a tab keeps the agent it
    # has when ai_cmd (part of the name) changes, rather than gaining a second.
    local find=""
    if [[ "$prefix" == ai ]]; then
        suffix='-#{?#{@dev_ai_cmd},#{s/[^a-zA-Z0-9_-]/-/:@dev_ai_cmd},'"${3}"'}'
        find='FOUND="$(tmux list-windows -a -F "##{@dev_popup_kind}|##{@dev_ws_id}|##{session_name}" | awk -F"|" -v k="'"${key}"'" '"'"'$1 == "ai" && $2 == k { print $3; exit }'"'"')"; [ -n "$FOUND" ] && SESSION="$FOUND"; '
    fi
    local create='SESSION="'"${prefix}-${key}${suffix}"'"; '"${find}"'tmux has-session -t "=$SESSION" 2>/dev/null || tmux new-session -d -s "$SESSION" "zsh '"${(qq)DEV_SCRIPT}"' __in #{pane_id} '"${(qq)cmd}"'" \; set-option -t "=$SESSION:" @dev_parent '"'"'#{session_id}'"'"' \; set-option -w -t "=$SESSION:" @dev_ws_id "'"${key}"'" \; set-option -w -t "=$SESSION:" @dev_origin "'"${origin}"'" \; set-option -w -t "=$SESSION:" @dev_popup_kind "'"${prefix}"'"'
    # Pressed inside the very popup it would open: showing it again would nest
    # the session inside itself, one more detach to get out. q: makes the
    # session name a safe sh word whatever it contains.
    local show='; if [ #{q:session_name} = "$SESSION" ]; then tmux display-message "Already in this popup"; else tmux display-popup -w 90% -h 90% -b single -T " '"${key}"' " -E "tmux attach-session -t \"=$SESSION\""; fi'
    # Pressed inside another dev popup: dev closes that one and opens this one
    # in its place, never as a popup inside the popup.
    local hop='if [ -n "#{?#{@dev_parent},1,}" ]; then exec zsh '"${(qq)DEV_SCRIPT}"' __hop '"${prefix}"' '"'"'#{client_name}'"'"' '"'"'#{session_id}'"'"'; fi; '
    if [[ "$display" == nodisplay ]]; then
        print -r -- "$create"
    else
        print -r -- "${hop}${create}${show}"
    fi
}

# What each popup key runs: its command, then the suffix of its session name.
_dev_popup_spec() {
    case "$1" in
        term) print -rl -- "${SHELL:-zsh}" "" ;;
        # Named after the command, not its path: a '.' in a session name
        # makes tmux read it as session.window.
        ai) local ai_cmd="$(_dev_agent_cfg ai_cmd)"
            print -rl -- "zsh ${(qq)DEV_SCRIPT} __agent '#{pane_id}'" "$(_dev_slug "${ai_cmd:t}")" ;;
        kb) print -rl -- kb "" ;;
        lg) print -rl -- lazygit "" ;;
        *) return 1 ;;
    esac
}

# The session-closed hook that reaps a closed session's popups. Pure sh and
# tmux: on a sourced install `dev` is a shell function run-shell cannot see.
# `##{...}` survives the hook's own format expansion and reaches list-sessions
# intact. Each reaped popup fires the hook again, so popups of popups go too.
_dev_reaper_hook() {
    print -r -- 'run-shell "tmux list-sessions -F '"'"'##{session_id}|##{@dev_parent}'"'"' | while IFS=\"|\" read -r id parent; do [ \"\$parent\" = '"'"'#{hook_session}'"'"' ] && tmux kill-session -t \"\$id\"; done; true"'
}

# "id|parent id|name" for every session a popup key created.
_dev_popup_sessions() {
    local id parent name
    tmux list-sessions -F '#{session_id}|#{@dev_parent}|#{session_name}' 2>/dev/null |
        while IFS='|' read -r id parent name; do
            [[ -n "$parent" ]] && print -r -- "${id}|${parent}|${name}"
        done
}

# Session ids of every popup descended from the given session id.
_dev_popup_descendants() {
    local rows="$(_dev_popup_sessions)" id parent name current
    local -a queue=("$1") found
    while (( ${#queue} )); do
        current="${queue[1]}"
        shift queue
        while IFS='|' read -r id parent name; do
            [[ -n "$id" && "$parent" == "$current" ]] && found+=("$id") queue+=("$id")
        done <<< "$rows"
    done
    (( ${#found} )) && print -rl -- "${found[@]}"
}

# Kills the popups given, then the session $1, except the session this process
# runs in: killing that one first ended dev before it reached the rest, so a
# kill typed in a grid's own popup left the grid running. Sets REPLY to that
# session's id when it was among them; the caller kills it last.
_dev_kill_session_tree() {
    local target="$1"; shift
    local self="" id
    [[ -n "$TMUX_PANE" ]] && self="$(tmux display-message -p -t "$TMUX_PANE" '#{session_id}' 2>/dev/null)"
    REPLY=""
    for id in "$@" "$target"; do
        if [[ "$id" == "$self" ]]; then
            REPLY="$self"
        elif [[ "$id" == "$target" ]]; then
            tmux kill-session -t "$id"
        else
            tmux kill-session -t "$id" 2>/dev/null
        fi
    done
}

# Popups whose parent session no longer exists. Ids are never reused while
# the server lives, so a missing parent id means the parent is really gone.
_dev_orphan_popups() {
    local live=" $(tmux list-sessions -F '#{session_id}' 2>/dev/null | tr '\n' ' ') "
    local id parent name
    _dev_popup_sessions | while IFS='|' read -r id parent name; do
        [[ "$live" != *" $parent "* ]] && print -r -- "${id}|${parent}|${name}"
    done
}

# A setting as the agent popup sees it. The popup runs under the tmux server's
# environment, not the user's shell, so the values resolved when dev last bound
# its keys are published as server options and read back here.
_dev_agent_cfg() {
    local value="$(_dev_text_get -g "@dev_cfg_$1")"
    [[ -n "$value" ]] && print -r -- "$value" || _dev_cfg "$1"
}

# Publish and invalidate the same settings when a tool or its flags change.
typeset -ga _DEV_AI_TOOLS=(claude agy kimi codex)
typeset -ga _DEV_AGENT_SETTINGS=(ai_cmd ai_args ai_args_${^_DEV_AI_TOOLS} ssh_key agent_launch_cmd)

_dev_publish_config() {
    local key value
    for key in "${_DEV_AGENT_SETTINGS[@]}"; do
        value="$(_dev_cfg "$key")"
        if [[ -n "$value" ]]; then
            _dev_text_set -g "@dev_cfg_${key}" "$value"
        else
            tmux set-option -gu "@dev_cfg_${key}" 2>/dev/null
        fi
    done
}

# How soon a resume must fail to count as failing at
# startup, with nothing to continue, rather than as a session that ran.
typeset -g _DEV_STARTUP_SECS=5

_dev_next_ai_tool() {
    local cur="${1:t}" i
    for (( i = 1; i <= ${#_DEV_AI_TOOLS}; i++ )); do
        [[ "${_DEV_AI_TOOLS[i]}" == "$cur" ]] && { print -r -- "${_DEV_AI_TOOLS[$(( i % ${#_DEV_AI_TOOLS} + 1 ))]}"; return; }
    done
    print -r -- "${_DEV_AI_TOOLS[1]}"
}

# A change to the default doesn't change an already running agent. Prefer
# its launch stamp when deciding whether to switch or where to send a brief.
_dev_agent_tool() {
    local tool=""
    [[ -n "$2" ]] && tool="$(tmux show-options -t "=$2:" -qv @dev_agent_tool 2>/dev/null)"
    [[ -n "$tool" ]] || tool="$(tmux display-message -p -t "$1" '#{@dev_ai_cmd}')"
    print -r -- "${tool:-$(_dev_agent_cfg ai_cmd)}"
}

# The shell command that starts a pane's agent, built here in zsh so every
# value is quoted once, properly. A popup's pane leads back to the pane its
# workspace started from.
_dev_agent_command() {
    local pane="$1" origin from_popup=0
    origin="${2:-$(_dev_agent_origin "$pane")}"
    [[ "$origin" != "$pane" ]] && from_popup=1
    pane="$origin"

    local workspace ws_id sid ai_cmd
    workspace="$(_dev_text_get -w -t "$pane" @dev_workspace)"
    ws_id="$(tmux display-message -p -t "$pane" '#{@dev_ws_id}')"
    sid="$(tmux display-message -p -t "$pane" '#{@dev_agent_sid}')"
    # A popup opened from the coordinator is a separate agent: resuming the
    # coordinator's id would put two processes in one conversation.
    if (( from_popup )) && [[ "$(tmux display-message -p -t "$pane" '#{@dev_popup_kind}')" == coordinator ]]; then
        sid=""
    fi
    ai_cmd="${3:-$(_dev_agent_tool "$pane")}"
    # Flags for this one tool (ai_args_kimi, ...) beat the global ai_args, which
    # beat the built-in default: flags set for one tool no longer have to leak
    # into every other tool a tab switches to.
    local ai_args="$(_dev_agent_cfg "ai_args_${ai_cmd:t}")"
    [[ -z "$ai_args" ]] && ai_args="$(_dev_agent_cfg ai_args)"
    [[ -z "$ai_args" && "${ai_cmd:t}" == claude ]] && ai_args="--enable-auto-mode"
    [[ -z "$ai_args" && "${ai_cmd:t}" == agy ]] && ai_args="--mode auto"
    [[ -z "$ai_args" && "${ai_cmd:t}" == kimi ]] && ai_args="--auto"
    # Flags given to `dev agent start <ws> -- ...` for this tool and workspace.
    # Older untagged flags cannot safely be attributed after a switch.
    local extra="" args_tool="$(tmux show-options -w -t "$pane" -qv @dev_agent_args_tool)"
    if [[ "$args_tool" == "$ai_cmd" ]]; then
        extra="$(_dev_text_get -w -t "$pane" @dev_agent_args)"
    fi
    ai_args="${ai_args}${extra:+ $extra}"
    ai_args="${ai_args# }"
    local launch="$(_dev_agent_cfg agent_launch_cmd)" ssh_key="$(_dev_agent_cfg ssh_key)"

    local out=""
    [[ -n "$workspace" ]] && out+="cd ${(qq)workspace} || exit 1; "
    if [[ -n "$ssh_key" && -f "$ssh_key" ]]; then
        local failed="dev: ssh-add failed for ${ssh_key}"
        out+="ssh-add ${(qq)ssh_key} || echo ${(qq)failed} >&2; "
    elif [[ -n "$ssh_key" ]]; then
        local warning="dev: ssh key not found, skipped: ${ssh_key}"
        out+="echo ${(qq)warning} >&2; "
    fi

    if [[ -n "$launch" ]]; then
        # The user's own command, so it runs as written; only the values are
        # quoted. A failing launcher is not retried as plain claude.
        # One pass: a path containing "{sid}" keeps it, inside its quotes.
        out+="$(_dev_fill_template "$launch" ws "${(qq)ws_id}" path "${(qq)workspace}" sid "${(qq)sid}")"
    elif ! _dev_ai_cmd_ok "$ai_cmd"; then
        # From DEV_AI_CMD or a hand-edited config: dev config set never lets
        # one through.
        local refused="dev: ai_cmd is a command name or path, not: ${ai_cmd}"
        out+="echo ${(qq)refused} >&2; exit 1"
    else
        local base="${ai_cmd}${ai_args:+ $ai_args}"
        local resume="" fresh="$base"
        if [[ "${ai_cmd:t}" == claude && -n "$sid" ]]; then
            # --session-id refuses an id that already exists.
            resume="$base --resume ${(qq)sid}"
            fresh+=" --session-id ${(qq)sid}"
        elif [[ "${ai_cmd:t}" == (agy|kimi) && -n "$sid" && -z "$(tmux display-message -p -t "$pane" '#{@dev_agent_fresh}')" ]]; then
            resume="$base --continue"
        fi
        if [[ -n "$resume" ]]; then
            # A session that ran and then failed must not be followed by a new
            # conversation. Keep the startup diagnostic only if launch fails,
            # and return the tool's status even when printing that diagnostic.
            out+='err=$(mktemp "${TMPDIR:-/tmp}/dev-resume.XXXXXXXX") || exit 1; '
            out+="trap 'rm -f \"\$err\"' EXIT; trap 'exit 129' HUP; trap 'exit 143' TERM; "
            out+="started=\$(date +%s); $resume 2>\"\$err\"; rc=\$?; "
            out+="if [ \$rc -ne 0 ] && [ \$(( \$(date +%s) - started )) -lt ${_DEV_STARTUP_SECS} ]; then $fresh; rc=\$?; fi; "
            out+="[ \$rc -eq 0 ] || cat \"\$err\" >&2; exit \$rc"
        else
            out+="$base"
        fi
    fi
    print -r -- "$out"
}

# display-message -t on a pane that is gone still exits 0 (tmux 3.7b), so ask
# which pane it resolved to.
_dev_pane_exists() {
    [[ -n "$1" && "$(tmux display-message -p -t "$1" '#{pane_id}' 2>/dev/null)" == "$1" ]]
}

# The pane a workspace's popups lead back to: the popup's @dev_origin while
# that pane lives, else the grid tab carrying the same workspace id (the tab
# was re-created), else the pane itself.
_dev_agent_origin() {
    local pane="$1" origin ws_id window_id id us=$'\x1f'
    origin="$(tmux display-message -p -t "$pane" '#{@dev_origin}' 2>/dev/null)"
    if [[ -n "$origin" ]] && _dev_pane_exists "$origin"; then
        print -r -- "$origin"
        return
    fi
    ws_id="$(tmux display-message -p -t "$pane" '#{@dev_ws_id}' 2>/dev/null)"
    if [[ -n "$origin" && -n "$ws_id" ]]; then
        while IFS='|' read -r window_id id; do
            if [[ "$id" == "$ws_id" ]] && [[ -n "$(_dev_text_get -w -t "$window_id" @dev_workspace)" ]]; then
                tmux display-message -p -t "$window_id" '#{pane_id}'
                return
            fi
        done < <(tmux list-windows -a -F '#{window_id}|#{@dev_ws_id}')
    fi
    print -r -- "$pane"
}

# What a popup runs: change directory, then run the popup's tool. In a grid
# tab that is the tab's workspace, as for its agent: the popup is named after
# the workspace, and a shell that cd'd into another project must not make this
# tab's lazygit that project's from then on. Elsewhere it is where the key was
# pressed. Both are read from tmux as data.
_dev_popup_in() {
    local pane="$1" cmd="$2" dir
    dir="$(_dev_text_get -w -t "$(_dev_agent_origin "$pane")" @dev_workspace)"
    [[ -n "$dir" && -d "$dir" ]] || dir="$(tmux display-message -p -t "$pane" '#{pane_current_path}' 2>/dev/null)"
    [[ -n "$dir" ]] && cd -- "$dir" 2>/dev/null
    exec sh -c "$cmd"
}

_dev_agent_exec() {
    local cmd origin tool rc
    origin="$(_dev_agent_origin "$1")"
    tool="$(_dev_agent_tool "$origin")"
    cmd="$(_dev_agent_command "$1" "$origin" "$tool")" || return 1
    # Marks the workspace as having had an agent, so status can tell a dead
    # one from one never started; and records which pane is the agent's, so a
    # brief never lands in a shell split beside it.
    tmux set-option -w -t "$origin" @dev_agent_started 1 2>/dev/null
    tmux set-option -w -t "$origin" -u @dev_agent_fresh 2>/dev/null
    if [[ -n "$TMUX_PANE" ]]; then
        tmux set-option -t "$TMUX_PANE" @dev_agent_pane "$TMUX_PANE" \; \
            set-option -t "$TMUX_PANE" @dev_agent_tool "$tool" 2>/dev/null
    fi
    sh -c "$cmd"
    rc=$?
    # A popup closes the moment its command ends; a failed launch would flash
    # and vanish. Keep the error on screen, and leave a mark `dev agent start`
    # can read.
    if (( rc )); then
        [[ -n "$TMUX_PANE" ]] && tmux set-option -t "$TMUX_PANE" @dev_agent_exit "$rc" 2>/dev/null
        print -r -- "dev: the agent exited with status ${rc}. Press Enter to close."
        read -r
    fi
    return $rc
}

_dev_plural() {
    (( $1 == 1 )) && print -r -- "$1 $2" || print -r -- "$1 ${2}s"
}

# Text only dev's own bindings contain, the 2.3.x ones included: a key bound
# to anything else is the user's, and dev leaves it alone.
# Popup flags alone are not enough: a user's own popup keys can use the same
# ones, so dev's popup scripts are recognised by their SESSION= line as well.
_dev_is_dev_binding() {
    [[ ( "$1" == *"display-popup -w 90% -h 90% -b single"* && "$1" == *'SESSION='* ) ||
       "$1" == *"grid add --prompt"* || "$1" == *"grid remove --pane"* ||
       "$1" == *" __coordinator "* || "$1" == *" __overview "* || "$1" == *" __dashboard "* ||
       "$1" == *" __switch "* || "$1" == *" __dialog "* ]]
}

# tmux's own bindings that dev may replace, as tmux prints them: prefix 1-9
# (dev's digits still select the tab outside a popup), and tmux 3.8's prefix g,
# its floating-pane move menu, which came after dev's git popup had g.
_dev_is_stock_binding() {
    [[ ( "$1" == [1-9] && "$2" == *"select-window -t :=$1" ) ||
       ( "$1" == g && "$2" == *"switch-client -T move" ) ]]
}

# The prefix-table line binding a key, or nothing. Matched by position after
# `-T prefix`, not by column: `bind-key -r -T prefix a ...` shifts the columns,
# and a missed match would read as "free" and overwrite the user's key.
_dev_prefix_binding() {
    tmux list-keys -T prefix 2>/dev/null | awk -v k="$1" '{
        for (i = 1; i < NF - 1; i++) if ($i == "-T" && $(i+1) == "prefix") { if ($(i+2) == k) print; break }
    }'
}

_dev_prefix_binding_key() {
    print -r -- "$1" | awk '{ for (i = 1; i < NF - 1; i++) if ($i == "-T" && $(i+1) == "prefix") { print $(i+2); break } }'
}

# Binds a prefix key unless someone else holds it; reports a conflict instead.
# The full table is filtered: `list-keys -T prefix <key>` prints nothing on
# tmux 3.7b, bound or not.
_dev_bind_key() {
    local key="$1" label="$2"
    shift 2
    local current="$(_dev_prefix_binding "$key")"
    if [[ -n "$current" ]] && ! _dev_is_dev_binding "$current" && ! _dev_is_stock_binding "$key" "$current"; then
        local held="${current#*${key} }"
        held="${held##[[:space:]]#}"
        _dev_key_conflicts+=("${key}=${held}")
        echo -e "${YELLOW}⚠ prefix ${key} is already bound (${held}); ${label} is not bound. Set a free key with 'dev config set'.${NC}" >&2
        return 0
    fi
    tmux bind-key "$key" "$@"
}

_dev_bind_popup() {
    local key="$1" label="$2" prefix="$3"
    local -a spec=("${(@f)$(_dev_popup_spec "$prefix")}")
    _dev_bind_key "$key" "$label" run-shell "$(_dev_popup_script "$prefix" "${spec[1]}" "${spec[2]}")"
}

# Everything binding depends on. A new shell on an unchanged machine finds the
# same signature on the server and binds nothing; a brew upgrade, a newly
# installed lazygit or a changed setting changes it and rebinds.
# Bump when what a key runs or how it looks changes, so a running tmux server
# picks the change up on the next shell, not only after `dev reload`.
_DEV_BINDINGS_REV=12

_dev_binding_signature() {
    local key parts="${DEV_VERSION}|${_DEV_BINDINGS_REV}|${DEV_SCRIPT}|${SHELL}"
    _dev_has_command kb && parts+="|kb"
    _dev_has_command lazygit && parts+="|lazygit"
    for key in "${_DEV_AGENT_SETTINGS[@]}" key_agent key_agent_switch key_term key_kb key_git key_new key_coordinator key_overview key_factory key_remove key_close; do
        parts+="|$(_dev_cfg "$key")"
    done
    print -r -- "$parts"
}

# Pass "force" to bind even when nothing changed (dev reload, dev config set).
_dev_setup_popup_keybindings() {
    setopt localoptions extendedglob
    tmux list-sessions &>/dev/null || return 1
    # Hashed: the raw signature holds settings tmux 3.4 would rewrite on read.
    local signature="$(_dev_binding_signature | cksum | tr -d ' ')"
    if [[ "$1" != force && "$(tmux show-options -gqv @dev_bind_sig 2>/dev/null)" == "$signature" ]]; then
        return 0
    fi

    # A fixed index, not -ga: -ga would append another reaper on every
    # rebind. Index 0, where a user's own hook lands, is left alone.
    tmux set-hook -g 'session-closed[99]' "$(_dev_reaper_hook)"
    # A dev popup is one pane: a split or a window made in one, by any key or
    # command, is undone at once. Its own keys open other popups in its place.
    tmux set-hook -g 'after-split-window[98]' "if -F '#{@dev_parent}' 'kill-pane'"
    tmux set-hook -g 'after-new-window[98]' "if -F '#{@dev_parent}' 'kill-window'"
    _dev_publish_config

    local -A wanted=(
        key_term "$(_dev_cfg key_term)"
        key_agent "$(_dev_cfg key_agent)"
        key_agent_switch "$(_dev_cfg key_agent_switch)"
        key_new "$(_dev_cfg key_new)"
        key_kb "$(_dev_cfg key_kb)"
        key_git "$(_dev_cfg key_git)"
        key_coordinator "$(_dev_cfg key_coordinator)"
        key_overview "$(_dev_cfg key_overview)"
        key_factory "$(_dev_cfg key_factory)"
        key_remove "$(_dev_cfg key_remove)"
        key_close "$(_dev_cfg key_close)"
    )
    local -a _dev_key_conflicts
    local name seen=" " bind_status=0

    # Release keys dev bound before that are no longer configured.
    local line bound
    tmux list-keys -T prefix 2>/dev/null | while IFS= read -r line; do
        bound="$(_dev_prefix_binding_key "$line")"
        _dev_is_dev_binding "$line" || continue
        # The digits are always dev's once bound; unbinding one would lose the tab.
        [[ "$bound" == [1-9] ]] && continue
        [[ " ${(v)wanted} " == *" ${bound} "* ]] || tmux unbind-key -T prefix "$bound"
    done

    for name in key_term key_agent key_agent_switch key_new key_kb key_git key_coordinator key_overview key_factory key_remove key_close; do
        if [[ "$seen" == *" ${wanted[$name]} "* ]]; then
            echo -e "${RED}Error: prefix ${wanted[$name]} is configured for two actions; ${name} is not bound${NC}" >&2
            wanted[$name]=""
            bind_status=1
        fi
        seen+="${wanted[$name]} "
    done

    [[ -n "${wanted[key_term]}" ]] && _dev_bind_popup "${wanted[key_term]}" Terminal term
    if [[ -n "${wanted[key_agent]}" ]]; then
        if _dev_validate_ai_cmd; then
            _dev_bind_popup "${wanted[key_agent]}" "AI assistant" ai
        else
            bind_status=1
        fi
    fi
    [[ -n "${wanted[key_agent_switch]}" ]] && _dev_bind_key "${wanted[key_agent_switch]}" "Switch AI tool" \
        run-shell "zsh ${(qq)DEV_SCRIPT} __dialog '#{client_name}' '#{pane_id}' 'Switch AI tool' 90% zsh ${(qq)DEV_SCRIPT} agent switch --pane '#{pane_id}' '#{client_name}'"
    [[ -n "${wanted[key_new]}" ]] && _dev_bind_key "${wanted[key_new]}" "New branch tab" \
        run-shell "zsh ${(qq)DEV_SCRIPT} __dialog '#{client_name}' '#{pane_id}' 'New branch tab' 90% zsh ${(qq)DEV_SCRIPT} grid add --prompt"
    if [[ -n "${wanted[key_kb]}" ]] && _dev_has_command kb; then
        _dev_bind_popup "${wanted[key_kb]}" "Kanban board" kb
    fi
    [[ -n "${wanted[key_coordinator]}" ]] && _dev_bind_key "${wanted[key_coordinator]}" "Coordinator" \
        run-shell "zsh ${(qq)DEV_SCRIPT} __coordinator '#{pane_id}' '#{client_name}'"
    # Through run-shell: it expands #{pane_id} to the pane the key was pressed
    # in, which display-popup's own command arguments do not.
    [[ -n "${wanted[key_remove]}" ]] && _dev_bind_key "${wanted[key_remove]}" "Remove this tab" \
        run-shell "zsh ${(qq)DEV_SCRIPT} __dialog '#{client_name}' '#{pane_id}' 'Remove this tab' 90% zsh ${(qq)DEV_SCRIPT} grid remove --pane '#{pane_id}'"
    [[ -n "${wanted[key_close]}" ]] && _dev_bind_key "${wanted[key_close]}" "Close this tab" \
        run-shell "zsh ${(qq)DEV_SCRIPT} __dialog '#{client_name}' '#{pane_id}' 'Close this tab' 90% zsh ${(qq)DEV_SCRIPT} grid close --pane '#{pane_id}'"
    [[ -n "${wanted[key_factory]}" ]] && _dev_bind_key "${wanted[key_factory]}" "Factory board" \
        run-shell "zsh ${(qq)DEV_SCRIPT} __dialog '#{client_name}' '#{pane_id}' factory 95% zsh ${(qq)DEV_SCRIPT} __board '#{client_name}'"
    [[ -n "${wanted[key_overview]}" ]] && _dev_bind_key "${wanted[key_overview]}" "Dashboard" \
        run-shell "zsh ${(qq)DEV_SCRIPT} __dialog '#{client_name}' '#{pane_id}' dashboard 95% zsh ${(qq)DEV_SCRIPT} __dashboard '#{pane_id}' '#{client_name}'"
    if [[ -n "${wanted[key_git]}" ]] && _dev_has_command lazygit; then
        _dev_bind_popup "${wanted[key_git]}" "Git UI" lg
    fi
    # The digits follow context: in a tab they select a tab, as tmux's own do;
    # in an agent popup or the coordinator they open that tab's agent. The
    # branch is tmux's, so a press in a tab starts no shell.
    local digit in_agent='#{||:#{==:#{@dev_popup_kind},ai},#{==:#{@dev_popup_kind},coordinator}}'
    for digit in {1..9}; do
        [[ " ${(v)wanted} " == *" ${digit} "* ]] && continue
        _dev_bind_key "$digit" "Tab ${digit}" if-shell -F "$in_agent" \
            "run-shell \"zsh ${(qq)DEV_SCRIPT} __switch ${digit} '#{client_name}' '#{session_id}'\"" \
            "select-window -t :=${digit}"
    done

    _dev_text_set -g @dev_key_conflicts "${(j:;:)_dev_key_conflicts}"
    tmux set-option -g @dev_bind_sig "$signature"
    # Missing optional tools are not a failure: their keys are simply left
    # unbound, and `dev reload` says so. Only a binding error is.
    return $bind_status
}

# ─── Workspace agents: dev agent start / send / status ───

# What an agent's screen says it is doing: working, idle, waiting or unknown.
# Read from Claude, agy, Kimi and Codex screens
# (tests/fixtures/agent-screens); a screen that matches none is unknown, never
# a guessed idle. Byte patterns, so the multibyte spinner glyphs match in any
# locale.
_dev_agent_screen_state() {
    local screen="$(cat)"
    if [[ "$screen" == *"Enter to confirm"* || "$screen" == *"needs approval for"* ||
          "$screen" == *"Trust and continue"* ]]; then
        print -r -- waiting
        return
    fi
    local -a lines=("${(@f)screen}")
    # A dialog's key hints are its last line; claude 2.1.351 writes them in
    # lowercase ("enter to confirm · esc to cancel") and its permission prompt
    # and question panel end "... · esc to cancel". Only the last line: a
    # reply in the transcript may say the same words.
    local i last=""
    for (( i = ${#lines}; i >= 1; i-- )); do
        [[ -n "${lines[i]//[[:space:]]/}" ]] && { last="${(L)lines[i]}"; break; }
    done
    if [[ "$last" == *"enter to confirm"* || "$last" == *"esc to cancel"* ||
          "$last" == *"enter select · esc back"* || "$last" == *"enter to submit"* ]]; then
        print -r -- waiting
        return
    fi
    local box="$(_dev_agent_screen_box "${lines[@]}")"
    if (( ! box )); then
        print -r -- unknown
        return
    fi
    # Codex puts its interrupt hint above the composer, sometimes followed
    # by details (for instance when reconnecting). Ignore prior turns.
    for (( i = box - 1; i >= 1 && i >= box - 4; i-- )); do
        if [[ "${lines[i]}" == (•|◦)*"esc to interrupt)"* ]]; then
            print -r -- working
            return
        fi
    done
    # The spinner is the last line above the input box: for claude a glyph,
    # then a capitalised word and an ellipsis ("✶ Julienning…", the finished
    # "✻ Cooked for 2s" has none); for kimi a moon-phase glyph and a tip
    # ("🌑 · Tip: ..."), gone once the turn is done. Only that line: a reply
    # or a prompt in the transcript can have the same shape ("⏺ Done…").
    for (( i = box - 1; i >= 1; i-- )); do
        [[ -n "${lines[i]//[[:space:]]/}" ]] || continue
        local above="${lines[i]#"${lines[i]%%[![:space:]]*}"}"
        case "$above" in
            🌑*|🌒*|🌓*|🌔*|🌕*|🌖*|🌗*|🌘*)
                print -r -- working ;;
            *)
                if [[ "$above" =~ '^[^ ]{1,4} [A-Z][a-z]+…' ]]; then
                    print -r -- working
                else
                    print -r -- idle
                fi ;;
        esac
        return
    done
    print -r -- idle
}

# The line number where the input box's top starts, the last box on screen;
# 0 when there is none. Claude, agy and Codex's box top is a rule (a run of ─, which
# wraps onto several lines when wider than the pane) then the ❯ or › prompt;
# kimi's is a rounded corner ╭ then the "│ >" prompt row.
_dev_agent_screen_box() {
    local -a lines=("$@")
    local i top prompt
    for (( i = ${#lines} - 1; i >= 1; i-- )); do
        top="${lines[i]#"${lines[i]%%[![:space:]]*}"}"
        prompt="${lines[i+1]#"${lines[i+1]%%[![:space:]]*}"}"
        if [[ "$top" == ─* && ( "$prompt" == ❯* || "$prompt" == ›* ) ]]; then
            while (( i > 1 )) && [[ "${lines[i-1]}" == ─* ]]; do (( i-- )); done
            print -r -- "$i"
            return
        fi
        if [[ "$top" == ╭* && "$prompt" == "│ >"* ]]; then
            print -r -- "$i"
            return
        fi
    done
    print -r -- 0
}

# The agent's status line, below the input box, says how full the context is
# (claude "ctx:42%", kimi "context: 42%"); the same text in the transcript
# says nothing about it.
_dev_agent_screen_ctx() {
    local -a lines=("${(@f)$(cat)}")
    local box="$(_dev_agent_screen_box "${lines[@]}")"
    (( box )) || return 0
    [[ "${(F)lines[box+1,-1]}" =~ '(ctx|context): ?([0-9]+)%' ]] && print -r -- "${match[2]}"
}

# The first line of a question an agent is waiting on, for status and watch.
_dev_agent_screen_question() {
    setopt localoptions extendedglob
    local line
    for line in "${(@f)$(cat)}"; do
        line="${line##[[:space:]]##}"
        [[ "$line" == *"?"* ]] && { print -r -- "$line"; return; }
    done
}

# Sets repo and grid_session in the caller. A coordinator carries DEV_GRID, so
# its dev agent calls find their grid from any directory.
_dev_agent_grid() {
    if [[ -n "$DEV_GRID" ]]; then
        repo="$DEV_GRID"
        grid_session="$(_dev_grid_session "$repo")"
        if [[ -z "$grid_session" ]]; then
            echo -e "${RED}No grid for ${repo}${NC}"
            return 1
        fi
    else
        _dev_grid_locate
    fi
}

# The tab index a workspace is named by: its tab number, else its label,
# else its path. Tried in that order, so a label "3" never hides tab 3; a
# label two tabs share names neither.
_dev_agent_resolve() {
    local ws="$1" index name workspace
    local want_path="${ws:A}"
    local us=$'\x1f'
    local -a rows=(${(f)"$(_dev_window_table "$grid_session")"}) by_label by_path
    local row window_id ws_id started
    for row in "${rows[@]}"; do
        IFS="$us" read -r window_id index workspace ws_id started name <<< "$row"
        [[ -n "$workspace" ]] || continue
        if [[ "$ws" == "$index" ]]; then
            print -r -- "$index"
            return 0
        fi
        [[ "$ws" == "$name" ]] && by_label+=("$index")
        [[ "$want_path" == "$workspace" ]] && by_path+=("$index")
    done
    if (( ${#by_label} > 1 )); then
        echo -e "${RED}Error: '${ws}' labels more than one tab (${(j:, :)by_label}); name it by its number${NC}" >&2
        return 1
    fi
    if (( ${#by_label} || ${#by_path} )); then
        print -r -- "${by_label[1]:-${by_path[1]}}"
        return 0
    fi
    echo -e "${RED}Error: no workspace '${ws}' in ${grid_session}. Tabs:${NC}" >&2
    for row in "${rows[@]}"; do
        IFS="$us" read -r window_id index workspace ws_id started name <<< "$row"
        echo "  ${index} ${name}" >&2
    done
    return 1
}

# The session running a workspace's agent, found by stamp, never by name.
_dev_agent_session_of() {
    local ws_id="$1" name kind id
    [[ -n "$ws_id" ]] || return 1
    tmux list-windows -a -F '#{session_name}|#{@dev_popup_kind}|#{@dev_ws_id}' 2>/dev/null |
        while IFS='|' read -r name kind id; do
            [[ "$kind" == ai && "$id" == "$ws_id" ]] && { print -r -- "$name"; return 0; }
        done
    return 1
}

_dev_agent_start() {
    local ws="" brief="" cmd="" factory=0 review=0 resend=0
    local -a extra
    while (( $# )); do
        case "$1" in
            --factory) factory=1; shift ;;
            --resend) resend=1; shift ;;
            --review) review=1; shift ;;
            --brief) _dev_need_value "$1" $# || return 1; brief="$2"; shift 2 ;;
            --cmd) _dev_need_value "$1" $# || return 1; cmd="$2"; shift 2 ;;
            --) shift; extra=("$@"); break ;;
            -*) echo -e "${RED}Error: unknown option $1${NC}"; return 1 ;;
            *)
                if [[ -z "$ws" ]]; then
                    ws="$1"
                    shift
                else
                    echo -e "${RED}Error: unknown option $1${NC}"
                    return 1
                fi
                ;;
        esac
    done
    if [[ -z "$ws" || ( $factory == 1 && -n "$brief" ) || ( $factory == 0 && ( $review == 1 || $resend == 1 ) ) ]]; then
        echo -e "${RED}Usage: dev agent start <tab|label|path> [--cmd <tool>] [--brief <file> | --factory [--review] [--resend]] [-- <agent flags>]${NC}"
        return 1
    fi
    if [[ -n "$cmd" ]]; then
        _dev_config_check ai_cmd "$cmd" || return 1
    fi
    if [[ -n "$brief" && ! -r "$brief" ]]; then
        echo -e "${RED}Error: cannot read the brief ${brief}${NC}"
        return 1
    fi
    local repo grid_session index
    _dev_agent_grid || return 1
    index="$(_dev_agent_resolve "$ws")" || return 1
    local target="=${grid_session}:${index}"
    local ws_id="$(tmux show-options -w -t "$target" -qv @dev_ws_id)"
    local running="$(_dev_agent_session_of "$ws_id")"
    local current="$(_dev_agent_tool "$target" "$running")"
    if [[ -n "$factory_window" && ( "$factory_stamp" != "$ws_id" || "$factory_window" != "$(tmux display-message -p -t "$target" '#{window_id}')" ) ]]; then
        print -u2 -- "Workspace changed. No brief sent."
        return 1
    fi
    # Never change the label or send a brief to a different running tool.
    if [[ -n "$running" && -n "$cmd" && "$cmd" != "$current" ]]; then
        echo -e "${RED}Error: tab ${index} already runs ${current}. Use 'dev agent switch ${index} ${cmd}' first${NC}"
        return 1
    fi
    if (( factory )); then
        local workspace="$(_dev_text_get -w -t "$target" @dev_workspace)"
        local window="$(tmux display-message -p -t "$target" '#{window_id}')"
        if [[ ! -d "$workspace" || -z "$window" || -z "$ws_id" ]]; then
            print -u2 -- "No workspace for tab ${index}"
            return 1
        fi
        (cd -- "$workspace" && _dev_factory __deliver "$window" "$ws_id" "${cmd:-$current}" "$review" "$resend" "${extra[@]}")
        return $?
    fi
    [[ -n "$cmd" ]] && tmux set-option -w -t "$target" @dev_ai_cmd "$cmd"
    # Remember which tool owns these flags, even if the global default changes.
    if (( ${#extra} )); then
        tmux set-option -w -t "$target" @dev_agent_args_tool "${cmd:-$current}"
        _dev_text_set -w -t "$target" @dev_agent_args "${(j: :)${(qq)extra[@]}}"
    fi
    if [[ -n "$running" ]]; then
        echo -e "${BLUE}Agent for tab ${index} already running (${running})${NC}"
        (( ${#extra} )) && echo -e "${YELLOW}Its flags (${extra[*]}) apply from its next start: /exit it, then start it again${NC}"
        [[ -z "$brief" ]] || _dev_agent_send "$index" --file "$brief"
        return
    fi
    local pane="$(tmux display-message -p -t "$target" '#{pane_id}')"
    local -a spec=("${(@f)$(_dev_popup_spec ai)}")
    tmux run-shell -t "$pane" "$(_dev_popup_script ai "${spec[1]}" "${spec[2]}" nodisplay)"
    tmux set-option -w -t "$target" @dev_agent_started 1

    # A launcher that fails ends the session at once. Say so: a dead agent
    # that looks started is the silent failure this command exists to stop.
    local i
    local code
    for i in 1 2 3 4 5 6 7 8; do
        sleep 0.2
        running="$(_dev_agent_session_of "$ws_id")" &&
            code="$(tmux show-options -t "=${running}:" -qv @dev_agent_exit 2>/dev/null)"
        if [[ -z "$running" || -n "$code" ]]; then
            echo -e "${RED}Error: the agent for tab ${index} exited as soon as it started${code:+ (status ${code})}${NC}"
            echo -e "${YELLOW}Check ai_cmd / agent_launch_cmd with 'dev config list'${NC}"
            [[ -n "$running" ]] && tmux kill-session -t "=${running}" 2>/dev/null
            return 1
        fi
    done
    echo -e "${GREEN}✓ Agent for tab ${index} started (${running})${NC}"
    [[ -n "$brief" ]] || return 0
    # A brief typed before the screen is drawn could land on an opening
    # question unseen; once drawn, send refuses a waiting agent. Another
    # tool's screen is never read, so it is sent after the wait regardless.
    for i in {1..25}; do
        [[ "$(_dev_agent_capture "$running" | _dev_agent_screen_state)" != unknown ]] && break
        sleep 0.2
    done
    _dev_agent_send "$index" --file "$brief"
}

# The tab's next agent starts a new conversation. The old one stays in the
# agent's own history. A running agent is stopped only with --force: a reset
# must never end work in progress by accident.
_dev_agent_reset() {
    local ws="" force=0 cmd=""
    while (( $# )); do
        case "$1" in
            --force) force=1; shift ;;
            --cmd) _dev_need_value "$1" $# || return 1; cmd="$2"; shift 2 ;;
            -*) echo -e "${RED}Error: unknown option $1${NC}"; return 1 ;;
            *) ws="$1"; shift ;;
        esac
    done
    if [[ -z "$ws" ]]; then
        echo -e "${RED}Usage: dev agent reset <tab|label|path|coordinator> [--cmd <tool>] [--force]${NC}"
        return 1
    fi
    if [[ -n "$cmd" ]]; then
        _dev_config_check ai_cmd "$cmd" || return 1
    fi
    local repo grid_session index
    _dev_agent_grid || return 1
    if [[ "$ws" == coordinator ]]; then
        _dev_coordinator_reset "$force" "$cmd"
        return
    fi
    index="$(_dev_agent_resolve "$ws")" || return 1
    local target="=${grid_session}:${index}"
    local ws_id="$(tmux show-options -w -t "$target" -qv @dev_ws_id)"
    local key="$(_dev_text_get -w -t "$target" @dev_agent_key)"
    if [[ -z "$key" ]]; then
        echo -e "${RED}Error: tab ${index} has no conversation to reset; reopen the grid with 'dev grid'${NC}"
        return 1
    fi
    local running old="$(tmux show-options -w -t "$target" -qv @dev_agent_sid)"
    if running="$(_dev_agent_session_of "$ws_id")"; then
        if (( ! force )); then
            echo -e "${RED}Error: the agent for tab ${index} is running; /exit it first, or pass --force to stop it${NC}"
            return 1
        fi
        tmux kill-session -t "=${running}" 2>/dev/null
    fi
    _dev_agent_next_generation "$key" || return 1
    tmux set-option -w -t "$target" @dev_agent_sid "$(_dev_agent_sid "$key")"
    tmux set-option -w -t "$target" -u @dev_agent_started 2>/dev/null
    tmux set-option -w -t "$target" @dev_agent_fresh 1
    if [[ -n "$cmd" ]]; then
        tmux set-option -w -t "$target" @dev_ai_cmd "$cmd"
    else
        tmux set-option -w -t "$target" -u @dev_ai_cmd 2>/dev/null
    fi
    # A fresh start: flags given to an earlier `dev agent start -- ...` go too.
    tmux set-option -w -t "$target" -u @dev_agent_args 2>/dev/null
    tmux set-option -w -t "$target" -u @dev_agent_args_tool 2>/dev/null
    local effective_cmd="${cmd:-$(_dev_agent_cfg ai_cmd)}"
    echo -e "${GREEN}✓ Tab ${index}'s next agent (${effective_cmd}) starts a new conversation, with no saved flags${NC}"
    if [[ "${effective_cmd:t}" == claude && -n "$old" ]]; then
        echo -e "  The old one is kept: ${BLUE}claude --resume ${old}${NC}"
        echo -e "  To go back to it for good: ${BLUE}dev agent resume ${index}${NC}"
    fi
    return 0
}

# `dev agent reset coordinator`: the coordinator's next start (prefix S) is a
# new conversation. Its session is its only window, so the agy/kimi skip of
# --continue goes by the key's .fresh mark, as after `dev grid kill --fresh`.
# Reads repo and grid_session from the caller.
_dev_coordinator_reset() {
    local force="$1" cmd="$2"
    if [[ -n "$cmd" ]]; then
        echo -e "${RED}Error: the coordinator runs ai_cmd; set it with 'dev config set ai_cmd <tool>'${NC}"
        return 1
    fi
    local name="$(_dev_coordinator_name "$grid_session")" key="$(_dev_coordinator_key "$repo")"
    local old="$(_dev_coordinator_old_sid "$name" "$key")"
    if tmux has-session -t "=${name}" 2>/dev/null; then
        if (( ! force )); then
            echo -e "${RED}Error: the coordinator is running; /exit it first, or pass --force to stop it${NC}"
            return 1
        fi
        tmux kill-session -t "=${name}" 2>/dev/null
    fi
    _dev_agent_next_generation "$key" --fresh || return 1
    local ai_cmd="$(_dev_agent_cfg ai_cmd)"
    echo -e "${GREEN}✓ The coordinator's next start (${ai_cmd}) is a new conversation${NC}"
    [[ "${ai_cmd:t}" == claude && -n "$old" ]] && echo -e "  The old one is kept: ${BLUE}claude --resume ${old}${NC}"
    return 0
}

# The tab goes back to one of its earlier conversations, and keeps it: every
# later start, a reboot and a rebuilt grid resume that one, until a reset or
# `dev grid kill --fresh` starts a new one. With no id, the one before the
# current. Only claude takes a conversation id; agy and kimi resume their last.
_dev_agent_resume() {
    local ws="" id="" force=0
    while (( $# )); do
        case "$1" in
            --force) force=1; shift ;;
            -*) echo -e "${RED}Error: unknown option $1${NC}"; return 1 ;;
            *)
                if [[ -z "$ws" ]]; then
                    ws="$1"
                elif [[ -z "$id" ]]; then
                    id="$1"
                else
                    echo -e "${RED}Error: unexpected argument $1${NC}"
                    return 1
                fi
                shift ;;
        esac
    done
    if [[ -z "$ws" ]]; then
        echo -e "${RED}Usage: dev agent resume <tab|label|path> [id] [--force]${NC}"
        return 1
    fi
    local repo grid_session index
    _dev_agent_grid || return 1
    index="$(_dev_agent_resolve "$ws")" || return 1
    local target="=${grid_session}:${index}"
    local key="$(_dev_text_get -w -t "$target" @dev_agent_key)"
    if [[ -z "$key" ]]; then
        echo -e "${RED}Error: tab ${index} has no conversations; reopen the grid with 'dev grid'${NC}"
        return 1
    fi
    local cmd="$(tmux show-options -w -t "$target" -qv @dev_ai_cmd)"
    cmd="${cmd:-$(_dev_agent_cfg ai_cmd)}"
    if [[ "${cmd:t}" != claude ]]; then
        echo -e "${RED}Error: tab ${index} runs ${cmd}, which keeps no conversation ids; only claude conversations can be resumed${NC}"
        return 1
    fi
    local n="$(_dev_agent_generation "$key")" current="$(_dev_agent_current_generation "$key")" g target_gen=""
    if [[ -z "$id" ]]; then
        if (( current == 0 )); then
            echo -e "${RED}Error: tab ${index} has no earlier conversation to resume${NC}"
            return 1
        fi
        target_gen=$(( current - 1 ))
        id="$(_dev_agent_sid_at "$key" "$target_gen")"
    else
        for (( g = n; g >= 0; g-- )); do
            [[ "$(_dev_agent_sid_at "$key" "$g")" == "$id" ]] && { target_gen=$g; break; }
        done
        if [[ -z "$target_gen" ]]; then
            echo -e "${RED}Error: ${id} is not one of tab ${index}'s conversations; see 'dev agent history ${index}'${NC}"
            return 1
        fi
    fi
    if (( target_gen == current )); then
        echo -e "${GREEN}✓ Tab ${index} is already on that conversation${NC}"
        return 0
    fi
    local ws_id="$(tmux show-options -w -t "$target" -qv @dev_ws_id)" running
    if running="$(_dev_agent_session_of "$ws_id")"; then
        if (( ! force )); then
            echo -e "${RED}Error: the agent for tab ${index} is running; /exit it first, or pass --force to stop it${NC}"
            return 1
        fi
        tmux kill-session -t "=${running}" 2>/dev/null
    fi
    local file="$(_dev_agent_generation_file "$key")"
    mkdir -p "${file:h}" || return 1
    if (( target_gen == n )); then
        rm -f "${file}.current"
    else
        print -r -- "$target_gen" > "${file}.current" || return 1
    fi
    tmux set-option -w -t "$target" @dev_agent_sid "$id"
    tmux set-option -w -t "$target" -u @dev_agent_started 2>/dev/null
    local line="$(_dev_conversation_line "$(_dev_conversation_summary "$id")")"
    echo -e "${GREEN}✓ Tab ${index}'s agent resumes ${id} from its next start${NC}"
    [[ -n "$line" ]] && echo "  ${line}"
    echo -e "  Start it now with ${BLUE}dev agent start ${index}${NC}, or prefix + a in the tab"
    return 0
}

# Every conversation a tab has had, newest first: a reset or `dev grid kill
# --fresh` moves a tab on, and each id before it is derived again here, with
# what Claude saved of it, so the right one is the one resumed.
_dev_agent_history() {
    local ws="$1"
    if [[ -z "$ws" ]]; then
        echo -e "${RED}Usage: dev agent history <tab|label|path>${NC}"
        return 1
    fi
    local repo grid_session index
    _dev_agent_grid || return 1
    index="$(_dev_agent_resolve "$ws")" || return 1
    local target="=${grid_session}:${index}"
    local key="$(_dev_text_get -w -t "$target" @dev_agent_key)"
    if [[ -z "$key" ]]; then
        echo -e "${RED}Error: tab ${index} has no conversations; reopen the grid with 'dev grid'${NC}"
        return 1
    fi
    local window_id="$(tmux display-message -p -t "$target" '#{window_id}')"
    local label="$(_dev_window_label "$window_id" "$(tmux display-message -p -t "$window_id" '#{window_name}')")"
    local n="$(_dev_agent_generation "$key")" current="$(_dev_agent_current_generation "$key")"
    local g id tag summary updated title last first name pad="           "
    print -r -- "Tab ${index} (${label}): $(_dev_plural $(( n + 1 )) conversation), newest first"
    for (( g = n; g >= 0; g-- )); do
        id="$(_dev_agent_sid_at "$key" "$g")"
        if (( g == current )); then
            tag="current"
        elif (( g > current )); then
            tag="later"
        else
            tag="earlier"
        fi
        if summary="$(_dev_conversation_summary "$id")"; then
            IFS=$'\x1f' read -r updated title last first <<< "$summary"
            name="$(_dev_conversation_name "$title" "$last" "$first")"
            print -r -- "  ${(r:9:: :)tag}${updated}  ${name:-(no title)}"
            [[ -n "$last" && "$name" != "\"${last}\"" ]] && print -r -- "${pad}last: \"${last}\""
        else
            print -r -- "  ${(r:9:: :)tag}nothing saved yet"
        fi
        print -r -- "${pad}claude --resume ${id}"
    done
}

_dev_agent_switch() {
    local pane="" client="" ws="" choice="" force=0
    while (( $# )); do
        case "$1" in
            --pane) _dev_need_value "$1" $# || return 1; pane="$2"; shift 2; [[ -n "$1" && "$1" != -* ]] && { client="$1"; shift; } ;;
            --force) force=1; shift ;;
            -*) echo -e "${RED}Error: unknown option $1${NC}"; return 1 ;;
            *)
                if [[ -z "$ws" ]]; then
                    ws="$1"
                elif [[ -z "$choice" ]]; then
                    choice="$1"
                else
                    echo -e "${RED}Error: unexpected argument $1${NC}"
                    return 1
                fi
                shift
                ;;
        esac
    done

    local origin window_id ws_id index label cur alt
    if [[ -n "$pane" ]]; then
        origin="$(_dev_agent_origin "$pane")"
    else
        local repo grid_session
        _dev_agent_grid || return 1
        index="$(_dev_grid_pick_tab "$ws" "agent switch [<tab|label|path>] [<tool>] [--force]")" || return 1
        origin="$(tmux display-message -p -t "=${grid_session}:${index}" '#{pane_id}')"
    fi
    window_id="$(tmux display-message -p -t "$origin" '#{window_id}')"
    # Plain windows have no workspace stamp. Use the same fallback key as
    # prefix a, or it would find and reattach the previous tool after a switch.
    ws_id="$(tmux display-message -p -t "$origin" "$(_dev_popup_key_format)")"
    index="$(tmux display-message -p -t "$window_id" '#{window_index}')"
    label="$(_dev_window_label "$window_id" "$(tmux display-message -p -t "$window_id" '#{window_name}')")"
    local running="$(_dev_agent_session_of "$ws_id")"
    cur="$(_dev_agent_tool "$origin" "$running")"
    alt="$(_dev_next_ai_tool "$cur")"

    if [[ -z "$choice" ]]; then
        if [[ -t 0 ]]; then
            print -r -- "AI tool for tab ${index} (${label}) — current: ${cur}"
            print -n "Switch to [${alt}] (Enter for ${alt}, or type ${(j: / :)_DEV_AI_TOOLS} / command; q to cancel): "
            read -r choice || return 0
            [[ "$choice" == (q|Q) ]] && return 0
            [[ -n "$choice" ]] || choice="$alt"
            # The prompt can stay open while the agent exits or is replaced.
            running="$(_dev_agent_session_of "$ws_id")"
            cur="$(_dev_agent_tool "$origin" "$running")"
        else
            choice="$alt"
        fi
    fi

    if ! _dev_config_check ai_cmd "$choice"; then
        if [[ -n "$pane" && -t 0 ]]; then
            print -n "Press Enter to close "
            read -r
        fi
        return 1
    fi

    if [[ -n "$running" && "$choice" != "$cur" ]]; then
        local doing="$(_dev_agent_doing "$(_dev_agent_capture "$running" | _dev_agent_screen_state)")"
        if [[ -n "$doing" && ! $force -eq 1 ]]; then
            if [[ ! -t 0 ]]; then
                echo -e "${RED}Error: the agent for tab ${index} ${doing}; pass --force to stop it${NC}"
                return 1
            fi
            print -r -- "Tab ${index} (${label}): its current agent (${cur}) ${doing}; switching stops it"
            print -n "Type y to stop it and switch, anything else to keep it: "
            local answer
            read -r answer
            if [[ "$answer" != (y|Y|yes) ]]; then
                print -r -- "Kept."
                return 0
            fi
        fi
        tmux kill-session -t "=${running}" 2>/dev/null
    fi

    tmux set-option -w -t "$window_id" @dev_ai_cmd "$choice" || return 1
    echo -e "${GREEN}✓ Tab ${index} (${label}) AI tool set to ${choice}${NC}"
    if [[ -n "$client" ]]; then
        tmux run-shell -b "sleep 0.3; zsh ${(qq)DEV_SCRIPT} __popup ai ${(qq)client} ${(qq)origin}"
    fi
    return 0
}

# Whether a message reached the agent: its first characters are on screen,
# and not only in the input box. claude (and agents like it) moves a submitted
# line into the transcript and empties the prompt; text still on the last
# prompt line — `❯`/`›`, or kimi's "│ >" box row — was typed but not taken.
# kimi echoes a submitted line into the transcript with `❯`, above the box, so
# the echo confirms rather than hides delivery. Agents without a prompt line
# only need the text to appear.
_dev_agent_receipt_count() {
    local screen="$1" snippet="${2//[[:space:]]/}" line n=0
    for line in "${(@f)$(_dev_screen_unwrap "$screen")}"; do
        [[ "$line" == *"$snippet"* ]] && (( n++ ))
    done
    print -r -- "$n"
}

_dev_agent_receipt() {
    local screen="$1" snippet="${2//[[:space:]]/}" before="${3:-0}" line last_prompt=""
    (( $(_dev_agent_receipt_count "$screen" "$2") > before )) || return 1
    for line in "${(@f)$(_dev_screen_unwrap "$screen")}"; do
        [[ "$line" == (❯|›)* || "$line" == "│>"* ]] && last_prompt="$line"
    done
    [[ "$last_prompt" != *"$snippet"* ]]
}

# The screen as logical lines, without spaces: claude wraps a long prompt
# itself, onto lines indented by two spaces, with real line breaks that
# capture-pane -J cannot join, and may drop the space it broke at. kimi wraps
# inside its box, the rows starting with │ and the box ending with ╰.
_dev_screen_unwrap() {
    local line joined="" in_prompt=0 kimi_box=0
    local -a out
    for line in "${(@f)1}"; do
        if (( in_prompt )) && { [[ "$line" == "  "[^[:space:]]* ]] ||
                { (( kimi_box )) && [[ "${line# }" == │* && "${line# }" != ╰* ]]; }; }; then
            joined+="${line//[[:space:]]/}"
            continue
        fi
        (( in_prompt )) && out+=("$joined")
        local stripped="${line#"${line%%[![:space:]]*}"}"
        if [[ "$stripped" == (❯|›)* ]]; then
            in_prompt=1 kimi_box=0 joined="${stripped//[[:space:]]/}"
        elif [[ "$stripped" == "│ >"* ]]; then
            in_prompt=1 kimi_box=1 joined="${stripped//[[:space:]]/}"
        else
            in_prompt=0 kimi_box=0
            out+=("${line//[[:space:]]/}")
        fi
    done
    (( in_prompt )) && out+=("$joined")
    print -rl -- "${out[@]}"
}

_dev_agent_send() {
    local ws="$1" file="" confirm=1 timeout=15 force=0
    shift
    local -a words
    while (( $# )); do
        case "$1" in
            --file) _dev_need_value "$1" $# || return 1; file="$2"; shift 2 ;;
            --no-confirm) confirm=0; shift ;;
            --force) force=1; shift ;;
            --timeout) _dev_need_value "$1" $# || return 1; timeout="$2"; shift 2 ;;
            *) words+=("$1"); shift ;;
        esac
    done
    local text="${(j: :)words}"
    if [[ -z "$ws" || ( -z "$file" && -z "$text" ) ]]; then
        echo -e "${RED}Usage: dev agent send <tab|label|path> (--file <brief> | <text>) [--no-confirm] [--timeout <s>] [--force]${NC}"
        return 1
    fi
    if [[ "$timeout" != <-> ]]; then
        echo -e "${RED}Error: --timeout takes seconds, not '${timeout}'${NC}"
        return 1
    fi
    local repo grid_session index session
    _dev_agent_grid || return 1
    index="$(_dev_agent_resolve "$ws")" || return 1
    local ws_id="$(tmux show-options -w -t "=${grid_session}:${index}" -qv @dev_ws_id)"
    # Never starts one implicitly: a brief to the wrong, fresh agent is worse
    # than an error.
    if ! session="$(_dev_agent_session_of "$ws_id")"; then
        echo -e "${RED}Error: no agent running for tab ${index}; start one with 'dev agent start ${index}'${NC}"
        return 1
    fi
    # Inspect the same pane that will receive the keys, even if a different
    # pane is active. Never fall back to a shell if the recorded pane died.
    local pane
    if ! pane="$(_dev_agent_pane "$session")"; then
        echo -e "${RED}Error: the agent pane for tab ${index} is gone${NC}"
        return 1
    fi
    # Keys typed while the agent shows a question answer it: "2 tests fail"
    # would pick option 2, and Enter on a trust dialog can pick "No, exit".
    local screen="$(tmux capture-pane -p -t "$pane" 2>/dev/null)"
    local state="$(print -r -- "$screen" | _dev_agent_screen_state)"
    if [[ -n "$factory_window" ]]; then
        local actual="$(tmux display-message -p -t "=${grid_session}:${index}" '#{window_id}')"
        local branch="$(git rev-parse --abbrev-ref HEAD 2>/dev/null)"
        [[ "$branch" == HEAD ]] && branch="HEAD@$(git rev-parse HEAD)"
        if [[ "$ws_id" != "$factory_stamp" || "$actual" != "$factory_window" || "$branch" != "$factory_branch" ||
              "$(git rev-parse HEAD 2>/dev/null)" != "$factory_head" || "$state" != idle ]]; then
            print -u2 -- "Workspace changed or agent not idle ($state). No brief sent."
            return 1
        fi
    fi
    if (( ! force )) && [[ "$state" == waiting ]]; then
        local question="$(print -r -- "$screen" | _dev_agent_screen_question)"
        echo -e "${RED}Not sent: tab ${index}'s agent is waiting for an answer${question:+ (${question})}${NC}"
        echo -e "${YELLOW}Answer it in its popup (prefix a), or pass --force to type into it anyway${NC}"
        return 1
    fi
    # A tool whose screens dev knows reads unknown when it shows one dev has
    # not seen, such as a new version's permission prompt, and keys typed
    # there answer it. Another tool's screen is never read, so it is sent.
    local tool="${$(_dev_agent_tool "=${grid_session}:${index}" "$session"):t}"
    if (( ! force )) && [[ "$state" == unknown ]] && (( ${_DEV_AI_TOOLS[(Ie)$tool]} )); then
        echo -e "${RED}Not sent: dev cannot read tab ${index}'s ${tool} screen, which may be asking something${NC}"
        echo -e "${YELLOW}Look in its popup (prefix a), or pass --force to type into it anyway${NC}"
        return 1
    fi

    # Long or multi-line text arrives truncated when pasted into an agent's
    # input, so it goes to a file and one short line points at it.
    local line
    if [[ -n "$file" ]]; then
        if [[ ! -r "$file" ]]; then
            echo -e "${RED}Error: cannot read ${file}${NC}"
            return 1
        fi
        line="Read and follow the instructions in ${file:A}"
    elif (( ${#text} > 500 )) || [[ "$text" == *$'\n'* ]]; then
        local dir="${XDG_STATE_HOME:-$HOME/.local/state}/dev-session-manager/briefs"
        mkdir -p "$dir" || return 1
        file="$(mktemp "${dir}/${ws_id}-XXXXXXXX")" || return 1
        print -r -- "$text" > "$file" || return 1
        line="Read and follow the instructions in ${file}"
    else
        line="$text"
    fi

    # The end of the line is what is unique to it — every pointer starts
    # "Read and follow the instructions in" — and only a new occurrence counts:
    # an earlier brief still on screen must not confirm this one.
    local snippet="${line[-40,-1]}"
    local before="$(_dev_agent_receipt_count "$(tmux capture-pane -p -J -t "$pane")" "$snippet")"
    # Text and Enter are separate key events: text sent with its Enter in one
    # call can sit in the input box unsubmitted. Each send is checked: tmux can
    # refuse one ("no current client") and carry on.
    [[ -n "$factory_window" ]] && factory_typing=1
    if ! tmux send-keys -t "$pane" -l -- "$line" || ! tmux send-keys -t "$pane" Enter; then
        echo -e "${RED}Error: could not type into tab ${index}'s agent (tmux send-keys failed)${NC}"
        return 1
    fi
    if (( ! confirm )); then
        echo -e "${YELLOW}Sent to tab ${index} (unconfirmed)${NC}"
        return 0
    fi
    local i
    for (( i = 0; i < timeout * 4; i++ )); do
        if _dev_agent_receipt "$(tmux capture-pane -p -J -t "$pane")" "$snippet" "$before"; then
            echo -e "${GREEN}✓ Delivered to tab ${index}${NC}"
            return 0
        fi
        sleep 0.25
    done
    echo -e "${RED}✗ Not confirmed: the message did not appear in tab ${index}'s agent within ${timeout}s${NC}"
    return 1
}

_dev_json_str() {
    local value="$1"
    value="${value//\\/\\\\}"
    value="${value//\"/\\\"}"
    value="${value//$'\n'/\\n}"
    value="${value//$'\t'/\\t}"
    value="${value//[[:cntrl:]]/}"
    print -rn -- "\"${value}\""
}

_dev_json_optional() {
    if [[ -n "$1" ]]; then
        _dev_json_str "$1"
    else
        print -rn -- null
    fi
}

# Status, dashboard and watch share one row per workspace, separated by US.
# --watch emits just window ID, index, label, agent, context and detail.
# Otherwise the first eight fields are index, label, path, branch, changes, agent, ctx
# and detail. Then come the tool, conversation id, HEAD, upstream, ahead and behind.
_dev_agent_rows() {
    # Each tab's git status and agent screen are read at once rather than in
    # turn: on a large repo each git status alone is a tenth of a second.
    # Pipes rather than temp files, so a dashboard closed mid-read leaves
    # nothing behind.
    local -a table=(${(f)"$(_dev_window_table "$grid_session" "${2:-}")"}) fds=()
    local row fd default_cmd
    [[ "$1" == --watch ]] || default_cmd="$(_dev_agent_cfg ai_cmd)"
    for row in "${table[@]}"; do
        exec {fd}< <(_dev_agent_row "$row" "$1")
        fds+=($fd)
    done
    for fd in "${fds[@]}"; do
        cat <&$fd
        exec {fd}<&-
    done
}

_dev_agent_row() {
    local window_id index name workspace ws_id started branch changes agent detail ctx session screen us=$'\x1f'
    IFS="$us" read -r window_id index workspace ws_id started name <<< "$1"
    [[ -n "$workspace" ]] || return 0
    local -a git_fields=("" "" "" "")
    local tool sid running_tool
    if session="$(_dev_agent_session_of "$ws_id")"; then
        screen="$(_dev_agent_capture "$session")"
        agent="$(print -r -- "$screen" | _dev_agent_screen_state)"
        ctx="$(print -r -- "$screen" | _dev_agent_screen_ctx)"
        [[ "$agent" == waiting ]] && detail="$(print -r -- "$screen" | _dev_agent_screen_question)"
    elif [[ "$started" == 1 ]]; then
        agent=dead
    else
        agent=none
    fi
    # The watcher needs only identity and screen state. Avoid a full git
    # status of every worktree on every poll.
    if [[ "$2" == --watch ]]; then
        print -r -- "${window_id}${us}${index}${us}${name}${us}${agent}${us}${ctx}${us}${detail}"
        return
    fi
    _dev_workspace_git "$workspace" --lane
    IFS='|' read -r tool sid <<< "$(tmux display-message -p -t "$window_id" '#{@dev_ai_cmd}|#{@dev_agent_sid}')"
    [[ -n "$session" ]] && running_tool="$(tmux show-options -qv -t "=${session}:" @dev_agent_tool 2>/dev/null)"
    tool="${running_tool:-${tool:-$default_cmd}}"
    if [[ "$2" == --board ]]; then
        local reason="$(_dev_lane_attention "$changes" "$agent" "$ctx" "$git_fields[4]")"
        print -rn -- "${board_sid}${us}${window_id}${us}${board_repo}${us}${reason}${us}"
        detail="" sid=""
    fi
    print -r -- "${index}${us}${name}${us}${workspace}${us}${branch}${us}${changes}${us}${agent}${us}${ctx}${us}${detail}${us}${tool}${us}${sid}${us}${(pj:\x1f:)git_fields}"
}

# Use the current observation, not a possibly stale watch notification.
_dev_lane_attention() {
    if [[ "$1" != <-> ]]; then
        print -r -- "$1"
    elif [[ "$2" == (dead|unknown|waiting) ]]; then
        print -r -- "$2"
    elif [[ "$3" == <-> ]] && (( $3 >= 90 )); then
        print -r -- context
    elif [[ "$4" == <-> ]] && (( $4 > 0 )); then
        print -r -- behind
    fi
}

# Stable tmux ids survive renumbering. Only sessions stamped by dev are grids.
_dev_board_rows() {
    local board_sid board_repo grid_session
    while IFS='|' read -r board_sid grid_session; do
        [[ -n "$1" && "$board_sid" != "$1" ]] && continue
        board_repo="$(_dev_text_get -t "$board_sid" @dev_grid)"
        [[ -n "$board_repo" ]] || continue
        _dev_agent_rows --board "$2"
    done < <(tmux list-sessions -F '#{session_id}|#{session_name}' 2>/dev/null)
    return 0
}

_dev_agent_status() {
    local json=0 lanes=0 attention=0 opt
    for opt in "$@"; do
        case "$opt" in
            --json) json=1 ;;
            --lanes) lanes=1 ;;
            --attention) lanes=1 attention=1 ;;
            *) echo -e "${RED}Error: unknown option $opt${NC}" >&2; return 1 ;;
        esac
    done
    local repo grid_session
    _dev_agent_grid || return 1
    local us=$'\x1f'
    local -a rows=(${(f)"$(_dev_agent_rows)"})
    local row index name workspace branch changes agent ctx detail width=9 bwidth=6 state
    local tool sid oid upstream ahead behind reason extra="" counts
    local twidth=4
    for row in "${rows[@]}"; do
        IFS="$us" read -r index name workspace branch changes agent ctx detail tool sid oid upstream ahead behind <<< "$row"
        (( ${#name} > width )) && width=${#name}
        (( ${#branch} > bwidth )) && bwidth=${#branch}
        (( ${#tool} > twidth )) && twidth=${#tool}
    done
    if (( lanes && ! json )); then
        printf "  %-3s %-${width}s  %-${bwidth}s  %-10s %-${twidth}s  %-8s %-4s %-9s %-9s %-10s %s\n" "#" "workspace" "branch" "state" "tool" "agent" "ctx" "HEAD" "+/-" "attention" "upstream"
    elif (( ! json )); then
        printf "  %-3s %-${width}s  %-${bwidth}s  %-10s %-8s %-12s %-40s %s\n" "#" "workspace" "branch" "state" "agent" "updated" "conversation" "detail"
    fi
    local updated title last first conversation
    for row in "${rows[@]}"; do
        IFS="$us" read -r index name workspace branch changes agent ctx detail tool sid oid upstream ahead behind <<< "$row"
        if (( lanes )); then
            reason="$(_dev_lane_attention "$changes" "$agent" "$ctx" "$behind")"
            (( attention )) && [[ -z "$reason" ]] && continue
        fi
        state="$changes"
        if (( ! json )) && [[ "$changes" == <-> ]]; then
            (( changes )) && state="${changes} changed" || state=clean
        fi
        if (( lanes && ! json )); then
            counts="-"
            [[ -n "$ahead" ]] && counts="+${ahead}/-${behind}"
            printf "  %-3s %-${width}s  %-${bwidth}s  %-10s %-${twidth}s  %-8s %-4s %-9s %-9s %-10s %s\n" \
                "$index" "$name" "$branch" "$state" "$tool" "$agent" "${ctx:+${ctx}%}" "${oid[1,8]:--}" "$counts" "${reason:--}" "${upstream:--}"
            [[ -n "$detail" ]] && print -r -- "      $detail"
            continue
        fi
        updated="" title="" last="" first=""
        if [[ "${tool:t}" == claude && -n "$sid" ]]; then
            IFS="$us" read -r updated title last first <<< "$(_dev_conversation_summary "$sid")"
        fi
        if (( json )); then
            # dirty is a count, or null when git could not say.
            [[ "$changes" == <-> ]] && state="$changes" || state=null
            if (( lanes )); then
                extra=",\"tool\":$(_dev_json_str "$tool"),\"head\":$(_dev_json_optional "$oid")"
                extra+=",\"upstream\":$(_dev_json_optional "$upstream"),\"ahead\":${ahead:-null},\"behind\":${behind:-null}"
                extra+=",\"attention\":$(_dev_json_optional "$reason")"
            fi
            print -r -- "{\"tab\":${index},\"label\":$(_dev_json_str "$name"),\"path\":$(_dev_json_str "$workspace"),\"branch\":$(_dev_json_str "$branch"),\"dirty\":${state},\"agent\":\"${agent}\",\"detail\":$(_dev_json_str "$detail"),\"ctx\":${ctx:-null},\"updated\":$(_dev_json_optional "$updated"),\"title\":$(_dev_json_optional "$title"),\"last_prompt\":$(_dev_json_optional "$last"),\"first_prompt\":$(_dev_json_optional "$first")${extra}}"
        else
            conversation="$(_dev_conversation_name "$title" "$last" "$first")"
            printf "  %-3s %-${width}s  %-${bwidth}s  %-10s %-8s %-12s %s %s\n" "$index" "$name" "$branch" "$state" "$agent" "${updated:--}" "$(_dev_fit "${conversation:--}" 40)" "${detail}${ctx:+ (ctx ${ctx}%)}"
        fi
    done
}

# Status, compared over time. Edge-triggered: one event per change, never one
# per poll. A heartbeat lists every workspace even when nothing changed, and a
# final line says the watch stopped and why, so silence never means all clear.
# Read-only, except --notify's attention marker on a tab.
_dev_agent_watch() {
    # Local traps: on a sourced install the watch runs in the user's own
    # shell, and an INT trap left behind would hijack every later Ctrl-C.
    setopt localoptions localtraps
    zmodload zsh/datetime
    local interval=10 every=1800 for_secs=0 for_given=0 json=0 notify=0 ctx_limit=90
    while (( $# )); do
        case "$1" in
            --interval) _dev_need_value "$1" $# || return 1; interval="$2"; shift 2 ;;
            --every) _dev_need_value "$1" $# || return 1; every="$2"; shift 2 ;;
            --for) _dev_need_value "$1" $# || return 1; for_secs="$2" for_given=1; shift 2 ;;
            --ctx) _dev_need_value "$1" $# || return 1; ctx_limit="$2"; shift 2 ;;
            --json) json=1; shift ;;
            --notify) notify=1; shift ;;
            *) echo -e "${RED}Error: unknown option $1${NC}"; return 1 ;;
        esac
    done
    # Each feeds the loop's arithmetic: "abc" there is 0, and the watch then
    # polled as fast as it could.
    local opt value
    for opt value in --interval "$interval" --every "$every" --ctx "$ctx_limit"; do
        _dev_positive_number "$opt" "$value" || return 1
    done
    (( for_given )) && { _dev_positive_number --for "$for_secs" || return 1; }
    local repo grid_session
    _dev_agent_grid || return 1
    local watch_cmd="$(_dev_cfg watch_cmd)"
    local started_at=$EPOCHSECONDS last_beat=$EPOCHSECONDS reason="ended"

    _dev_watch_emit() {
        local event="$1" ws="$2" from="$3" to="$4" detail="$5" ts="$(strftime '%Y-%m-%dT%H:%M:%S' $EPOCHSECONDS)"
        if (( json )); then
            print -r -- "{\"ts\":\"${ts}\",\"event\":\"${event}\",\"ws\":$(_dev_json_str "$ws"),\"from\":$(_dev_json_str "$from"),\"to\":$(_dev_json_str "$to"),\"detail\":$(_dev_json_str "$detail")}"
        else
            case "$event" in
                change) print -r -- "${ts}  tab ${ws}: ${from} → ${to}${detail:+  ${detail}}" ;;
                *) print -r -- "${ts}  ${event}: ${detail}" ;;
            esac
        fi
    }

    _dev_watch_beat() {
        local -a parts
        local key
        for key in ${(on)${(k)summary}}; do
            parts+=("${summary[$key]}")
        done
        _dev_watch_emit heartbeat "*" "" "" "${(j:, :)parts}"
        if [[ -n "$watch_cmd" ]]; then
            local out rc line
            out="$(cd "$repo" && sh -c "$watch_cmd" 2>&1)"
            rc=$?
            for line in ${(f)out}; do
                _dev_watch_emit repo "*" "" "" "$line"
            done
            (( rc )) && _dev_watch_emit repo "*" "" "" "watch_cmd failed (exit ${rc})"
        fi
    }

    # Window IDs survive moves and renumbering. Only human-facing events
    # and the sorted heartbeat use the current tab number.
    local -A prev_state prev_over summary
    local row id index name agent ctx detail us=$'\x1f'
    for row in ${(f)"$(_dev_agent_rows --watch)"}; do
        IFS="$us" read -r id index name agent ctx detail <<< "$row"
        summary[$index]="$index $name $agent"
        prev_state[$id]="$agent"
        [[ -n "$ctx" ]] && (( ctx >= ctx_limit )) && prev_over[$id]=1
    done
    trap 'reason="terminated"; return 143' TERM
    trap 'reason="interrupted"; return 130' INT
    {
        _dev_watch_beat
        while true; do
            if (( for_secs && EPOCHSECONDS - started_at >= for_secs )); then
                reason="--for elapsed"
                break
            fi
            sleep "$interval"
            local -A seen=()
            summary=()
            for row in ${(f)"$(_dev_agent_rows --watch)"}; do
                IFS="$us" read -r id index name agent ctx detail <<< "$row"
                seen[$id]=1
                summary[$index]="$index $name $agent"
                if [[ "${prev_state[$id]:-none}" != "$agent" ]]; then
                    _dev_watch_emit change "$index" "${prev_state[$id]:-none}" "$agent" "$detail"
                    if (( notify )) && [[ "$agent" == (waiting|idle|dead|unknown) ]]; then
                        tmux set-option -w -t "$id" @dev_attention "$agent"
                        tmux display-message "dev: tab ${index} (${name}) is ${agent}" 2>/dev/null
                    fi
                fi
                prev_state[$id]="$agent"
                if [[ -n "$ctx" ]] && (( ctx >= ctx_limit )); then
                    if [[ -z "${prev_over[$id]}" ]]; then
                        _dev_watch_emit context "$index" "" "" "tab ${index} context ${ctx}% (≥ ${ctx_limit}%)"
                        prev_over[$id]=1
                    fi
                else
                    prev_over[$id]=""
                fi
            done
            for id in ${(k)prev_state}; do
                (( ${+seen[$id]} )) || unset "prev_state[$id]" "prev_over[$id]"
            done
            if (( EPOCHSECONDS - last_beat >= every )); then
                _dev_watch_beat
                last_beat=$EPOCHSECONDS
            fi
        done
    } always {
        _dev_watch_emit stopped "*" "" "" "watch stopped: ${reason}"
    }
}

# ─── prefix S (the coordinator) and prefix O (the overview) ───

# The repo of the grid a pane belongs to: its own session's stamp, the
# coordinator's, or — inside a popup — that of the pane its workspace started
# from. Empty outside a grid.
_dev_grid_of_pane() {
    local pane="$1" repo origin
    repo="$(_dev_text_get -t "$pane" @dev_grid)"
    [[ -n "$repo" ]] || repo="$(_dev_text_get -t "$pane" @dev_coordinator_of)"
    if [[ -z "$repo" ]]; then
        origin="$(tmux display-message -p -t "$pane" '#{@dev_origin}' 2>/dev/null)"
        [[ -n "$origin" ]] && repo="$(_dev_text_get -t "$origin" @dev_grid)"
    fi
    print -r -- "$repo"
}

_dev_tell() {
    local client="$1" message="$2"
    if [[ -n "$client" ]]; then
        tmux display-message -c "$client" "$message"
    else
        print -r -- "$message" >&2
    fi
}

# One coordinator per grid: an ordinary agent, started in the repo root with
# DEV_GRID set so its own `dev agent ...` calls find this grid from anywhere.
# Stamped as a child of the grid, so `dev grid kill` takes it too.
_dev_coordinator() {
    local pane="$1" client="$2" repo grid_session name
    repo="$(_dev_grid_of_pane "$pane")"
    grid_session="$(_dev_grid_session "$repo")"
    if [[ -z "$repo" || -z "$grid_session" ]]; then
        _dev_tell "$client" "No grid here — run 'dev grid' in a repo first"
        return 1
    fi
    name="$(_dev_coordinator_name "$grid_session")"
    if [[ "$(tmux display-message -p -t "$pane" '#{session_name}')" == "$name" ]]; then
        _dev_tell "$client" "Already in the coordinator"
        return 0
    fi
    # From a key in another popup (a client to move); a call with no client
    # has no popup to close and just finds the grid's coordinator.
    local here="$(tmux display-message -p -t "$pane" '#{session_id}')"
    if [[ -n "$client" && -n "$(tmux show-options -t "$here" -qv @dev_parent)" ]]; then
        _dev_reopen "$client" "$here" "$pane" __coordinator "$pane" "$client"
        return
    fi
    # new-session is the lock: of two presses at once, one fails as a
    # duplicate and simply opens what the other made.
    if tmux new-session -d -s "$name" -c "$repo" -e "DEV_GRID=${repo}" 2>/dev/null; then
        tmux set-option -t "=${name}:" @dev_parent "$(tmux display-message -p -t "=${grid_session}:" '#{session_id}')"
        _dev_text_set -t "=${name}:" @dev_coordinator_of "$repo"
        _dev_text_set -w -t "=${name}:" @dev_workspace "$repo"
        tmux set-option -w -t "=${name}:" @dev_ws_id "$name"
        tmux set-option -w -t "=${name}:" @dev_popup_kind coordinator
        _dev_stamp_agent "=${name}:" "$(_dev_coordinator_key "$repo")"
        local coord_pane="$(tmux display-message -p -t "=${name}:" '#{pane_id}')"
        tmux respawn-pane -k -t "$coord_pane" "zsh ${(qq)DEV_SCRIPT} __agent ${(qq)coord_pane}"
    elif ! tmux has-session -t "=${name}" 2>/dev/null; then
        # Not the race (the other press made it): creating it failed.
        _dev_tell "$client" "Could not start the coordinator for ${grid_session}"
        return 1
    fi
    [[ -n "$client" ]] && tmux display-popup -c "$client" -w 90% -h 90% -b single \
        -T " coordinator · ${grid_session} " -E "tmux attach-session -t '=${name}'"
    return 0
}

# ─── prefix O: the dashboard ───

# Box drawing needs a UTF-8 locale to be measured in characters, not bytes
# (CI and many servers run in C). Picks one if the current locale is not.
_dev_utf8_locale() {
    [[ "${#${:-─}}" == 1 ]] && return 0
    local candidate
    for candidate in C.UTF-8 en_US.UTF-8 UTF-8; do
        LC_ALL="$candidate" 2>/dev/null
        [[ "${#${:-─}}" == 1 ]] && return 0
    done
    return 1
}

# Text cut to exactly n columns: padded, or shortened with an ellipsis.
_dev_fit() {
    local text="$1" n="$2"
    (( n <= 0 )) && return
    if (( ${#text} > n )); then
        print -rn -- "${text[1,n-1]}…"
    else
        print -rn -- "${(r:n:: :)text}"
    fi
}

# One frame of the dashboard: a header, the grid drawn as a tree (the
# coordinator at the root, a branch per tab with its agent under it), and the
# keys. Colour only on the state word, added after the text is cut, so it
# never changes a line's width.
_dev_dashboard_frame() {
    setopt localoptions
    local LC_ALL="$LC_ALL"
    _dev_utf8_locale
    local grid_session="$1" width="${2:-100}" selected="${3:-0}" us=$'\x1f'
    # Rows the caller already read, so a key press redraws without reading
    # every worktree again.
    local -a rows
    if (( $# >= 4 )); then
        rows=(${(f)4})
    else
        rows=(${(f)"$(_dev_agent_rows)"})
    fi
    local row index name workspace branch changes agent ctx detail running=0 name_w=0
    local tool sid oid upstream ahead behind
    for row in "${rows[@]}"; do
        IFS="$us" read -r index name workspace branch changes agent ctx detail tool sid oid upstream ahead behind <<< "$row"
        [[ "$agent" != (none|dead) ]] && (( running++ ))
        (( ${#name} > name_w )) && name_w=${#name}
    done
    (( name_w > width / 3 )) && name_w=$(( width / 3 ))
    local header="${grid_session} · $(_dev_plural ${#rows} tab) · $(_dev_plural $running "agent") running · $(date +%H:%M)"
    print -r -- "$(_dev_fit " $header" "$width")"
    print

    local reset=$'\e[0m'
    local -A colour=(
        working $'\e[32m' waiting $'\e[1;33m' idle $'\e[37m'
        dead $'\e[31m' none $'\e[2m' unknown $'\e[35m'
    )
    local -A icon=(working ● waiting ● idle ◐ dead ✕ none ○ unknown '?')

    # The root: the grid's coordinator, if prefix S has started one.
    local coord="coord-${grid_session#${DEV_SESSION_PREFIX}}" coord_state root="◇" root_text
    if tmux has-session -t "=${coord}" 2>/dev/null; then
        root="◆"
        coord_state="$(_dev_agent_capture "$coord" | _dev_agent_screen_state)"
        root_text="${icon[$coord_state]:-?} ${(U)coord_state}"
    else
        coord_state=none
        root_text="${icon[none]} not started (prefix $(_dev_cfg key_coordinator))"
    fi
    local root_prefix=" ${root} coordinator · "
    print -r -- "${root_prefix}${colour[$coord_state]:-}$(_dev_fit "$root_text" $(( width - ${#root_prefix} )))${reset}"
    (( ${#rows} )) && print -r -- " │"

    local k branch_mark stem changes_text state_plain tab_cmd conversation default_cmd="$(_dev_agent_cfg ai_cmd)"
    for (( k = 1; k <= ${#rows}; k++ )); do
        IFS="$us" read -r index name workspace branch changes agent ctx detail tool sid oid upstream ahead behind <<< "${rows[k]}"
        if (( k == ${#rows} )); then
            branch_mark="└─" stem="      "
        else
            branch_mark="├─" stem=" │    "
        fi
        [[ "$index" == "$selected" ]] && branch_mark+="▶" || branch_mark+=" "
        if [[ "$changes" == <-> ]]; then
            (( changes )) && changes_text="${changes} changed" || changes_text="clean"
        else
            changes_text="$changes"
        fi
        [[ -n "$ahead" ]] && changes_text+=" · +${ahead}/-${behind}"
        print -r -- " ${branch_mark}$(_dev_fit "${index} $(_dev_fit "$name" $name_w)  ${branch} · ${changes_text}" $(( width - 4 )))"
        tab_cmd="$tool"
        [[ "$tab_cmd" == "$default_cmd" ]] && tab_cmd=""
        case "$agent" in
            none) state_plain="${icon[none]} no agent${tab_cmd:+ · ${tab_cmd}}" ;;
            *) state_plain="${icon[$agent]:-?} ${(U)agent}${tab_cmd:+ · ${tab_cmd}}${ctx:+ · ctx ${ctx}%}" ;;
        esac
        print -r -- "${stem}${colour[$agent]:-}$(_dev_fit "$state_plain" $(( width - 6 )))${reset}"
        [[ -n "$detail" ]] && print -r -- "${stem}$(_dev_fit "\"${detail}\"" $(( width - 6 )))"
        [[ "${tool:t}" == claude && -n "$sid" ]] || continue
        conversation="$(_dev_conversation_line "$(_dev_conversation_summary "$sid")")"
        [[ -n "$conversation" ]] && print -r -- "${stem}${colour[none]}$(_dev_fit "$conversation" $(( width - 6 )))${reset}"
    done
    print
    print -r -- "$(_dev_fit " 1-9 select · Enter go to tab · a open its agent · s start its agent · t switch tool · q close" "$width")"
}

# What a key does, given the selected tab: select N, go N, agent N, start N,
# tool N, quit or none.
_dev_dashboard_key() {
    local key="$1" selected="$2"
    case "$key" in
        [1-9]) print -r -- "select $key" ;;
        $'\n'|$'\r') print -r -- "go $selected" ;;
        a) print -r -- "agent $selected" ;;
        s) print -r -- "start $selected" ;;
        t) print -r -- "tool $selected" ;;
        q|$'\e') print -r -- "quit" ;;
        *) print -r -- "none" ;;
    esac
}

# The dashboard loop, in prefix O's popup: redraw every 2 seconds or on a
# key. It never types into an agent; going to a tab or opening its agent ends
# it, and the popup closes.
_dev_dashboard() {
    local pane="$1" client="$2" repo grid_session
    repo="$(_dev_grid_of_pane "$pane")"
    grid_session="$(_dev_grid_session "$repo")" 2>/dev/null
    if [[ -z "$repo" || -z "$grid_session" ]]; then
        _dev_tell "$client" "No grid here — run 'dev grid' in a repo first"
        return 0
    fi
    local selected="$(tmux display-message -p -t "$pane" '#{window_index}' 2>/dev/null)"
    local key action n size width rows screen fetched=-1 nl=$'\n' eol=$'\e[K\n' notice=""
    # Each frame is drawn over the last one, never after clearing the screen:
    # reading the grid takes long enough that a cleared screen shows as a
    # blank flash on every refresh.
    print -rn -- $'\e[?25l\e[H\e[J Reading the grid…'
    {
        while true; do
            size="$(stty size </dev/tty 2>/dev/null)"
            width="${size##* }"
            [[ "$width" == <-> ]] || width=100
            if (( fetched < 0 || SECONDS - fetched >= 2 )); then
                rows="$(_dev_agent_rows)"
                fetched=$SECONDS
            fi
            screen="$(_dev_dashboard_frame "$grid_session" "$width" "$selected" "$rows")"
            if [[ -n "$notice" ]]; then
                screen+="${nl} ${notice}"
                notice=""
            fi
            print -rn -- $'\e[H'"${screen//$nl/$eol}"$'\e[K\e[J'
            key=""
            read -s -k 1 -t 2 key </dev/tty 2>/dev/null || fetched=-1
            action="$(_dev_dashboard_key "$key" "$selected")"
            n="${action##* }"
            case "$action" in
                select\ *)
                    _dev_tab_exists "$grid_session" "$n" && selected="$n"
                    ;;
                go\ *)
                    tmux select-window -t "=${grid_session}:${n}" 2>/dev/null
                    return 0
                    ;;
                agent\ *)
                    _dev_open_tab_agent "$grid_session" "$n" "$client" && return 0
                    ;;
                start\ *)
                    local result
                    if ! result="$(cd "$repo" && DEV_GRID="$repo" _dev_agent_start "$n" 2>&1)"; then
                        notice="$(_dev_fit "${result%%$'\n'*}" $(( width - 2 )))"
                    fi
                    fetched=-1
                    ;;
                tool\ *)
                    if _dev_tab_exists "$grid_session" "$n"; then
                        # As prefix A: a busy agent is never stopped from one
                        # key; an idle one is stopped, so the tab's next start
                        # runs the new tool.
                        local tool_ws="$(tmux show-options -w -t "=${grid_session}:${n}" -qv @dev_ws_id 2>/dev/null)" tool_session="" doing=""
                        [[ -n "$tool_ws" ]] && tool_session="$(_dev_agent_session_of "$tool_ws" 2>/dev/null)"
                        [[ -n "$tool_session" ]] && doing="$(_dev_agent_doing "$(_dev_agent_capture "$tool_session" | _dev_agent_screen_state)")"
                        if [[ -n "$doing" ]]; then
                            notice="tab ${n}'s agent ${doing} — switch it from its popup (prefix $(_dev_cfg key_agent_switch))"
                        else
                            local cur_cmd="$(_dev_agent_tool "=${grid_session}:${n}" "$tool_session")"
                            [[ -n "$tool_session" ]] && tmux kill-session -t "=${tool_session}" 2>/dev/null
                            tmux set-option -w -t "=${grid_session}:${n}" @dev_ai_cmd "$(_dev_next_ai_tool "$cur_cmd")"
                        fi
                    fi
                    fetched=-1
                    ;;
                quit) return 0 ;;
            esac
        done
    } always {
        print -n $'\e[?25h'
    }
}

# A popup for a command rather than a session: the dashboard and the N and X
# prompts. A command popup has no client of its own for prefix d to detach,
# so the command runs in a throwaway session that the popup attaches: prefix
# d detaches it and the hook ends the session, command and all. Ctrl-C ends
# the command, which ends the session too.
_dev_dialog() {
    local client="$1" pane="$2" title="$3" size="$4"
    shift 4
    local here="$(tmux display-message -p -t "$pane" '#{session_id}' 2>/dev/null)"
    if [[ -n "$client" && -n "$(tmux show-options -t "$here" -qv @dev_parent 2>/dev/null)" ]]; then
        if [[ "$(_dev_text_get -w -t "${here}:" @dev_dialog)" == "$title" ]]; then
            _dev_tell "$client" "Already in this popup"
            return 0
        fi
        _dev_reopen "$client" "$here" "$pane" __dialog "$client" "$pane" "$title" "$size" "$@"
        return
    fi
    local name="dlg-$$" dir
    dir="$(tmux display-message -p -t "$pane" '#{pane_current_path}' 2>/dev/null)"
    tmux new-session -d -s "$name" -c "${dir:-$HOME}" "$@" || return 1
    # Marked as a popup of the tab's session, like the others: the reaper
    # closes it with the session, and a popup key pressed in it hops out.
    tmux set-option -t "=${name}:" @dev_parent "$here"
    tmux set-option -w -t "=${name}:" @dev_popup_kind dialog
    tmux set-option -w -t "=${name}:" @dev_origin "$pane"
    _dev_text_set -w -t "=${name}:" @dev_dialog "$title"
    tmux set-option -t "=${name}:" status off
    tmux set-hook -t "=${name}:" client-detached "kill-session -t '=${name}'"
    tmux display-popup -c "$client" -w "$size" -h "$size" -b single -T " ${title} " \
        -E "tmux attach-session -t '=${name}'" || tmux kill-session -t "=${name}" 2>/dev/null
}

# Goes to a tab and opens its agent, as prefix a there would. The agent's
# popup is opened just after this one closes: one popup cannot open another.
_dev_open_tab_agent() {
    local grid_session="$1" index="$2" client="$3" target_pane ws_id session
    # Its popup would start an agent that no stamp leads back to.
    if [[ -z "$(_dev_text_get -w -t "=${grid_session}:${index}" @dev_workspace)" ]]; then
        [[ -n "$client" ]] && tmux display-message -c "$client" "Tab ${index} is not a workspace: it has no agent"
        return 1
    fi
    tmux select-window -t "=${grid_session}:${index}" 2>/dev/null || return 1
    target_pane="$(tmux display-message -p -t "=${grid_session}:${index}" '#{pane_id}')"
    ws_id="$(tmux show-options -w -t "=${grid_session}:${index}" -qv @dev_ws_id)"
    local -a spec=("${(@f)$(_dev_popup_spec ai)}")
    tmux run-shell -t "$target_pane" "$(_dev_popup_script ai "${spec[1]}" "${spec[2]}" nodisplay)"
    session="$(_dev_agent_session_of "$ws_id")" || return 1
    [[ -n "$client" ]] && tmux run-shell -b "sleep 0.3; tmux display-popup -c ${(qq)client} -w 90% -h 90% -b single -T ' ${ws_id} ' -E \"tmux attach-session -t '=${session}'\""
    return 0
}

# Read from the window list: `display-message -t =session:7` exits 0 even
# when the session has no window 7.
_dev_tab_exists() {
    tmux list-windows -t "=$1:" -F '#{window_index}' 2>/dev/null | grep -qx -- "$2"
}

# prefix 1-9 inside an agent popup or the coordinator: close it and open tab
# N's agent in the client that showed it. That client is not named anywhere,
# so it is the parent session's client with the latest activity: the keys
# typed into a popup arrive through it.
_dev_switch_agent() {
    local index="$1" inner="$2" popup_session="$3" parent parent_name ws_id outer
    parent="$(tmux show-options -t "$popup_session" -qv @dev_parent)"
    parent_name="$(tmux display-message -p -t "$parent" '#{session_name}' 2>/dev/null)"
    if [[ -z "$parent" || -z "$parent_name" ]]; then
        _dev_tell "$inner" "This popup's tabs are gone"
        return 1
    fi
    if ! _dev_tab_exists "$parent_name" "$index"; then
        _dev_tell "$inner" "No tab ${index}"
        return 0
    fi
    ws_id="$(tmux show-options -w -t "=${parent_name}:${index}" -qv @dev_ws_id)"
    # A window the user made in the grid (prefix c) has no workspace, so no
    # agent: this popup stays rather than closing for nothing.
    if [[ -z "$(_dev_text_get -w -t "=${parent_name}:${index}" @dev_workspace)" ]]; then
        _dev_tell "$inner" "Tab ${index} is not a workspace: it has no agent"
        return 0
    fi
    if [[ -n "$ws_id" && "$(tmux show-options -w -t "$popup_session" -qv @dev_ws_id)" == "$ws_id" ]]; then
        _dev_tell "$inner" "Already in this popup"
        return 0
    fi
    outer="$(tmux list-clients -t "$parent" -F '#{client_activity} #{client_name}' | sort -rn | head -1)"
    outer="${outer#* }"
    if [[ -z "$outer" ]]; then
        _dev_tell "$inner" "No client shows ${parent_name}"
        return 1
    fi
    tmux detach-client -t "$inner"
    _dev_open_tab_agent "$parent_name" "$index" "$outer"
}

# The client showing a popup and the tab pane it belongs to, as "client pane".
# The client is the parent session's with the latest activity: the keys typed
# into a popup arrive through it. The pane is the one the popup was opened
# from, or the parent's current pane when that is gone or was never recorded.
_dev_popup_host() {
    local popup_session="$1" parent origin outer target
    parent="$(tmux show-options -t "$popup_session" -qv @dev_parent)"
    [[ -n "$parent" ]] && tmux has-session -t "$parent" 2>/dev/null || return 1
    outer="$(tmux list-clients -t "$parent" -F '#{client_activity} #{client_name}' | sort -rn | head -1)"
    outer="${outer#* }"
    [[ -n "$outer" ]] || return 1
    origin="$(tmux show-options -w -t "${popup_session}:" -qv @dev_origin)"
    if _dev_pane_exists "$origin"; then
        target="$origin"
    else
        target="$(tmux display-message -p -t "$parent" '#{pane_id}')"
    fi
    print -r -- "${outer} ${target}"
}

# Closes the popup a key was pressed in and runs `dev <args>` once it has
# gone, for the client that showed it and the tab it belonged to: the inner
# client and pane in the args are swapped for those. One popup cannot open
# another, and a popup inside a popup takes a detach per level to leave.
_dev_reopen() {
    local inner="$1" popup_session="$2" pane="$3" host outer target arg
    shift 3
    if ! host="$(_dev_popup_host "$popup_session")"; then
        _dev_tell "$inner" "This popup's tab is gone"
        return 1
    fi
    outer="${host% *}" target="${host#* }"
    local -a args=()
    for arg in "$@"; do
        case "$arg" in
            "$inner") args+=("$outer") ;;
            "$pane") args+=("$target") ;;
            *) args+=("$arg") ;;
        esac
    done
    tmux detach-client -t "$inner"
    tmux run-shell -b "sleep 0.3; zsh ${(qq)DEV_SCRIPT} ${(j: :)${(@qq)args}}"
}

# A popup key (terminal, agent, git, kb) pressed inside another dev popup.
_dev_hop() {
    local prefix="$1" inner="$2" popup_session="$3"
    if [[ "$(tmux show-options -w -t "${popup_session}:" -qv @dev_popup_kind)" == "$prefix" ]]; then
        _dev_tell "$inner" "Already in this popup"
        return 0
    fi
    _dev_reopen "$inner" "$popup_session" "{pane}" __popup "$prefix" "$inner" "{pane}"
}

# Opens a popup key's popup for a pane, in a given client: what the key does
# in that pane, without a key press to carry the client.
_dev_popup_open() {
    local prefix="$1" client="$2" pane="$3" key session
    local -a spec=("${(@f)$(_dev_popup_spec "$prefix")}")
    (( ${#spec} )) || return 1
    tmux run-shell -t "$pane" "$(_dev_popup_script "$prefix" "${spec[1]}" "${spec[2]}" nodisplay)"
    key="$(tmux display-message -p -t "$pane" "$(_dev_popup_key_format)")"
    if [[ "$prefix" != ai ]] || ! session="$(_dev_agent_session_of "$key")"; then
        session="${prefix}-${key}${spec[2]:+-${spec[2]}}"
    fi
    tmux display-popup -c "$client" -w 90% -h 90% -b single -T " ${key} " \
        -E "tmux attach-session -t '=${session}'"
}

# Run directly if executed (not sourced), set up keybindings if sourced
if [[ "${zsh_eval_context[-1]}" != "file" ]]; then
    dev "$@"
else
    # Loading dev never fails a shell's startup: with no tmux server yet there
    # is simply nothing to bind.
    _dev_setup_popup_keybindings || true
fi
