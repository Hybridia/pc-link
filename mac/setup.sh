#!/bin/zsh
# Makes an SSH key for your PC and saves the connection as "my-pc" in ~/.ssh/config.
set -e
key="$HOME/.ssh/my_pc" config="$HOME/.ssh/config"
mkdir -p -m 700 "$HOME/.ssh"
[ -f "$key" ] || ssh-keygen -q -t ed25519 -f "$key" -N "" -C "pc-link"

echo "Your public key (safe to share). windows\\setup.ps1 asks for it on the PC:"
echo
cat "$key.pub"
echo
if grep -qiE '^Host( .*)? my-pc( |$)' "$config" 2>/dev/null; then
  echo "my-pc is already in $config. Edit that file to change it."
  exit 0
fi
echo "Run windows\\setup.ps1 on the PC now. It prints the values asked for below."
valid_ip() { [[ "$1" =~ '^[0-9]{1,3}(\.[0-9]{1,3}){3}$' ]] }
read "user?Windows user name: "
[[ -n "$user" && "$user" != *\"* ]] || { echo "That is not a valid user name."; exit 1; }
read "home?PC address on your home network (such as 192.168.1.50): "
valid_ip "$home" || { echo "That is not an IPv4 address."; exit 1; }
read "tail?PC address in Tailscale (100.x.y.z, or press Enter to skip): "
[[ -z "$tail" ]] || valid_ip "$tail" || { echo "That is not an IPv4 address."; exit 1; }

{
  echo
  if [[ -n "$tail" ]]; then
    echo "# my-pc: home network when reachable, otherwise Tailscale."
    echo "Match originalhost my-pc exec \"nc -z -G 1 $home 22 >/dev/null 2>&1\""
    echo "    HostName $home"
    echo
  fi
  echo "Host my-pc"
  echo "    HostName ${tail:-$home}"
  echo "    HostKeyAlias my-pc"
  echo "    User \"$user\""
  echo "    IdentityFile ~/.ssh/my_pc"
  echo "    IdentitiesOnly yes"
  echo "    ConnectTimeout 8"
} >> "$config"
chmod 600 "$config"
echo
echo "Saved. Test it with: ssh my-pc hostname"
echo "Type yes the first time. It should print the name of your PC."
