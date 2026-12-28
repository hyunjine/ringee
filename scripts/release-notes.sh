#!/usr/bin/env bash
# 승격 PR (develop/vX.Y.Z → release) 본문을 표준 입력으로 받아 사용자 노트로 다듬어 출력한다.
#   - HTML 주석 (<!-- ... -->, 여러 줄 포함) 을 지운다
#   - `🤖 Generated with ...` 줄을 지운다
#   - 앞뒤 빈 줄을 지운다
# 남은 본문이 비었거나 목록 항목 (`- ...`) 이 하나도 없으면 실패한다.
#
#   scripts/release-notes.sh < body.md
#   gh pr view <PR 번호> --json body --jq .body | scripts/release-notes.sh
#
# Release Check (승격 PR 검사) 와 Release (GitHub Release 생성) 가 같은 규칙으로 읽도록 둘 다 이 스크립트를 쓴다.
set -euo pipefail

die() { echo "error: $*" >&2; exit 1; }

# perl 은 바이트 단위로 본다 — 🤖 도 UTF-8 바이트 그대로 비교된다.
NOTES=$(tr -d '\r' | perl -0777 -pe '
  s/<!--.*?-->//gs;
  s/^[ \t]*🤖[ \t]*Generated with.*$//mg;
  s/[ \t]+$//mg;
  s/\n{3,}/\n\n/g;
  s/\A\n+//;
  s/\s+\z//;
')

[ -n "$NOTES" ] || die "승격 PR 본문이 비었다 — 사용자 노트를 '- ' 목록으로 쓴다"
printf '%s\n' "$NOTES" | grep -qE '^[[:space:]]*[-*] ' ||
  die "승격 PR 본문에 목록 항목 (- ...) 이 하나도 없다"
printf '%s\n' "$NOTES"
