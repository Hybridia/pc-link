<img src="icon/icon.png" width="128" alt="PC Link icon: a laptop and a monitor joined by a green line">

# PC Link

See at a glance that your Mac is connected to your Windows PC, and copy files between them.

- **On the Mac:** a menu bar app that shows the connection, the PC's free disk space and whether something is running on the PC. Browse the PC's folders and copy files or whole folders either way.
- **On the PC:** a tray icon that shows when the Mac is connected, with a button to disconnect it.
- **For Claude Code:** once `ssh my-pc` works, Claude Code on the Mac can run commands, write code and move files on the PC.

Green means connected on your home network, blue means connected through Tailscale, red means not connected.

> **Early version (0.1).** The Windows setup script has not been tested on many PCs yet. Read what it changes below before you run it, and please report problems under Issues.

It uses SSH, which comes with both systems. PC Link has no server or account of its own.

## Before you start

**This gives the Mac full administrator control of the PC**, along with anyone who can use your Mac account, because the key has no passphrase. Only set it up between computers you own. Never forward port 22 on your router; use Tailscale to connect from outside.

You need:

- A Mac with macOS 14 or newer and Apple's command line tools (`xcode-select --install`)
- A PC with Windows 10 or 11, an administrator account and the [.NET 8 SDK](https://dotnet.microsoft.com/download)
- Optional: [Tailscale](https://tailscale.com) on both, for use away from home

Download this repository on both computers.

## Set up

1. **Mac:** run `./mac/setup.sh` in Terminal. It makes a key and shows the public part. Leave the window open.
2. **PC:** open PowerShell **as administrator** in this folder, run the line below and paste the key. It prints your user name and the PC's addresses.

   ```powershell
   powershell -ExecutionPolicy Bypass -File windows\setup.ps1
   ```

3. **Mac:** type those values in the waiting Terminal window, then test with `ssh my-pc hostname`.
4. **Mac:** run `./mac/build.sh`, then `open ~/Applications/"PC Link.app"`.
5. **PC:** open a normal PowerShell window in this folder and run:

   ```powershell
   powershell -ExecutionPolicy Bypass -File windows\install.ps1
   ```

Both apps then start at login.

### What `setup.ps1` changes on the PC

- Installs and starts OpenSSH Server.
- Adds your Mac's key to `C:\ProgramData\ssh\administrators_authorized_keys`.
- Turns off password login over SSH. The old settings are kept in `sshd_config.before-pclink`.
- Limits the OpenSSH firewall rules to your local network, plus your Mac's Tailscale address if you give one.
- Makes PowerShell the shell for SSH.

## Good to know

- Copied files go to the PC's Desktop or the Mac's Downloads. A name that is taken gets a number; nothing is overwritten.
- **Disconnect** on the PC stops all SSH connections until you click **Allow connections** or restart the PC.
- To use another name than `my-pc`: `defaults write local.pclink.mac host other-name`
- **Open Claude Code** starts in your home folder. To change it: `defaults write local.pclink.mac claudeFolder /some/folder`
- **Open PC session** opens claude.ai/code. For the PC to be listed there, run `claude remote-control` on it.

## If it does not connect

- **It times out:** check that the PC is awake and its address has not changed. Reserving the address in your router prevents that.
- **It works at home but not through Tailscale:** disconnect other VPN apps, such as NordVPN, on the Mac. Two VPNs at once can block each other.
- **"Permission denied (publickey)":** the user name is wrong, the key was not pasted completely, or the PC account is not an administrator.

## Remove it

- **Mac:** quit PC Link, delete it from `~/Applications`, and remove the `my-pc` part from `~/.ssh/config`.
- **PC:** right-click the tray icon and choose **Exit**. Delete `%LOCALAPPDATA%\Programs\PCLink` and **PC Link** from the Start menu, and turn it off under **Startup apps**. Then, in PowerShell as administrator:

  ```powershell
  Stop-Service sshd; Set-Service sshd -StartupType Disabled
  ```

## Licence

MIT. PC Link is an independent project and is not affiliated with Apple, Microsoft, Anthropic, Tailscale or NordVPN.
