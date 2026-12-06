# logops：基于 Shell 与 Docker 的日志分析服务

《Unix 与 Linux 系统》课程设计项目仓库（`yuan8897/logops`）。本仓库用于小组成员按模块分工协作上传、集成与交付，实现初始化、六类日志分析、容器编排部署、巡检告警以及五项选做功能。

## 当前仓库内容

| 文件或目录 | 说明 |
|---|---|
| `README.md` | 项目说明、环境要求、协作流程与小组成员分工表 |
| [成员上传清单](成员上传清单.md) | 成员1—6的文件责任、上传顺序与验收职责 |
| `init.sh`、`analyze.sh`、`deploy.sh`、`check.sh` | 初始化、六类日志分析、一键部署与巡检告警入口 |
| `Dockerfile`、`compose.yml`、`conf/` | 多阶段镜像构建、容器编排与Nginx配置 |
| `lib/`、`tools/`、`tests/`、`Makefile` | 公共模块、运维工具、自动化测试与快捷验收目标 |
| [课程设计报告](课程设计报告.md) | 需求、设计、实现、关键问题、测试、分工及改进的八节报告 |
| [验收记录](验收记录.md) | 历史验收记录与2026-12-06成员6最终交付复核 |
| `assets/dashboard.png` | 由真实`summary.csv`渲染的看板验收截图 |

> 各模块已按分工完成集成，成员6在独立分支完成最终复测与交付。初始化、部署、全量测试和六步演示命令见下文。

## 协作获取与环境要求

### 1. 克隆仓库（协作者）

接受仓库协作者邀请后，在各自虚拟机配置个人 GitHub SSH Key（或 Personal Access Token）并克隆：

```bash
git clone git@github.com:yuan8897/logops.git logops
cd logops
```

### 2. 运行环境

- 操作系统：Linux（Ubuntu 22.04+）
- 基础依赖：`bash`、`git`、`docker`、`docker compose`（v2）、`awk`、`sed`、`grep`、`sort`、`uniq`、`cut`、`coreutils`、`flock`、`df`、`free`、`ss`、`cron`
- 检测工具：`shellcheck`、`make`
- 部署与分析过程不依赖 Python、Node 或在线分析服务。

### 3. 提前缓存基础镜像

部署阶段使用本地镜像缓存，不在演示中临时下载：

```bash
base=$(sed -n 's/^BASE_IMAGE=//p' .env.example)
database=$(sed -n 's/^DB_IMAGE=//p' .env.example)
docker pull "$base"
docker pull "$database"
docker image inspect "$base" "$database" >/dev/null
```

## 分支上传顺序与合并流程

按 **成员 2 → 成员 4 → 成员 1 → 成员 3 → 成员 5 → 成员 6** 的顺序依次执行：**拉取最新 `main` → 新建分支提交负责文件 → 合并入 `main` → 下一位成员拉取最新 `main` 后再开分支**（具体文件对照 [成员上传清单](成员上传清单.md)）：

```bash
git switch main
git pull origin main
git switch -c feat/自己的模块
git add <自己负责的文件>
git commit -m "feat: describe completed work"
git push -u origin feat/自己的模块
```

全部模块按序合并到 `main` 后，项目将包含以下核心入口与目录：

```text
logops/
  README.md 成员上传清单.md
  init.sh analyze.sh deploy.sh check.sh generate-log.sh
  Dockerfile compose.yml .env.example Makefile
  lib/       公共函数、分析、CSV看板与部署实现
  conf/      Nginx、cron模板、镜像来源锁记录
  tools/     指标核验、系统检查、调度、归档、数据库与演示
  tests/     分析、工具与集成验收代码
  assets/    看板验收截图
  data/      原始日志与数据库备份（运行生成，不入库）
  out/       报表、看板与告警日志（运行生成，不入库）
```

## 集成后的核心使用与检测（由成员 6 执行）

全部模块就绪后，按三条核心命令完成初始化、一键部署与巡检：

```bash
./init.sh
./deploy.sh
./check.sh
```

随后由成员 6 执行全量测试、五项选做核验及六步现场演示：

```bash
bash tests/analyze-tests.sh
bash tests/tool-tests.sh
bash tools/container-smoke.sh
bash tools/database.sh verify
bash tools/inspect-system.sh
bash tests/integration-tests.sh
make build && make up && make check && make report
bash tools/demo.sh
```

## 小组分工表

| 姓名 | 学号 | 角色 | 负责模块 |
|---|---|---|---|
| 孙源 | 202421130264 | 成员 1／组长 | 整体架构、五项选做实现（多阶段小镜像、7天清理、全库备份恢复、CSV看板、Makefile） |
| 王胡蝶 | 202421130051 | 成员 2 | 初始化（`init.sh`）、部署（`deploy.sh`）、公共配置与环境迁移 |
| 钟子涵 | 202421130189 | 成员 3 | 六类日志分析（`analyze.sh`）、指标独立核验与回归测试 |
| 周文杰 | 202421130149 | 成员 4 | 多阶段镜像（`Dockerfile`）、Compose 编排、Nginx 配置与容器冒烟 |
| 何传慧 | 202421090044 | 成员 5 | 10 万行样例生成（`generate-log.sh`）、资源巡检（`check.sh`）与 `cron` 调度 |
| 刘童舒 | 202421090430 | 成员 6 | 最终检测、全流程集成验收、课程设计报告、演示与交付 |
