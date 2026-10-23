# Ubuntu 22.04 CPU performance 设置

设置 CPU governor，并通过 systemd 在开机时自动执行。脚本使用 Bash 和系统自带工具，不需要安装 cpupower，也不修改 BIOS、频率上下限、Turbo 或 C-state。

## 文件结构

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

Shell 脚本与 systemd 配置分开维护，安装脚本不包含 unit 内容。默认复制普通 service；传入 `--epp` 时选择 EPP 版本。两种版本都安装为系统中的 `cpu-performance.service`，timer 始终指向此名称，不同时启用两份 service。可以直接编辑 `service/` 下的文件后重新安装；预览也直接读取这些文件。

## 使用

在本项目目录的终端中执行。脚本用 `bash` 调用即可，无需先执行 chmod。

只读检查驱动、所有调频策略、关联核心、governor、频率上下限及 EPP：

```bash
bash sh/read-cpu-status.sh
```

此入口无需 sudo，不接受设置参数；复用 `set-cpu-performance.sh status` 的只读检查逻辑。读取到的是执行时的状态快照，不是持续监控。

立即设置，暂不安装开机服务：

```bash
sudo bash sh/set-cpu-performance.sh apply
```

### 使用脚本安装

安装开机服务，并立即设置：

```bash
sudo bash sh/install-performance-service.sh
```

如果你需要持续校正，并希望将硬件支持的 EPP 也设置成 performance：

```bash
bash sh/install-performance-service.sh --dry-run --epp --enforce
sudo bash sh/install-performance-service.sh --epp --enforce
```

`--epp` 和 `--enforce` 可单独使用。默认只在开机时设置一次，不自动禁用其他电源管理服务。`--enforce` 启用 systemd timer，开机约 45 秒后触发，之后在每次服务执行完成约 30 秒后再次校正。这不是实时锁定，其他程序修改后仍可能短暂偏离 performance；持续冲突应处理策略控制源，而不是依赖定时器竞争。

重新安装不带 `--enforce` 会关闭本工具的 timer；不带 `--epp` 会停止后续 EPP 设置，但不会恢复已经修改的 EPP 值。安装时会打印冲突服务状态，备份已有的同名脚本和单元，再覆盖它们。备份路径带时间戳和进程号。

### 手动安装

客户也可以不使用安装脚本，在运行 systemd 的 Ubuntu 22.04 机器上，从本项目根目录按以下步骤操作。任一步出现非预期错误时，先处理错误，不要继续启用服务。

1. 检查当前 CPU 状态及脚本语法，确认可用 governor 包含 `performance`：

```bash
bash sh/read-cpu-status.sh
bash -n sh/set-cpu-performance.sh
```

如果没有 cpufreq 接口或不支持 performance，先排查硬件和驱动。还需留意 `power-profiles-daemon`、TLP、tuned、cpufrequtils、ondemand 等电源管理程序是否会覆盖设置；这里不自动禁用它们。

2. 如果此前已经安装本工具，先停止并禁用已有的 timer 和 service；首次安装可跳过这两条命令：

```bash
sudo systemctl disable --now cpu-performance.timer
sudo systemctl disable --now cpu-performance.service
```

覆盖同名文件前，备份已有文件；没有对应文件时自动跳过。保留终端打印的备份路径：

```bash
backup_suffix="$(date '+%Y%m%d-%H%M%S').$$"
for target in /usr/local/sbin/set-cpu-performance.sh \
			  /etc/systemd/system/cpu-performance.service \
			  /etc/systemd/system/cpu-performance.timer; do
	if [[ -e "$target" || -L "$target" ]]; then
		sudo cp -a -- "$target" "$target.bak.$backup_suffix" || break
		printf '已备份：%s\n' "$target.bak.$backup_suffix"
	fi
done
```

如果备份失败，不要继续覆盖文件。

3. 安装设置脚本，设置执行权限：

```bash
sudo install -m 0755 sh/set-cpu-performance.sh /usr/local/sbin/set-cpu-performance.sh
```

4. 选择一种 service 配置，以下两条命令只执行其中一条。

仅设置 governor，使用普通版：

```bash
sudo install -m 0644 service/cpu-performance.service /etc/systemd/system/cpu-performance.service
```

同时设置硬件支持的 EPP，使用 EPP 版：

```bash
sudo install -m 0644 service/cpu-performance-epp.service /etc/systemd/system/cpu-performance.service
```

两种版本的目标文件名均为 `cpu-performance.service`，不要另行启用 `cpu-performance-epp.service`。EPP 版会跳过没有 EPP 接口的驱动；已有接口但不支持 performance 或写入失败时会报错。

5. 安装独立 timer 配置、检查单元格式，然后启用并立即执行开机服务：

```bash
sudo install -m 0644 service/cpu-performance.timer /etc/systemd/system/cpu-performance.timer
sudo systemd-analyze verify /etc/systemd/system/cpu-performance.service /etc/systemd/system/cpu-performance.timer
sudo systemctl daemon-reload
sudo systemctl enable cpu-performance.service
sudo systemctl restart cpu-performance.service
```

安装 timer 文件本身不会开启定时校正。此时默认仅开机设置一次；服务执行失败时先查看下面的日志，不要继续启用 timer。

6. 检查实际设置、服务结果及执行日志：

```bash
bash sh/read-cpu-status.sh
systemctl is-enabled cpu-performance.service
systemctl show cpu-performance.service -p Result -p ExecMainStatus
journalctl -b -u cpu-performance.service --no-pager
```

确认各策略为 `performance`，服务为 `enabled`，并且 `Result=success`、`ExecMainStatus=0`。如果还需要约每 30 秒校正一次，再启用 timer：

```bash
sudo systemctl enable --now cpu-performance.timer
systemctl list-timers cpu-performance.timer --no-pager
```

定时校正不是实时锁定，行为与脚本安装的 `--enforce` 相同。最后按下方“开机验证”步骤重启确认。手动安装和脚本安装使用相同的系统目标路径，均可通过卸载脚本或手动流程卸载。

## 输出与错误

设置脚本逐个调频策略打印：

- 时间、系统内核、在线 CPU、关联 CPU 及驱动。
- 可用 governor、当前 governor、当前频率和策略/硬件频率范围，单位为 kHz。
- 当前及可用 EPP。
- 设置前后值、已符合状态、缺失接口、权限错误、内核拒绝写入、读回不一致。
- 最终成功数量、失败项数量及不支持 EPP 的跳过数量。

优先使用 `policy*`，避免重复写入共享策略的核心；没有 policy 接口时才回退到 `cpu*/cpufreq`。两条路径均按目录编号自然排序，再逐个执行，例如 `0、1、2、...、10、11`，设置与读取使用相同顺序。policy 编号不一定与逻辑 CPU 编号一一对应，以“关联CPU”为准。不支持 performance governor 或设置失败会返回非零退出码；没有 EPP 接口可以跳过，但已有 EPP 接口未确认支持 performance 或写入失败会报错。失败不自动回滚其他已成功设置的策略，安装中断也不自动回滚已安装文件。

`status` 是只读信息检查，不以当前是否为 performance 判断成功；没有 cpufreq 接口则返回失败。安装脚本仅检查常见服务是否正在运行，不能据此排除所有策略覆盖来源。

## 开机验证

```bash
sudo reboot
```

重启后：

```bash
bash /usr/local/sbin/set-cpu-performance.sh status
systemctl is-enabled cpu-performance.service
systemctl show cpu-performance.service -p Result -p ExecMainStatus
journalctl -b -u cpu-performance.service --no-pager
systemctl list-timers cpu-performance.timer --no-pager
```

所有支持 cpufreq 的策略应显示 `performance`。服务应是 `enabled`，执行成功为 `Result=success`、`ExecMainStatus=0`。这里的 oneshot 执行完通常是 `inactive (dead)`，不是错误；它故意不使用 `RemainAfterExit=yes`，以允许 timer 再次触发。日志包含每次执行的完整输出，定时校正会产生较多日志，由系统 journald 的保留配置管理。

手动重新应用已安装的配置：

```bash
sudo systemctl restart cpu-performance.service
```

## 关闭与卸载

仅关闭持续校正，保留开机设置：

```bash
sudo systemctl disable --now cpu-performance.timer
```

完整卸载可以选择以下两种方式：使用脚本，或按步骤手动操作。

### 使用脚本卸载

预览卸载计划，不需要 sudo，也不执行 systemctl 或删除文件：

```bash
bash sh/uninstall-performance-service.sh --dry-run
```

正式卸载：

```bash
sudo bash sh/uninstall-performance-service.sh
```

卸载脚本先停止并禁用 `cpu-performance.timer`，再停止并禁用 `cpu-performance.service`，确认未运行后删除 `/etc/systemd/system/` 中对应的两个单元及 `/usr/local/sbin/set-cpu-performance.sh`，最后重新加载 systemd。停止或确认状态失败时不继续删除文件；已完成的操作不会自动回滚。文件或单元已经不存在时打印跳过，可以重复执行。

### 手动卸载

客户也可以不用卸载脚本，按以下步骤逐项执行。

1. 先停止并禁用定时器，再停止并禁用开机服务：

```bash
sudo systemctl disable --now cpu-performance.timer
sudo systemctl disable --now cpu-performance.service
```

2. 检查两个单元的状态：

```bash
systemctl show cpu-performance.timer cpu-performance.service -p Id -p ActiveState
```

正常应均为 `ActiveState=inactive`。若停止命令失败或仍显示 `active`、`activating`、`deactivating` 等状态，应先排查，不要继续删除文件。若已停止但显示 `failed`，可仅清理本工具的失败状态，再检查一次：

```bash
sudo systemctl reset-failed cpu-performance.timer cpu-performance.service
```

3. 确认已停止后，删除两个单元文件和已安装的设置脚本：

```bash
sudo rm -f /etc/systemd/system/cpu-performance.timer /etc/systemd/system/cpu-performance.service
sudo rm -f /usr/local/sbin/set-cpu-performance.sh
```

4. 重新加载 systemd 配置：

```bash
sudo systemctl daemon-reload
```

如果单元已经不存在，相关 systemctl 命令可能提示找不到单元；确认对应文件已删除且没有残留的运行单元后，再处理后续步骤。`rm -f` 可以跳过已不存在的文件。

### 卸载后的状态

两种方式都保留安装产生的 `.bak.*` 备份、项目源码和历史日志，不全局清理其他服务的失败状态。卸载不会恢复 CPU 当前 governor/EPP，也不会自动还原安装前已有的同名文件。如需恢复，根据首次打印的原值手动设置，或按打印的备份路径还原旧文件后重新加载 systemd。不要假设所有机器的原值都是 powersave。

## 注意事项

CPU governor 的 performance 与 GNOME 的“性能”电源配置不是同一个接口；此工具设置 CPU governor，可选设置 EPP，不修改桌面电源配置。现代 CPU 在 performance 下仍受温度、功耗、BIOS、Turbo 和空闲状态影响，并不保证一直运行在最高频率。

机器人控制机上，应监控温度、实际频率及控制周期抖动。performance 不等于实时调度保障；没有测量依据时不要直接关闭所有节能机制。

## 本地测试

```bash
bash -n sh/read-cpu-status.sh sh/set-cpu-performance.sh sh/install-performance-service.sh sh/uninstall-performance-service.sh tests/test-cpu-performance.sh tests/test-installer.sh tests/test-read-cpu-status.sh tests/test-cpu-order.sh tests/test-uninstaller.sh
bash tests/test-cpu-performance.sh
bash tests/test-installer.sh
bash tests/test-read-cpu-status.sh
bash tests/test-cpu-order.sh
bash tests/test-uninstaller.sh
```

测试使用临时目录模拟 sysfs，安装测试使用 `--dry-run`，检查预览与独立配置文件一致，不会修改真实 CPU 或安装服务。若有 `systemd-analyze`，测试会校验单元格式，并仅在测试副本中将尚未安装的 ExecStart 替换为 `/bin/true`。真实权限、内核驱动是否接受写入及重启效果需要在目标机器上验证。

卸载测试使用临时文件和模拟 systemctl，覆盖预览、先停定时器再停服务、停止失败或仍在运行时不删除、备份保留和重复卸载，不操作真实系统服务或安装文件。

`CPU_SYSFS_ROOT` 环境变量仅供设置脚本的模拟测试使用；正常运行不要设置它，安装脚本拒绝非真实 sysfs 路径。
