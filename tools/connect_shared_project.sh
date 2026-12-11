#!/usr/bin/env bash
# Installed as connect.sh in a private bundle; no secrets are kept in this file.
set -euo pipefail

bundle_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/.connection
alias_name= host_name= remote_user= remote_port= project_path=
while IFS='=' read -r name value; do
    case "$name" in
        alias) alias_name=$value ;;
        host) host_name=$value ;;
        user) remote_user=$value ;;
        port) remote_port=$value ;;
        project) project_path=$value ;;
        '') ;;
        *) printf 'Unknown bundle setting: %s\n' "$name" >&2; exit 1 ;;
    esac
done < "$bundle_dir/connection.conf"
[[ $alias_name =~ ^kapai-[a-z0-9-]+$ && $host_name =~ ^[a-zA-Z0-9.-]+$ &&
   $remote_user =~ ^[a-z_][a-z0-9_-]*$ && $remote_port =~ ^[0-9]{1,5}$ &&
   $project_path =~ ^/[a-zA-Z0-9_./-]+$ ]] || { echo 'Invalid connection bundle.' >&2; exit 1; }
((10#$remote_port >= 1 && 10#$remote_port <= 65535)) || exit 1
command -v ssh >/dev/null || { echo 'Install the OpenSSH client and run this file again.' >&2; exit 1; }
code_bin=$(command -v code || true)
if [[ -z $code_bin && -x '/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code' ]]; then
    code_bin='/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code'
fi
[[ -n $code_bin ]] || { echo 'Install VS Code from https://code.visualstudio.com/ and run this file again.' >&2; exit 1; }

umask 077
ssh_dir=$HOME/.ssh
key_dir=$ssh_dir/$alias_name
mkdir -p "$key_dir"
chmod 700 "$key_dir"
cp "$bundle_dir/client_key" "$key_dir/identity"
cp "$bundle_dir/known_hosts" "$key_dir/known_hosts"
chmod 600 "$key_dir/identity" "$key_dir/known_hosts"
config_file=$ssh_dir/config
begin="# BEGIN KAPAI $alias_name"
end="# END KAPAI $alias_name"
other=$(mktemp "$ssh_dir/kapai-other.XXXXXX")
replacement=$(mktemp "$ssh_dir/kapai-config.XXXXXX")
trap 'rm -f "$other" "$replacement"' EXIT
if [[ -e $config_file ]]; then
    awk -v start="$begin" -v finish="$end" '
        $0 == start {skip=1; next} $0 == finish {skip=0; next} !skip {print}
    ' "$config_file" > "$other"
    if awk -v name="$alias_name" 'tolower($1)=="host" {for(i=2;i<=NF;i++) if($i==name) found=1} END {exit !found}' "$other"; then
        echo "Existing unrelated Host $alias_name; rename that entry before retrying." >&2
        exit 1
    fi
fi
cat > "$replacement" <<EOF
$begin
Host $alias_name
    HostName $host_name
    User $remote_user
    Port $remote_port
    IdentityFile "$key_dir/identity"
    IdentitiesOnly yes
    UserKnownHostsFile "$key_dir/known_hosts"
    StrictHostKeyChecking yes
    ServerAliveInterval 30
    ServerAliveCountMax 3
$end
EOF
cat "$other" >> "$replacement"
if [[ ! -e $config_file ]] || ! cmp -s "$replacement" "$config_file"; then
    if [[ -e $config_file ]]; then cp -p "$config_file" "$config_file.backup-$(date +%Y%m%d-%H%M%S)-$$"; fi
    mv "$replacement" "$config_file"
    chmod 600 "$config_file"
fi
echo 'Checking SSH access and shared project permissions...'
ssh -o BatchMode=yes -o ConnectTimeout=15 "$alias_name" "test -r '$project_path/project.godot' && test -w '$project_path' && printf 'KAPAI_CONNECTION_OK\n'"
"$code_bin" --install-extension ms-vscode-remote.remote-ssh
"$code_bin" --new-window --remote "ssh-remote+$alias_name" "$project_path"
echo 'VS Code opened. Select Linux and trust your project if prompted on the first connection.'
