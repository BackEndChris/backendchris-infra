#!/bin/sh
# Forced command for the backup-pull account (authorized_keys: restrict,command="..."). Whatever the
# client asks for, only this runs. It can list the finished archives, print the status file, and print
# one archive or its checksum. It reads nothing else and writes nothing.
set -uf
PATH=/usr/bin:/bin
export LC_ALL=C
SPOOL="${BK_SPOOL:-/var/backups/backendchris}"
# sshd puts the client's request here. It is only compared, never executed.
req="${SSH_ORIGINAL_COMMAND:-}"
deny() { echo "denied" >&2; exit 126; }
stamp='[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]T[0-9][0-9][0-9][0-9][0-9][0-9]Z'
plain_file() { [ -f "$1" ] && [ ! -L "$1" ]; }

case "$req" in
  list)
    cd "$SPOOL" || exit 1
    set +f
    for f in bc-backup-*.tar.age; do
      case "$f" in bc-backup-$stamp.tar.age) plain_file "$f" && plain_file "$f.sha256" && echo "$f" ;; esac
    done
    exit 0
    ;;
  status)
    plain_file "$SPOOL/status" || exit 1
    exec cat -- "$SPOOL/status"
    ;;
  "get "*)
    name="${req#get }"
    case "$name" in
      bc-backup-$stamp.tar.age | bc-backup-$stamp.tar.age.sha256) ;;
      *) deny ;;
    esac
    plain_file "$SPOOL/$name" || deny
    exec cat -- "$SPOOL/$name"
    ;;
  *) deny ;;
esac
