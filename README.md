# Ubuntu 22.04 CPU Performance Configuration

Configure the CPU governor and apply it automatically at boot using systemd. The scripts use Bash and standard system tools; they do not require cpupower or modify the BIOS, frequency limits, Turbo, or C-states.

## File Structure

```text
sh/
	read-cpu-status.sh
	set-cpu-performance.sh
	install-performance-service.sh
	uninstall-performance-service.sh
service/
	cpu-performance.service
	cpu-performance-epp.service
	cpu-performance.timer
tests/
	test-cpu-order.sh
	test-cpu-performance.sh
	test-installer.sh
	test-read-cpu-status.sh
	test-uninstaller.sh
README.md
```

Shell scripts and systemd configuration are maintained separately; the installer does not embed unit contents. It copies the standard service by default and selects the EPP version when `--epp` is supplied. Both versions are installed as `cpu-performance.service`, and the timer always targets that name; the two services are not enabled simultaneously. You can edit the files under `service/` and reinstall; previews also read these files directly.

## Usage

Run the commands in a terminal from the project directory. Invoke the scripts with `bash`; there is no need to run chmod first.

Inspect the driver, all frequency scaling policies, affected cores, governors, frequency limits, and EPP without modifying them:

```bash
bash sh/read-cpu-status.sh
```

This entry point does not require sudo or accept configuration arguments. It reuses the read-only inspection logic of `set-cpu-performance.sh status`. The output is a snapshot at execution time, not continuous monitoring.

Apply the settings immediately without installing a startup service:

```bash
sudo bash sh/set-cpu-performance.sh apply
```

### Install Using the Script

Install the startup service and apply the settings immediately:

```bash
sudo bash sh/install-performance-service.sh
```

To periodically reapply the settings and also set hardware-supported EPP to performance:

```bash
bash sh/install-performance-service.sh --dry-run --epp --enforce
sudo bash sh/install-performance-service.sh --epp --enforce
```

`--epp` and `--enforce` can be used independently. By default, settings are applied only once at boot, and other power management services are not automatically disabled. `--enforce` enables a systemd timer that triggers approximately 45 seconds after boot and then reapplies the settings approximately 30 seconds after each service execution completes. This is not a real-time lock: settings may briefly differ from performance after another program changes them. Resolve persistent conflicts at the source of the policy changes instead of relying on competing timers.

Reinstalling without `--enforce` disables this tool's timer. Omitting `--epp` stops future EPP configuration but does not restore EPP values already changed. Installation prints the status of potentially conflicting services and backs up existing scripts and units with the same names before overwriting them. Backup paths include a timestamp and process ID.

### Manual Installation

You can also install manually on an Ubuntu 22.04 machine running systemd. Follow these steps from the project root. If any step produces an unexpected error, resolve it before proceeding to enable the service.

1. Check the current CPU status and script syntax, and confirm that the available governors include `performance`:

```bash
bash sh/read-cpu-status.sh
bash -n sh/set-cpu-performance.sh
```

If there is no cpufreq interface or performance is unsupported, investigate the hardware and driver first. Also check whether power management programs such as `power-profiles-daemon`, TLP, tuned, cpufrequtils, or ondemand might override the settings; they are not automatically disabled here.

2. If this tool is already installed, first stop and disable the existing timer and service. Skip these two commands for a first-time installation:

```bash
sudo systemctl disable --now cpu-performance.timer
sudo systemctl disable --now cpu-performance.service
```

Back up existing files before overwriting files with the same names; missing files are skipped automatically. Keep the backup paths printed in the terminal:

```bash
backup_suffix="$(date '+%Y%m%d-%H%M%S').$$"
for target in /usr/local/sbin/set-cpu-performance.sh \
			  /etc/systemd/system/cpu-performance.service \
			  /etc/systemd/system/cpu-performance.timer; do
	if [[ -e "$target" || -L "$target" ]]; then
		sudo cp -a -- "$target" "$target.bak.$backup_suffix" || break
		printf 'Backed up: %s\n' "$target.bak.$backup_suffix"
	fi
done
```

If a backup fails, do not proceed with overwriting files.

3. Install the configuration script with executable permissions:

```bash
sudo install -m 0755 sh/set-cpu-performance.sh /usr/local/sbin/set-cpu-performance.sh
```

4. Choose one service configuration. Run only one of the following two commands.

Use the standard version to configure only the governor:

```bash
sudo install -m 0644 service/cpu-performance.service /etc/systemd/system/cpu-performance.service
```

Use the EPP version to also configure hardware-supported EPP:

```bash
sudo install -m 0644 service/cpu-performance-epp.service /etc/systemd/system/cpu-performance.service
```

Both versions use the destination filename `cpu-performance.service`; do not separately enable `cpu-performance-epp.service`. The EPP version skips drivers without an EPP interface. It reports an error if an interface exists but performance is unsupported or a write fails.

5. Install the separate timer configuration, validate the unit files, then enable and immediately run the startup service:

```bash
sudo install -m 0644 service/cpu-performance.timer /etc/systemd/system/cpu-performance.timer
sudo systemd-analyze verify /etc/systemd/system/cpu-performance.service /etc/systemd/system/cpu-performance.timer
sudo systemctl daemon-reload
sudo systemctl enable cpu-performance.service
sudo systemctl restart cpu-performance.service
```

Installing the timer file alone does not enable periodic enforcement. At this point, settings are applied only once at boot by default. If service execution fails, inspect the logs below before enabling the timer.

6. Check the actual settings, service result, and execution logs:

```bash
bash sh/read-cpu-status.sh
systemctl is-enabled cpu-performance.service
systemctl show cpu-performance.service -p Result -p ExecMainStatus
journalctl -b -u cpu-performance.service --no-pager
```

Confirm that each policy is set to `performance`, the service is `enabled`, and the result shows `Result=success` and `ExecMainStatus=0`. To also reapply settings approximately every 30 seconds, enable the timer:

```bash
sudo systemctl enable --now cpu-performance.timer
systemctl list-timers cpu-performance.timer --no-pager
```

Periodic enforcement is not a real-time lock; it behaves the same as `--enforce` in the installer. Finally, reboot and follow the Boot Verification steps below. Manual and scripted installation use the same system destination paths, and either can be removed using the uninstall script or the manual procedure.

## Output and Errors

The configuration script prints the following for each frequency scaling policy:

- Timestamp, system kernel, online CPUs, affected CPUs, and driver.
- Available governors, current governor, current frequency, and policy/hardware frequency ranges in kHz.
- Current and available EPP.
- Values before and after changes, already-set status, missing interfaces, permission errors, kernel write rejection, and read-back mismatches.
- Final counts of successful governor settings, failed items, and skipped unsupported EPP interfaces.

The script prefers `policy*` to avoid writing repeatedly to cores sharing a policy, and falls back to `cpu*/cpufreq` only when policy interfaces are unavailable. Both paths are processed in natural directory-number order, such as `0, 1, 2, ..., 10, 11`; configuration and inspection use the same order. Policy numbers do not necessarily correspond one-to-one with logical CPU numbers; refer to the "Affected CPUs" field. An unsupported performance governor or a configuration failure returns a nonzero exit code. A missing EPP interface can be skipped, but an existing interface whose performance support cannot be confirmed, or a failed write, produces an error. Failures do not automatically roll back policies already configured successfully, and interrupted installation does not automatically roll back installed files.

`status` is a read-only inspection and does not determine success based on whether the current governor is performance. It fails if no cpufreq interface is available. The installer checks only whether common services are running; this does not rule out all sources of policy overrides.

## Boot Verification

```bash
sudo reboot
```

After reboot:

```bash
bash /usr/local/sbin/set-cpu-performance.sh status
systemctl is-enabled cpu-performance.service
systemctl show cpu-performance.service -p Result -p ExecMainStatus
journalctl -b -u cpu-performance.service --no-pager
systemctl list-timers cpu-performance.timer --no-pager
```

All policies supporting cpufreq should show `performance`. The service should be `enabled`, with successful execution indicated by `Result=success` and `ExecMainStatus=0`. This oneshot service normally becomes `inactive (dead)` after execution; that is not an error. It deliberately omits `RemainAfterExit=yes` so the timer can trigger it again. Logs contain the complete output of every execution. Periodic enforcement generates more logs, whose retention is managed by the system's journald configuration.

Manually reapply the installed configuration:

```bash
sudo systemctl restart cpu-performance.service
```

## Disable and Uninstall

Disable only periodic enforcement while retaining configuration at boot:

```bash
sudo systemctl disable --now cpu-performance.timer
```

For a complete uninstall, use either the script or the manual steps below.

### Uninstall Using the Script

Preview the uninstall plan without sudo, running systemctl, or deleting files:

```bash
bash sh/uninstall-performance-service.sh --dry-run
```

Perform the uninstall:

```bash
sudo bash sh/uninstall-performance-service.sh
```

The uninstall script first stops and disables `cpu-performance.timer`, then stops and disables `cpu-performance.service`. After confirming that they are not running, it removes the two corresponding units from `/etc/systemd/system/` and `/usr/local/sbin/set-cpu-performance.sh`, then reloads systemd. If stopping a unit or confirming its state fails, file removal does not proceed. Completed operations are not automatically rolled back. Missing files or units are reported as skipped, so the script can be run repeatedly.

### Manual Uninstall

You can also uninstall without the script by following these steps in order.

1. Stop and disable the timer first, then the startup service:

```bash
sudo systemctl disable --now cpu-performance.timer
sudo systemctl disable --now cpu-performance.service
```

2. Check the states of both units:

```bash
systemctl show cpu-performance.timer cpu-performance.service -p Id -p ActiveState
```

Both should normally show `ActiveState=inactive`. If a stop command fails or a unit still shows `active`, `activating`, `deactivating`, or another running state, investigate before deleting files. If the units have stopped but show `failed`, reset only this tool's failed states and check again:

```bash
sudo systemctl reset-failed cpu-performance.timer cpu-performance.service
```

3. After confirming that the units have stopped, remove both unit files and the installed configuration script:

```bash
sudo rm -f /etc/systemd/system/cpu-performance.timer /etc/systemd/system/cpu-performance.service
sudo rm -f /usr/local/sbin/set-cpu-performance.sh
```

4. Reload the systemd configuration:

```bash
sudo systemctl daemon-reload
```

If a unit is already absent, the corresponding systemctl commands may report that it cannot be found. Confirm that the corresponding files are removed and no running units remain before proceeding. `rm -f` skips files that no longer exist.

### State After Uninstall

Both methods preserve the `.bak.*` backups created during installation, project source, and historical logs. They do not globally reset other services' failed states. Uninstalling does not restore the current CPU governor/EPP or automatically restore pre-existing files with the same names. To restore the original settings, apply the values printed during the initial inspection manually, or restore the old files from the printed backup paths and reload systemd. Do not assume that every machine originally used powersave.

## Notes

The CPU governor's performance setting and GNOME's "Performance" power profile use different interfaces. This tool configures the CPU governor and optionally EPP; it does not modify the desktop power profile. Modern CPUs remain affected by temperature, power consumption, BIOS, Turbo, and idle states even with performance selected, so they are not guaranteed to run continuously at maximum frequency.

On robot control computers, monitor temperature, actual frequency, and control-loop jitter. The performance governor does not guarantee real-time scheduling; do not disable all power-saving mechanisms without measurement-based justification.

## Local Tests

```bash
bash -n sh/read-cpu-status.sh sh/set-cpu-performance.sh sh/install-performance-service.sh sh/uninstall-performance-service.sh tests/test-cpu-performance.sh tests/test-installer.sh tests/test-read-cpu-status.sh tests/test-cpu-order.sh tests/test-uninstaller.sh
bash tests/test-cpu-performance.sh
bash tests/test-installer.sh
bash tests/test-read-cpu-status.sh
bash tests/test-cpu-order.sh
bash tests/test-uninstaller.sh
```

Tests simulate sysfs using temporary directories. Installation tests use `--dry-run` and verify that previews match the separate configuration files, without modifying the real CPU or installing services. If `systemd-analyze` is available, tests validate the unit files, substituting `/bin/true` for the not-yet-installed ExecStart only in test copies. Actual permissions, whether the kernel driver accepts writes, and behavior after reboot must be verified on the target machine.

Uninstall tests use temporary files and a mock systemctl. They cover previews, stopping the timer before the service, preventing deletion when stopping fails or a unit is still running, preserving backups, and repeated uninstall. They do not operate on real system services or installed files.

The `CPU_SYSFS_ROOT` environment variable is intended only for simulated tests of the configuration script. Do not set it for normal operation; the installer rejects paths other than the real sysfs path.
