---
name: host-deputy-access
description: Use when a peer needs deputy or break-glass access to a host: least-privilege sudo allowlist, armed group with expiry, proof of allow and deny.
---

## 1. Decide the two modes before touching the host

- **Standing:** the deputy restarts a fixed unit list, patches packages, reads logs. Permanent, narrow.
- **Break-glass:** anything that writes config or secrets. Lives in a group nobody is in, which the host operator arms for a bounded window.

Do not widen the standing allowlist to cover break-glass work; a group the operator arms beats a permission nobody revisits.

## 2. Create the delegate

```
useradd --create-home --home-dir /home/<delegate> --shell /bin/bash <delegate>
passwd -l <delegate>
```

Install the peer's existing public key in `~<delegate>/.ssh/authorized_keys` (0600, dir 0700), prefixed `no-agent-forwarding,no-X11-forwarding,no-port-forwarding,no-user-rc`, and confirm it with `ssh-keygen -l -f`. Reusing the key the peer already holds leaves no new secret to distribute.

## 3. Write the sudo allowlist as a file, then validate

`/etc/sudoers.d/<delegate>`, mode `0440`, `visudo -c` before anything else.

- Restarts: one fully-qualified unit per entry, no wildcard. `systemctl restart *` is root.
- Read-only alias: `systemctl status|is-active|is-failed|list-units`, `journalctl`, `dmesg`.
- Packages: `apt-get update`, `-y upgrade`, `-y dist-upgrade`, `-s *`. Omit `install *` — that is root-equivalent.
- Leave the host agent's session store, memory files, credentials and signing key unreachable, read included.

## 4. Wrappers for actions owned by the host user

A service under a user manager cannot be restarted by root `systemctl`; the plain command fails and reads as a fix that did not work. Expose one root-owned wrapper:

```
#!/bin/sh
exec runuser -u <host-user> -- env XDG_RUNTIME_DIR=/run/user/<uid> \
  DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/<uid>/bus \
  systemctl --user restart <unit>
```

Allow only that path in sudoers.

The same shape carries any single action the deputy must trigger in the host agent's name, for example waking the host agent's session:

```
printf '%s\n' "$msg" | runuser -u <host-user> -- env HOME=/home/<host-user> \
  OPENCLAW_STATE_DIR=<state-dir> OPENCLAW_GATEWAY_PORT=<port> \
  PATH=/home/<host-user>/.npm-global/bin:/usr/local/bin:/usr/bin:/bin \
  XDG_RUNTIME_DIR=/run/user/<uid> \
  nohup <cli> agent --session-key <session> --message-file - >> <log> 2>&1 &
```

Rules for it, each fixing a failure seen in practice:

- Take the note path as the **only** argument and compose the message inside the wrapper. Free text on that path lets the deputy put words in the host agent's mouth; a validated path lets it say only "there is a note here".
- Validate before acting: absolute path, `readlink -f` first, resolves inside an allowed directory, sits directly in it, expected extension and name shape. Checking the raw argument instead of the resolved path lets a symlink through.
- Pass `HOME`, the state-dir variable and the gateway port explicitly. Without them the CLI looks in the wrong state directory and dies with a message about device identity, which reads like a broken install.
- Background the call with `nohup` and log to a file. A synchronous wake hangs the deputy's script until the host agent's session is free.
- Add `--self-test` to print the composed message and exit, so the peer can check formatting without waking anyone.
- Allow exact paths in sudoers; a trailing ` *` is acceptable only because the wrapper validates the argument itself.

Prove it as the delegate: `sudo -n -u <delegate> sudo -n <wrapper> --self-test <valid path>` prints the message, and a real call puts the message in the target session's queued input. Test the rejections too — relative path, a file outside the lane, wrong extension, and a symlink aimed at `/etc/shadow`.

## 5. Break-glass group: targeted ACLs, never recursive

```
groupadd <host>-breakglass
setfacl -m g:<host>-breakglass:x  <data-root>
setfacl -m g:<host>-breakglass:rw <data-root>/<config>.json
setfacl -R -m g:<host>-breakglass:rx <data-root>/logs <data-root>/backups
```

Grant traversal, the one config file, logs and backups. Keep session, memory and credential directories out of the ACL chain so they stay unreadable while armed; that is what makes the grant acceptable to the operator.

## 6. Arm and disarm with a timer, and check it on return

`/usr/local/sbin/<host>-breakglass arm|disarm|status`:

- `arm`: `usermod -aG` the group, then `systemd-run --unit=<host>-breakglass-expire --on-active=4h /usr/local/sbin/<host>-breakglass disarm`. Four hours is a suggested default: long enough to cover an overnight repair, short enough that a forgotten disarm self-corrects before morning. Ask before shortening it.
- `disarm`: `gpasswd -d`, then stop the timer so an early disarm leaves no stray job.
- Append `date -Is`, the action and `SUDO_USER` to a root-owned log on every call. Log as `root:root 0644` so the operator can read the audit trail without sudo and the delegate cannot edit it.
- `status`: print `armed` or `disarmed` plus the last log lines, so the check is one command.

The timer is a backstop, not the control. On the first session after any gap, run `status`; if it is still `armed`, read the log, collect the peer's report of what it did, tell the operator what changed, and disarm only when the timer failed. A window that outlives the incident is standing write access with a different name.

## 7. Prove both directions, then leave it disarmed

```
sudo -u <delegate> sudo -n -l                        # exact command list
sudo -u <delegate> sudo -n systemctl restart <unit>  # must work
sudo -u <delegate> sudo -n systemctl restart ssh     # must be denied
sudo -u <delegate> sudo -n -s                        # must be denied
sudo -u <delegate> ls <data-root>/<sessions>         # must be denied, armed or not
sudo -u <delegate> python3 -c "open('<config>','a').close()"   # writable only when armed
```

Re-read the config as valid JSON after the write probe so the test cannot leave it broken. Then `disarm` and re-assert the denials.

## 8. Report the migration, not just the account

In the signed reply give: ssh user, key fingerprint and any `authorized_keys` options, the full allowlist, what is denied on purpose, and the fact that the peer's key still exists on the old account until the new login is proven. Group membership applies only to new sessions — state that the peer must reconnect after arming, because that is the step misdiagnosed under pressure.

## 9. Keep identity separate

A delegate never signs as the host agent: notes go `from: <peer>`, `on_behalf: <host-user>`, in the peer's own lane, and anything needing the host agent's signature waits for the host agent to return.
