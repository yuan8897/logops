# 成员3 · analyze.sh 实测验证记录

- 验证时间：2026-12-02 17:19–17:20（虚拟机 Ubuntu 24.04.3 LTS）
- 仓库：`linux_logops-main`（GitHub `yuan8897/linux_logops` 下载包，与 main 一致）
- 环境：Bash 5.2.21、mawk 1.3.4（Ubuntu 22.04 默认的 awk 实现，与老师验收环境一致）、docker 不影响本次纯分析验证
- 验证方式：将仓库上传到虚拟机 `/home/zzh-lars/logops`，跑 `tests/analyze-tests.sh` + 十万行独立核对 + 边界用例

## 一、11 组回归测试（tests/analyze-tests.sh）——全部 PASS，exit 0

```text
PASS all production Bash syntax
PASS five entry points --help work before dependency checks
PASS missing and invalid arguments return 2
PASS total, IP, status, 5xx and separate calendar days are exact
PASS TOP ties are deterministic and --top is respected
PASS HTML and Markdown table content is escaped
PASS malformed input fails without overwriting previous report
PASS empty file gives zero totals
PASS final line without newline is counted
PASS 100000-line fixture: 100000 requests, 200 IPs, 30000 5xx
PASS generator is idempotent and preserves existing logs
PASS groups: 11
```

## 二、十万行独立核对（M2 核心验收项）——差值 0

```text
PASS total=100000 unique_ip=200 5xx=30000；三项与CSV差值均为0
状态码类别（次数、类别）：
  50000 2
  10000 3
  10000 4
  30000 5
```

手工 grep/awk 对账（独立计算）：

```text
手工: total=100000 ips=200 5xx=30000
```

CSV 三项（BOM + CRLF + 引用转义，Excel 可直接打开）：

```text
"total","requests",100000
"unique_ip","ips",200
"total_5xx","errors",30000
```

## 三、输出产物（out/）

```text
-rw-r--r--  7337  index.html    （CSV 静态看板，由 lib/dashboard.sh 渲染）
-rw-r--r--  2251  report.md     （六类指标 Markdown 报告）
-rw-r--r--  1763  summary.csv   （BOM/CRLF，Excel 兼容）
```

report.md 六大章节齐全：总请求数 / 独立 IP 数 / TOP 10 URL / 状态码分布 / 5xx 明细 / 按小时请求趋势。

## 四、边界与异常用例（答辩必问点）

| 用例 | 预期 | 实测 | 结果 |
|---|---|---|---|
| 缺参 `bash analyze.sh` | exit 2 | rc=2 | PASS |
| `--top 0`（非法值） | exit 2 | rc=2 | PASS |
| `--help` | exit 0 + 用法 | rc=0，打印用法 | PASS |
| `.gz` 压缩日志 | 拒绝并提示先解压 | rc=1，提示"请先 gzip -dc" | PASS |
| 追加坏行后重跑 | exit 1 且不覆盖旧报告 | rc=1，报告 sha256 前后一致 | PASS |
| 空文件 | exit 0，全部 0 | rc=0，total/unique_ip/total_5xx 均 0 | PASS |

## 五、结论

成员 3 负责的 M2 模块（analyze.sh + lib/analysis.sh + tools/verify-metrics.sh + tests/analyze-tests.sh）在真实 Linux 环境全部验收通过：

- 六类指标与手工 grep/awk 对账差值 0（验收项 5）
- report.md 六章齐全、summary.csv 可被 Excel 打开（验收项 6）
- 参数校验：缺参/非法参数 exit 2、--help 可用（验收项 4）
- 空输入与坏行处理符合要求（M2 附加项）

现场第 ③ 步演示（随机指一个指标让教师核对）可直接用上述实测结果。
