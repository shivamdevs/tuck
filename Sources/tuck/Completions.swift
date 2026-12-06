// Shell completion scripts for `tuck completion zsh|bash|fish`. Clip IDs are
// completed from `tuck __ids`, which prints "ID<TAB>title" for recent clips.

let commandList: [(String, String)] = [
    ("ls", "List recent clips"),
    ("search", "Search clips"),
    ("get", "Print a clip"),
    ("copy", "Put a clip back on the clipboard"),
    ("add", "Save text as a clip"),
    ("pin", "Pin clips"),
    ("unpin", "Unpin clips"),
    ("del", "Delete clips"),
    ("clear", "Delete unpinned clips"),
    ("pause", "Pause capture in the app"),
    ("resume", "Resume capture"),
    ("open", "Open the quick panel"),
    ("stats", "Storage use by category"),
    ("path", "Print the history folder"),
    ("completion", "Print a shell completion script"),
    ("version", "Print the version"),
    ("help", "Show help"),
]

let idCommands = "get copy pin unpin del"

let zshCompletion = """
#compdef tuck
# zsh completion for tuck

_tuck_ids() {
  local -a ids
  local line
  for line in "${(@f)$(tuck __ids 2>/dev/null)}"; do
    ids+=("${line%%$'\\t'*}:${line#*$'\\t'}")
  done
  _describe -t clips 'clip' ids
}

_tuck() {
  local -a cmds
  cmds=(
\(commandList.map { "    '\($0.0):\($0.1)'" }.joined(separator: "\n"))
  )
  if (( CURRENT == 2 )); then
    _describe -t commands 'tuck command' cmds
    return
  fi
  case $words[2] in
    get) _arguments '*--reveal[print a secret after Touch ID]' '*: :_tuck_ids' ;;
    copy|pin|unpin|del|delete|rm) _tuck_ids ;;
    ls|list) _arguments '-n[number of clips]:count' '--kind[kind]:kind:(text code url color image file secret media)' '--pinned[pinned only]' '--json[JSON output]' ;;
    search|find) _arguments '-n[number of clips]:count' '--json[JSON output]' '*:query:(app: kind:code kind:url kind:image is:pinned is:secret)' ;;
    clear) _arguments '--all[pinned clips too]' ;;
    stats) _arguments '--json[JSON output]' ;;
    completion) _values 'shell' zsh bash fish ;;
  esac
}

_tuck "$@"
"""

let bashCompletion = """
# bash completion for tuck
_tuck() {
  local cur=${COMP_WORDS[COMP_CWORD]}
  if (( COMP_CWORD == 1 )); then
    COMPREPLY=($(compgen -W "\(commandList.map(\.0).joined(separator: " "))" -- "$cur"))
    return
  fi
  case ${COMP_WORDS[1]} in
    \(idCommands.replacingOccurrences(of: " ", with: "|")))
      COMPREPLY=($(compgen -W "$(tuck __ids 2>/dev/null | cut -f1) --reveal" -- "$cur")) ;;
    ls|list) COMPREPLY=($(compgen -W "-n --kind --pinned --json" -- "$cur")) ;;
    search|find) COMPREPLY=($(compgen -W "-n --json app: kind:code kind:url kind:image is:pinned is:secret" -- "$cur")) ;;
    clear) COMPREPLY=($(compgen -W "--all" -- "$cur")) ;;
    stats) COMPREPLY=($(compgen -W "--json" -- "$cur")) ;;
    completion) COMPREPLY=($(compgen -W "zsh bash fish" -- "$cur")) ;;
  esac
}
complete -F _tuck tuck
"""

let fishCompletion = """
# fish completion for tuck
complete -c tuck -f
\(commandList.map { "complete -c tuck -n __fish_use_subcommand -a \($0.0) -d '\($0.1)'" }.joined(separator: "\n"))
complete -c tuck -n '__fish_seen_subcommand_from \(idCommands)' -a '(tuck __ids 2>/dev/null)'
complete -c tuck -n '__fish_seen_subcommand_from get' -l reveal -d 'Print a secret after Touch ID'
complete -c tuck -n '__fish_seen_subcommand_from ls' -s n -r -d 'Number of clips'
complete -c tuck -n '__fish_seen_subcommand_from ls' -l kind -r -a 'text code url color image file secret media'
complete -c tuck -n '__fish_seen_subcommand_from ls' -l pinned -d 'Pinned only'
complete -c tuck -n '__fish_seen_subcommand_from ls search stats' -l json -d 'JSON output'
complete -c tuck -n '__fish_seen_subcommand_from clear' -l all -d 'Pinned clips too'
complete -c tuck -n '__fish_seen_subcommand_from completion' -a 'zsh bash fish'
"""
