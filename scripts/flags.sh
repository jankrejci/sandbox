# The launcher flags, read by the operator stage and by the session
# program, so both take the same words off the command line.

# Reads the launcher flags, --board and --write, off the front of a
# command line. Every other argument goes on to the agent untouched.
# Sets: board, write, flagCount (how many arguments to shift). The
# launcher reads only write, which is no fault of this function.
# shellcheck disable=SC2034
parse_flags() {
  board=0
  write=0
  flagCount=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --board) board=1 ;;
      --write) write=1 ;;
      *) break ;;
    esac
    flagCount=$((flagCount + 1))
    shift
  done
}
