#!/bin/bash
# check-privacy — fail when a tracked file contains details of someone's environment.
#
# This repo is public and its tool prints the processes running on a Mac, with paths under
# the home directory, and the names of the programs someone has installed. None of that
# belongs in the repo. Fixtures use made-up program names and paths without a user name.
#
# Checked, and only these:
#   1. a full IPv4 address in a private range (10/8, 172.16/12, 192.168/16, 169.254/16)
#   2. an absolute home path (/Users/<name>/ or /home/<name>/); /Users/Shared/ is the
#      system's shared folder, not anyone's home, and is allowed
#   3. a UUID other than 00000000-0000-0000-0000-000000000000
#   4. an email address, except at the three example domains (example.com, example.org,
#      example.net and their subdomains, in any letter case). The local part is RFC 5322
#      atext and dots; the domain is taken as whole labels, so a top-level label that runs
#      into digits is not an address and is not cut short. Spectra writes `created_by` and
#      `archived_by` as "name <email>" from git config into
#      docs/spectra/changes/**/.openspec.yaml; keep the name and remove the address (#11).
#
# The rules apply to the contents and to the names of tracked files. Outside a git work
# tree, or when git cannot search it, the script exits 2 instead of passing.
#
# The email rule and the file-name checks come from MacHelpdesk/mac-dropbox (its issues 12
# and 15). Not checked: binary files (-I), including text files that .gitattributes marks
# binary; an address with a quoted local part, a non-ASCII domain or a host without a dot, or
# with a hyphen and more letters or digits right after it; a file name with a line break; this
# script itself. Flagged although harmless: an @2x image name, an SSH remote such as git@, a
# doubled @, an RFC 2606 .test or .invalid address, a file named like a@example.com.txt (the
# extension reads as part of the domain), and a top-level folder named home/ or Users/ (other
# than Users/Shared/).
#
# Usage: scripts/check-privacy.sh        (from the repo root)

set -u

# Work on bytes. In a UTF-8 locale a byte that is not valid UTF-8 (a Latin-1 or Big5 file)
# matches no pattern, and grep or sed may drop the line, so a value next to it would pass.
export LC_ALL=C

cd "$(dirname "$0")/.." || exit 2

PRIVATE_IP='(^|[^0-9.])(10\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}|172\.(1[6-9]|2[0-9]|3[01])\.[0-9]{1,3}\.[0-9]{1,3}|192\.168\.[0-9]{1,3}\.[0-9]{1,3}|169\.254\.[0-9]{1,3}\.[0-9]{1,3})([^0-9]|$)'
HOME_PATH='/(Users|home)/[A-Za-z0-9._-]+/'
UUID='[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}'
ZERO_UUID='00000000-0000-0000-0000-000000000000'
# the match takes what follows the top-level label: any run of dots and hyphens, then one
# character that cannot continue a label (or the end of the line). So a label is never cut
# short, and a dot or a hyphen counts as an end only when no letter or digit follows it
# (u@host.ab.test123 is not an address). That trailing punctuation is removed before the
# example check.
EMAIL="[A-Za-z0-9.!#\$%&'*+/=?^_\`{|}~-]+@([A-Za-z0-9-]+\\.)+[A-Za-z]{2,}([.-]*([^A-Za-z0-9.-]|\$))"
EXAMPLE_EMAIL='@([A-Za-z0-9-]+\.)*example\.(com|org|net)$'

# Without a work tree, or when git cannot search it, every rule below would read nothing
# and the check would pass: stop instead.
if [ "$(git rev-parse --is-inside-work-tree 2>/dev/null)" != true ]; then
  echo "not inside a git work tree: nothing was checked" >&2
  exit 2
fi
if ! names="$(git -c core.quotepath=off ls-files -- . ':(exclude)scripts/check-privacy.sh')"; then
  echo "git ls-files could not list the tracked files: nothing was checked" >&2
  exit 2
fi

cannot_search() {
  echo "git grep could not search the tracked files: nothing was checked" >&2
  exit 2
}
# Each pattern is tried once on its own, so a failed search is caught before its output is
# filtered by a pipeline.
for pat in "$PRIVATE_IP" "$HOME_PATH" "$UUID" "$EMAIL"; do
  git grep -q -I -E "$pat" -- . ':(exclude)scripts/check-privacy.sh' >/dev/null 2>&1
  [ "$?" -le 1 ] || cannot_search
done

found=0
report() { # label pattern
  local hits
  hits="$(git grep -n -I -E "$2" -- . ':(exclude)scripts/check-privacy.sh' 2>/dev/null)"
  [ "$?" -le 1 ] || cannot_search
  if [ -n "$hits" ]; then
    printf '%s:\n%s\n\n' "$1" "$hits"
    found=1
  fi
}

report "private IPv4 address" "$PRIVATE_IP"

# only /Users/Shared/ itself is taken out, not its whole line, so it cannot hide a home path
# next to it
homes="$(git grep -n -I -E "$HOME_PATH" -- . ':(exclude)scripts/check-privacy.sh' 2>/dev/null | sed 's|/Users/Shared/||g' | grep -E "$HOME_PATH")"
if [ -n "$homes" ]; then
  printf 'absolute home path:\n%s\n\n' "$homes"
  found=1
fi

uuids="$(git grep -n -I -E "$UUID" -- . ':(exclude)scripts/check-privacy.sh' 2>/dev/null | sed "s/$ZERO_UUID//g" | grep -E "$UUID")"
if [ -n "$uuids" ]; then
  printf 'UUID:\n%s\n\n' "$uuids"
  found=1
fi

# each address on a line is checked on its own, so an example address cannot hide a real one;
# the example pattern is anchored at the end of each `path:line:address` output line, so an
# example domain in a file's path cannot hide a real address inside that file
emails="$(git grep --no-color -n -I -o -E "$EMAIL" -- . ':(exclude)scripts/check-privacy.sh' 2>/dev/null \
  | sed -E 's/[^A-Za-z]+$//' | grep -viE "$EXAMPLE_EMAIL")"
if [ -n "$emails" ]; then
  printf 'email address:\n%s\n\n' "$emails"
  found=1
fi

# The same four rules on the tracked file names.
name_report() { # label hits
  if [ -n "$2" ]; then
    printf '%s (file name):\n%s\n\n' "$1" "$2"
    found=1
  fi
}
name_report "private IPv4 address" "$(printf '%s\n' "$names" | grep -E "$PRIVATE_IP")"
name_report "absolute home path" "$(printf '%s\n' "$names" | sed 's|^|/|' | sed 's|/Users/Shared/||g' | grep -E "$HOME_PATH" | sed 's|^/||')"
name_report "UUID" "$(printf '%s\n' "$names" | sed "s/$ZERO_UUID//g" | grep -E "$UUID")"
email_names=""
while IFS= read -r n; do
  [ -n "$n" ] || continue
  real="$(printf '%s\n' "$n" | grep -oE "$EMAIL" | sed -E 's/[^A-Za-z]+$//' | grep -viE "$EXAMPLE_EMAIL")"
  [ -z "$real" ] || email_names="$email_names$n
"
done <<EOF
$names
EOF
name_report "email address" "${email_names%
}"

if [ "$found" -eq 0 ]; then
  echo "privacy check passed"
else
  echo "privacy check failed: replace the values above with RFC 5737 addresses, the all-zero UUID or placeholders" >&2
fi
exit "$found"
