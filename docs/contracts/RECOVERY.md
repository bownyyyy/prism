# 备份、彻底删除与空机恢复

**Oracle 实例例外。** 已在 Windows 上生成专属恢复密钥，Oracle 服务器只有公钥。私钥由 Windows 当前用户的 DPAPI 保护，位于 %LOCALAPPDATA%\Prism\Oracle-Recovery-1\recovery.dpapi。不要将此文件当作明文 PEM。跨机器恢复之前，需要在原用户下用 E:\CodeProject\vps\service\prism\ops\Export-Recovery.ps1 导出到受保护的独立离线介质。首次已通过 pull-backup.py 拉取并验证密文，后续仍需定期拉取最新密文与删除记录。下文首次初始化步骤只适用于其他全新实例。

Prism 使用 PostgreSQL 的自定义格式逻辑备份。它包括本人原件、附件、历史版本、定义、活动、回执和工作。仅在设备里的草稿、仅本机资料、未上传的修改和系统闹钟不在主库备份中。旧设备保持原样，待恢复成功后再单独核对。

## 1.3 的存储升级和回退

**正式库升级前先备份，校验密文并保存最新删除链。** 保留上一版镜像、配置、覆盖文件和原卷。停止旧核心后只启动一个新核心。首次打开在 PostgreSQL 单写锁下，按键分批扫描旧修订和活动。已完成批次允许重复处理，全部就绪才把 `prism_storage` 的格式写为 1。不要在转换期间或之后直接启动 1.2 核心。

| 表或行 | 用途与恢复要求 |
| --- | --- |
| prism_rows | 当前与历史修订、活动和操作凭据。转换不改变修订号和游标。含媒体的修订可能指向同卷二进制。 |
| prism_media、prism_media_links | 相同附件按内容复用，最后一处修订引用移除后清理。缺失或摘要不符停止读取，禁止用空文件替代。 |
| prism_edges、prism_storage | 来源反向索引与存储版本。备份须保留整个数据库，单独导出 prism_rows 已不足以恢复。 |
| vector/ 行 | 可重建派生数据，受同样的读取与删除限制。恢复时先应用最新删除记录。关闭后台权限或不启用 E1 会清除索引。 |

回退到只支持内联照片的旧核心时，先再做一次备份，停止所有连接该主库的核心和其他维护操作。以下命令在**保留 1.3 镜像与配置**时运行，database 仍保持运行。只在需要降级时使用。

```sh
docker compose stop core
docker compose run --no-deps --rm -T core node core/inline-legacy.mjs --restore-inline
docker compose exec -T database psql -U prism -d prism -Atc \
  "SELECT format,(SELECT count(*) FROM prism_media_links),(SELECT count(*) FROM prism_media) FROM prism_storage WHERE id=1"
```

只有转换成功且查询为 `0|0|0` 时才还原旧版配置和镜像，保持应用层覆盖文件、授权、配对和卷不变。然后单独启动旧核心，检查写锁、健康、游标、原件和活动。转换中断时保持旧核心停止，排除磁盘或数据问题后重跑 1.3 转换器，或使用独立空卷恢复。禁止删除正式卷、改格式标志跳过转换，或让新旧核心同时接入。

E1 服务镜像与模型文件不在数据库备份内。恢复到新主机时按 [部署说明](README.md) 另行准备并核准摘要。没有 E1 可先使用基础编排，完成本人授权复查后再重建索引。数据库内的向量应与原文同等保护。

## 日常备份

主机须能运行 Node 24 和 Docker Compose，在工作目录运行。首次 node deploy/init.mjs 生成 3072 位 RSA 恢复密钥对，公钥留在 .secrets/backup.pub，私钥 .secrets/recovery.pem 应复制到受保护的离线存储并验证后移出服务器。不要丢失私钥。备份工具使用随机 AES-256-GCM 数据密钥，RSA-OAEP/SHA-256 封装数据密钥，包含库号和删除检查点的头部随密文认证。口令和生产模型密钥另行安全配置。

```sh
cd /opt/prism
node deploy/backup.mjs backup
node deploy/backup.mjs verify /path/backup.prismbak /media/offline/recovery.pem
```

默认在 .local/backups 下保留最近 30 份成功的本机备份。正在写入的文件以 .partial 结尾，不能用于恢复。另一份可以通过已经挂载并限制访问的异机目录提供。PRISM_SECOND_COPY 应指向独立介质，工具仅核对目录和复制结果，不能确认挂载是否真的位于另一台机器。请监测挂载状态，设置异地目录自身的保留策略，定期从第二份密文演练。PRISM_KEEP 设置本机保留份数，至少 2。以实际备份文件体积计算是否能在 100 GB 预算中同时保留数据库、镜像、工作文件和多份备份。

### 每日执行

[service](deploy/prism-backup.service) 和 [timer](deploy/prism-backup.timer) 适用于系统级 systemd，默认每天当地时间 02:20 加少量随机延迟，停机错过后补一次。默认目录 /opt/prism，路径不同需相应调整。系统任务的 Node 和 Docker 必须在服务 PATH 内。先确认命令行一次备份已成功。/etc/prism-backup.conf 是给主机任务的可选配置，示例为两行 PRISM_KEEP=14 和 PRISM_SECOND_COPY=/mnt/offsite/prism 。系统任务要与日常部署使用同一个 Compose 项目名。

```sh
sudo install -m 0644 deploy/prism-backup.service deploy/prism-backup.timer /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now prism-backup.timer
sudo systemctl start prism-backup.service
sudo journalctl -u prism-backup.service -n 30
sudo systemctl list-timers prism-backup.timer
```

这里提供服务单元，没有在开发电脑上安装计划任务。尚未配置另一处时命令会明确告警。备份失败先检查 PostgreSQL 健康、空间、挂载和文件访问权，不要为排错打印密钥。

## 删除后要保留什么

核心将彻底删除的对象编号写入 .local/fences/deleted.jsonl，并更新 .local/fences/deleted.jsonl.head。两者合起来保留不含正文的删除链。每次备份应一并复制最新的这两个文件，发生重要删除后尽快复制到受信任的独立存储。恢复旧备份要使用**最新同库删除记录**，使用备份当天的旧记录可能遗漏以后的删除。同一整套文件若都被回滚到相同旧日期，离线校验无法推断之后的事件。丢失最新删除记录时不要把旧备份上线。

- 先停止使用、传播墓碑，再以当前权限重建派生内容。已经删除的来源及其生成字段被清理，单独写下的正文保留。逐字节仍在旧密文、PostgreSQL 物理页面、WAL、旧导出或离线设备中的资料，不等于已经无痕擦除。备份过期另行销毁。已经外发给获准模型和外部服务的内容无法在本机收回。
- 空文件、截断、错误个人库号、陈旧到早于备份检查点、摘要不符或恢复中断会导致拒绝。不要随手清空删除链或去掉恢复锁。若写入过程突然断电造成损坏，先保全所有副本并与最近的独立检查点核对。
- 恢复工具从同一打开的备份文件验证密文，再以事务导入，要求文件所在介质在恢复期间可信且只读。请只恢复自己产生和信任的备份。不要导入来源未知的数据库文件。

## 在空库演练或恢复

使用独立目录，新的 Compose 项目名和端口，避免与正在运行的原实例共享卷。先按 [部署说明](README.md) 加载镜像和 .env，暂时不要启动核心或模型。以下演练使用没有同名数据卷的新项目。将旧私钥保留在离线介质，初始化新密钥对用于将来的备份，也要另存。

```sh
cd /opt/prism-restore
export COMPOSE_PROJECT_NAME=prism-recovery-01
export PRISM_PORT=17421
node deploy/init.mjs
cp /mnt/offsite/prism/deleted.jsonl /mnt/offsite/prism/deleted.jsonl.head .local/fences/
if [ "$(id -u)" = 0 ]; then
  chown 1000:1000 .local/fences/deleted.jsonl .local/fences/deleted.jsonl.head
fi
docker compose up -d --wait database
node deploy/backup.mjs verify /mnt/offsite/prism/selected.prismbak /media/offline/recovery.pem
node deploy/backup.mjs restore /mnt/offsite/prism/selected.prismbak /media/offline/recovery.pem
docker compose up -d --no-build --wait core
docker compose exec -T core node core/admin.mjs invite
```

若用 root 复制文件，需使容器用户 1000 对两个删除文件及所在目录有读写权。旧库恢复只允许空库，工具会拒绝运行中的核心、已初始化的表和不匹配的删除记录。恢复锁为 deleted.jsonl.restoring。锁还在时请隔离该恢复实例，保存错误记录，在新的空目录和独立空卷重新开始。不要用清理正式卷的方式重试。

1. 旧配对凭据和邀请失效。先配对空白设备，逐项核对保留的文字与附件、最后修改、活动与已删除项目。若新库回退到了较早的时间点，请单独保存原设备离线改动，避免它与旧备份直接混合。
2. 恢复先把运行租约里的已提交回执转入工作，再清理运行缓存。恢复会停用委托、暂停未完成工作，并设置全库「恢复保护」和关闭后台整理。仍有结果未知的操作保留在 reconciling，按原操作号核对。工作中的回执只说明当时发生过写入，继续前还要核对当前版本和本人后续改动。设备提醒状态标为待核对。不要直接重放预约，先去负责的设备取消或核查。先审查使用范围、模型接收方、已有扩展与旧设备，再从设置中手动取消恢复保护并按需要启用工作。
3. 核对完成后再切换 HTTPS 入口，保留原实例的独立备份。演练结束时只停止演练项目。定期复查保留的私钥能验证密文。

实测范围见 [恢复证据](evidence/recovery.txt) 和 [自动化用例](tests/cascade.test.mjs)。本地使用两个 Docker Compose 项目和全新 PostgreSQL 数据卷。另测第二目录密文认证，未声称已建立异地存储。
