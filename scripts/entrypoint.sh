#!/bin/sh
set -eu
umask 077
lib=/usr/local/lib/ssh-transferd
fail() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || fail 'Root required for OpenSSH chroot and account creation'
[ -r /config/users.conf ] || fail 'Missing /config/users.conf'
mounted_mode() { awk -v p="$1" '$5==p {m=$6} END {if(m=="") exit 1; split(m,a,","); print a[1]}' /proc/self/mountinfo; }
[ "$(mounted_mode /config)" = ro ] || fail '/config must be a read-only mount'
[ "$(mounted_mode /hostkeys)" = rw ] || fail '/hostkeys must be a persistent writable mount'
# Reset generated account state, including on an ordinary Docker restart.
for f in passwd group shadow; do cp -p "/opt/ssh-transferd/base/$f" "/etc/$f"; done
mkdir -p /run/sshd /jails /etc/ssh/authorized_keys
chown 0:0 /jails /run/sshd /etc/ssh/authorized_keys /hostkeys
chmod 0755 /jails /run/sshd /etc/ssh/authorized_keys
rm -f /etc/ssh/authorized_keys/*
validated=$(mktemp)
trap 'rm -f "$validated"' EXIT
"$lib/validate-users.sh" /config/users.conf > "$validated" || fail 'Invalid users.conf'
# Do not create, chown, chmod or recursively traverse customer data.
while IFS=: read -r name uid gid access auth; do
    if awk -F: -v n="$name" -v i="$uid" '$1==n || $3==i {found=1} END{exit !found}' /etc/passwd; then fail "Existing user or UID: $name"; fi
    if awk -F: -v n="$name" -v i="$gid" '$1==n || $3==i {found=1} END{exit !found}' /etc/group; then fail "Existing group or GID: $name"; fi
    jail=/jails/$name
    [ -d "$jail/data" ] && [ ! -L "$jail" ] && [ ! -L "$jail/data" ] || fail "Missing data volume for $name"
    [ "$(mounted_mode "$jail/data")" = "$access" ] || fail "Mount $jail/data with mode $access"
    case "$auth" in
      key|key-or-password|key-and-password)
        dest=/etc/ssh/authorized_keys/$name
        "$lib/assemble-keys.sh" "/config/keys/$name" > "$dest" || fail "No valid public key input for $name"
        # Validate each line separately with native ssh-keygen; do not deduplicate.
        one=$(mktemp)
        while IFS= read -r line; do
            printf '%s\n' "$line" > "$one"
            if ! ssh-keygen -l -f "$one" >/dev/null 2>&1; then rm -f "$one"; fail "Invalid public key for $name"; fi
        done < "$dest"
        rm -f "$one"
        chmod 0644 "$dest";;
    esac
    case "$auth" in
      password|key-or-password|key-and-password)
        secret=/run/secrets/$name.hash
        [ -f "$secret" ] && [ ! -L "$secret" ] || fail "Missing password hash for $name"
        # Only SHA-512 crypt ($6$), with optional rounds, no cleartext or multi-line input.
        awk 'NR!=1 || $0 !~ /^\$6\$(rounds=[0-9]+\$)?[.\/0-9A-Za-z]{1,16}\$[.\/0-9A-Za-z]{86}$/ {bad=1} END{exit bad || NR!=1}' "$secret" || fail "Invalid SHA-512 crypt hash for $name";;
    esac
done < "$validated"
"$lib/hostkeys.sh" /hostkeys
users=''
conf=/etc/ssh/sshd_config
cat > "$conf" <<'CONFIG'
Port 22
HostKey /hostkeys/ssh_host_ed25519_key
PidFile /run/sshd/sshd.pid
PermitRootLogin no
PubkeyAuthentication yes
PasswordAuthentication no
AuthenticationMethods publickey
KbdInteractiveAuthentication no
PermitEmptyPasswords no
AuthorizedKeysFile /etc/ssh/authorized_keys/%u
StrictModes yes
DisableForwarding yes
PermitTTY no
PermitUserRC no
PermitUserEnvironment no
X11Forwarding no
MaxAuthTries 3
MaxSessions 4
MaxStartups 10:30:60
LoginGraceTime 30
ClientAliveInterval 60
ClientAliveCountMax 3
LogLevel VERBOSE
Subsystem sftp /usr/lib/ssh/sftp-server
ChrootDirectory /jails/%u
ForceCommand /usr/bin/transfer-gate
CONFIG
while IFS=: read -r name uid gid access auth; do
    addgroup -g "$gid" "$name"
    adduser -D -H -h / -s /bin/sh -u "$uid" -G "$name" "$name"
    case "$auth" in
      key) printf '%s:*\n' "$name" | chpasswd -e;;
      *) printf '%s:%s\n' "$name" "$(cat "/run/secrets/$name.hash")" | chpasswd -e;;
    esac
    jail=/jails/$name
    chown 0:0 "$jail"; chmod 0755 "$jail"
    cp -a /opt/ssh-transferd/jail/. "$jail/"
    printf 'root:x:0:0:root:/:/bin/sh\n%s:x:%s:%s::/:/bin/sh\n' "$name" "$uid" "$gid" > "$jail/etc/passwd"
    printf 'root:x:0:\n%s:x:%s:\n' "$name" "$gid" > "$jail/etc/group"
    "$lib/render-rsync-config.sh" "$access" > "$jail/etc/rsyncd.conf"
    chmod 0644 "$jail/etc/passwd" "$jail/etc/group" "$jail/etc/rsyncd.conf"
    if [ "$access" = ro ]; then touch "$jail/etc/read-only"; chmod 0644 "$jail/etc/read-only"; else rm -f "$jail/etc/read-only"; fi
    users="$users $name"
    printf 'Configured %s (uid=%s gid=%s access=%s auth=%s)\n' "$name" "$uid" "$gid" "$access" "$auth" >&2
done < "$validated"
printf 'AllowUsers%s\n' "$users" >> "$conf"
while IFS=: read -r name uid gid access auth; do
    printf '\nMatch User %s\n' "$name" >> "$conf"
    "$lib/auth-config.sh" "$auth" >> "$conf"
done < "$validated"
chmod 0600 "$conf"
/usr/sbin/sshd -t -f "$conf"
rm -f "$validated"; trap - EXIT
exec /usr/sbin/sshd -D -e -f "$conf"
