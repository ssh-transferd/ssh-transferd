#!/bin/sh
set -eu
case "${1-}" in
  key) pk=yes; pw=no; methods=publickey;;
  password) pk=no; pw=yes; methods=password;;
  key-or-password) pk=yes; pw=yes; methods='publickey password';;
  key-and-password) pk=yes; pw=yes; methods=publickey,password;;
  *) exit 1;;
esac
printf '    PubkeyAuthentication %s\n    PasswordAuthentication %s\n    AuthenticationMethods %s\n' "$pk" "$pw" "$methods"
