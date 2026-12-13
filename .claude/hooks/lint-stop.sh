#!/usr/bin/env bash
# Stop hook: 매 턴 fork 불변식을, Swift·번역 파일이 바뀐 턴에는 CI 의 lint(SwiftLint·SwiftFormat·번역 검사)를 돌려
# 실패를 Claude 에게 되돌린다(exit 2). PostToolUse 가 아닌 이유: upstream merge 는 Edit 을 거치지 않는다.
set -uo pipefail
GLOBS=('*.swift' '*.xcstrings' '.swiftlint.yml' '.swiftformat' 'scripts/*.py' '.github/workflows/CI.yml')   # lint 는 이 파일이 바뀌었을 때만

input=$(cat)
# 되돌린 뒤의 두 번째 Stop 은 통과시킨다 — 고치지 못해도 무한 루프가 되지 않게. jq 없는 기기도 있어 grep 으로 본다.
grep -qE '"stop_hook_active"[[:space:]]*:[[:space:]]*true' <<<"$input" && exit 0
cd "${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null)}" || exit 0

# fork 불변식: upstream sync 가 되살리기 쉬운 것. merge 는 편집 없이 들어오므로 변경 여부와 상관없이 매번 본다.
bad=""
hits=$(git grep --untracked -n -F PostHogProjectToken -- '*.plist' '*.xcconfig' '*.pbxproj') &&   # Swift 코드는 키 이름을 읽기만 한다
  bad+="- PostHogProjectToken 키가 돌아왔다 → 키를 지운다(이 fork 는 upstream 텔레메트리로 보내지 않는다):"$'\n'"$hits"$'\n'
hits=$(git grep --untracked -n -i -E 'github\.com/frankea/Whisky/(issues|discussions)' -- '*.swift' '*.xcstrings' '*.plist') &&
  bad+="- upstream 이슈 트래커 링크 → 링크와 그 메뉴·문구를 지운다(이 fork 는 upstream 에 신고하지 않는다):"$'\n'"$hits"$'\n'
[ -z "$bad" ] || { printf 'fork 불변식 위반 — 고친 뒤 끝낼 것:\n%s' "$bad" >&2; exit 2; }

[ -n "$(git status --porcelain -- "${GLOBS[@]}" 2>/dev/null)" ] || exit 0

# CI.yml 이 고정한 SwiftFormat 버전. brew 판은 규칙이 달라(0.64 는 이 레포에서 496건 오탐) 쓰지 않는다. 없으면 건너뛴다.
sfv=$(grep -oE 'SwiftFormat/releases/download/[0-9.]+' .github/workflows/CI.yml | cut -d/ -f4)
SF="$HOME/.local/bin/swiftformat-$sfv"
LINT=(bash -c 'swiftlint lint --strict --quiet; a=$?
  b=0; [ -x "$0" ] && { "$0" --lint .; b=$?; }   # --quiet 는 위반 줄까지 숨긴다
  ./scripts/british-english.py --check | grep -v "^en-GB covers"; c=${PIPESTATUS[0]}
  ./scripts/check-placeholder-translations.py | grep -v "^No placeholder"; d=${PIPESTATUS[0]}
  exit $((a | b | c | d))' "$SF")
HIT=': (error|warning):|out of date|not a translation|^  '   # 되돌릴 줄: lint 위치, 번역 검사 요약과 키 목록

# 마지막 통과 때와 변경 내용이 같으면 건너뛴다 — 커밋 안 된 변경이 남은 채 질문만 한 턴에 lint 를 다시 돌리지 않게.
sig=$({ git diff HEAD -- "${GLOBS[@]}"; git ls-files -o --exclude-standard -- "${GLOBS[@]}"
        git ls-files -oz --exclude-standard -- "${GLOBS[@]}" | xargs -0 cat; } 2>/dev/null | git hash-object --stdin)
ok=$(git rev-parse --git-path lint-stop.ok)

# 한 폴더에서 한 번에 하나만 — 여러 세션이 같은 작업 트리에서 동시에 끝날 때.
lock=$(git rev-parse --git-path lint-stop.lock) got=
for _ in $(seq 60); do
  mkdir "$lock" 2>/dev/null && { got=1; break; }
  [ -n "$(find "$lock" -maxdepth 0 -mmin +4 2>/dev/null)" ] && rmdir "$lock" 2>/dev/null   # 타임아웃으로 죽은 hook 이 남긴 잠금
  sleep 2
done
[ -n "$got" ] || exit 0   # 다른 세션이 아직 lint 중이다. 다음 턴에 다시 본다
trap 'rmdir "$lock" 2>/dev/null' EXIT
[ "$(cat "$ok" 2>/dev/null)" = "$sig" ] && exit 0   # 기다리는 동안 다른 세션이 같은 상태를 이미 통과시켰을 수 있다

out=$("${LINT[@]}" 2>&1) && { [ -x "$SF" ] && echo "$sig" > "$ok"; exit 0; }   # SwiftFormat 을 건너뛴 통과는 기억하지 않는다
errs=$(grep -E "$HIT" <<<"$out" | sed "s|$PWD/||" | head -30)
[ -n "$errs" ] || exit 0   # 위반이 아닌 실패(도구 없음 등)는 이 hook 의 몫이 아니다
fix="번역은 ./scripts/british-english.py 를 돌린다."
[ -x "$SF" ] && fix="SwiftFormat 은 $SF <파일> 로 고친다(brew 의 swiftformat 은 CI 와 규칙이 달라 쓰지 않는다). $fix"
printf 'lint 위반 — 고친 뒤 끝낼 것. %s\n%s\n' "$fix" "$errs" >&2
exit 2
