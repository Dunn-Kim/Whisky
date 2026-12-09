#!/usr/bin/env bash
# Stop hook (agent-rulebook repo-guardrails 템플릿): 바뀐 소스가 있으면 스택 lint 를 돌려 위반을 Claude 에게 되돌린다(exit 2).
# 규칙은 lint 설정 한 곳에 둔다. 이 스크립트는 실행만 한다. PostToolUse 가 아닌 이유: 편집마다 gradle 을 돌리면 느리다.
# 설치: 레포 .claude/hooks/lint-stop.sh 로 복사하고 아래 세 값을 맞춘 뒤 settings.json 에 등록한다.
#   "Stop": [{"hooks": [{"type": "command", "command": "bash \"${CLAUDE_PROJECT_DIR:-.}/.claude/hooks/lint-stop.sh\"", "timeout": 180}]}]
# Codex: .codex/hooks.json 에 같은 모양으로 "Stop" 을 두고 command 는 bash "$(git rev-parse --show-toplevel)/.claude/hooks/lint-stop.sh".
#   Codex 도 exit 2 + stderr 를 이어 갈 프롬프트로 쓴다. 새·바뀐 hook 은 사용자가 Codex 에서 신뢰 승인해야 돈다.
# 예: eslint → GLOBS=('*.ts' '*.tsx') LINT=(npx eslint .) HIT='error'
set -uo pipefail
GLOBS=('*.swift' '*.xcstrings' '.swiftlint.yml' '.swiftformat')   # 이 파일이 바뀌었을 때만 돈다. lint 설정도 넣어 면제 정리를 확인한다
# CI(.github/workflows/CI.yml)의 lint·format·localization 잡과 같은 검사. 전부 돌려 한 번에 되돌린다.
# 폴더를 나열하는 이유: build/ 에 패키지 체크아웃이 있어 . 을 넘기면 남의 코드까지 본다.
# swiftformat 은 CI 가 0.58.7 고정이다. build/tools/sf/swiftformat 이 없으면 PATH 의 것을 쓰고, 둘 다 없으면 건너뛴다(.github/hooks/pre-commit 과 같다).
LINT=(bash -c '
  [ -d /Applications/Xcode.app ] && export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}  # swiftlint 는 Xcode 의 sourcekit 이 필요하다
  D=(Whisky WhiskyCmd WhiskyKit WhiskyThumbnail WhiskyUITests)
  sf=build/tools/sf/swiftformat; [ -x "$sf" ] || sf=$(command -v swiftformat)
  r=0
  swiftlint lint --strict --quiet "${D[@]}" || r=1
  [ -z "$sf" ] || "$sf" "${D[@]}" --lint || r=1
  ./scripts/british-english.py --check || r=1
  ./scripts/check-placeholder-translations.py || r=1
  exit $r')
HIT=': error: |out of date|not a translation|^  '   # lint 오류 줄과 l10n 검사가 내는 머리·키 목록 줄

input=$(cat)
# 되돌린 뒤의 두 번째 Stop 은 통과시킨다 — 고치지 못해도 무한 루프가 되지 않게. jq 없는 기기도 있어 grep 으로 본다.
grep -qE '"stop_hook_active"[[:space:]]*:[[:space:]]*true' <<<"$input" && exit 0
cd "${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null)}" || exit 0   # Codex 에는 CLAUDE_PROJECT_DIR 이 없다
[ -n "$(git status --porcelain -- "${GLOBS[@]}" 2>/dev/null)" ] || exit 0

# 마지막 통과 때와 변경 내용이 같으면 건너뛴다 — 커밋 안 된 변경이 남은 채 질문만 한 턴에 lint 를 다시 돌리지 않게.
sig=$({ git diff HEAD -- "${GLOBS[@]}"; git ls-files -o --exclude-standard -- "${GLOBS[@]}"
        git ls-files -oz --exclude-standard -- "${GLOBS[@]}" | xargs -0 cat; } 2>/dev/null | git hash-object --stdin)
ok=$(git rev-parse --git-path lint-stop.ok)

# 한 폴더에서 한 번에 하나만 — 두 세션(Claude·Codex)의 gradle 이 build/ 를 같이 쓰면 가짜 컴파일 오류가 난다.
lock=$(git rev-parse --git-path lint-stop.lock) got=
for _ in $(seq 60); do
  mkdir "$lock" 2>/dev/null && { got=1; break; }
  [ -n "$(find "$lock" -maxdepth 0 -mmin +4 2>/dev/null)" ] && rmdir "$lock" 2>/dev/null   # 타임아웃으로 죽은 hook 이 남긴 잠금
  sleep 2
done
[ -n "$got" ] || exit 0   # 다른 세션이 아직 lint 중이다. 다음 턴에 다시 본다
trap 'rmdir "$lock" 2>/dev/null' EXIT
[ "$(cat "$ok" 2>/dev/null)" = "$sig" ] && exit 0   # 기다리는 동안 다른 세션이 같은 상태를 이미 통과시켰을 수 있다

out=$("${LINT[@]}" 2>&1) && { echo "$sig" > "$ok"; exit 0; }
errs=$(grep -E "$HIT" <<<"$out" | sed "s|$PWD/||" | head -30)
[ -n "$errs" ] || exit 0   # 위반·컴파일 오류가 아닌 실패(네트워크 등)는 이 hook 의 몫이 아니다
# LINT 가 bash -c 라 명령 대신 검사 이름을 적는다. file_header 는 메시지만으로 고칠 내용을 알 수 없어 방법을 붙인다.
printf 'CI 검사 위반 — 고친 뒤 끝낼 것 (swiftlint --strict, swiftformat --lint, l10n 검사):\n%s\n%s\n' "$errs" \
  '- File Header 위반: 같은 폴더 기존 .swift 파일의 머리 주석(파일명 줄, GPL 고지)을 복사해 파일명만 바꾼다.
- swiftformat 위반: 그 파일만 swiftformat <파일> 로 고친다. build/tools/sf/swiftformat(0.58.7)이 있으면 그것을 쓴다.' >&2
exit 2
