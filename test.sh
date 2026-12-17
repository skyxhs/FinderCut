#!/bin/bash
# FinderCut 工程化测试入口：
#   1) 单元测试（决策引擎纯逻辑）
#   2) 端到端测试（真实合成按键驱动真实访达，需已授予辅助功能权限）
#   3) 单实例测试（重复启动不产生第二个菜单栏图标）
# 用法：./test.sh [app 路径，默认 ~/Applications/FinderCut.app]
set -uo pipefail

APP="${1:-$HOME/Applications/FinderCut.app}"
BIN="$APP/Contents/MacOS/FinderCut"
E2E_LOG="$HOME/Library/Logs/FinderCut.e2e.log"
REPORT="$HOME/Library/Logs/FinderCut.report.txt"
mkdir -p "$(dirname "$REPORT")"
: > "$REPORT"
log() { echo "$@" | tee -a "$REPORT"; }

[ -x "$BIN" ] || { echo "找不到可执行文件：$BIN"; exit 2; }

# ---------- 1. 单元测试 ----------
log "== 1. 单元测试（决策引擎）=="
"$BIN" --unit-test 2>&1 | tee -a "$REPORT"
UNIT_RC=${PIPESTATUS[0]}
if [ "$UNIT_RC" -eq 0 ]; then log "RESULT 单元测试: PASS"; else log "RESULT 单元测试: FAIL"; fi

# ---------- 2. 端到端测试 ----------
log ""
log "== 2. 端到端测试（真实访达）=="
pkill -x FinderCut 2>/dev/null
sleep 1
rm -f "$E2E_LOG"
open -n "$APP" --args --e2e
for i in $(seq 1 240); do
  grep -q "^\[.*\] SUMMARY" "$E2E_LOG" 2>/dev/null && break
  sleep 0.5
done
if [ -f "$E2E_LOG" ]; then
  cat "$E2E_LOG" | tee -a "$REPORT"
else
  log "FAIL  端到端测试没有任何输出（可能未授予辅助功能权限，或事件监听未启动）"
fi
if grep -q "SUMMARY pass=[0-9]* fail=0" "$E2E_LOG" 2>/dev/null; then
  log "RESULT 端到端测试: PASS"
else
  log "RESULT 端到端测试: FAIL"
fi

# ---------- 3. 单实例测试 ----------
log ""
log "== 3. 单实例测试 =="
pkill -x FinderCut 2>/dev/null
sleep 1
open "$APP"
sleep 2.5
C1=$(pgrep -x FinderCut | wc -l | tr -d ' ')
open -n "$APP"          # 强行再拉起一个实例
sleep 2.5
C2=$(pgrep -x FinderCut | wc -l | tr -d ' ')
if [ "$C1" = "1" ] && [ "$C2" = "1" ]; then
  log "PASS  单实例：首次启动进程数=1，重复启动后进程数仍=1（第二个实例已自锁退出）"
  log "RESULT 单实例测试: PASS"
else
  log "FAIL  单实例：首次启动进程数=$C1，重复启动后进程数=$C2（期望均为 1）"
  log "RESULT 单实例测试: FAIL"
fi

# 清理：只保留一个正常运行实例
pkill -x FinderCut 2>/dev/null
sleep 1
open "$APP"
sleep 1.5
log ""
log "== 报告已保存：$REPORT =="