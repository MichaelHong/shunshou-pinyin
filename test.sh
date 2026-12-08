#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/shunshou-test.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
xcrun swiftc -O -swift-version 5 Sources/{Store,Diagnostics,PhraseEntry,Engine,Keyboard,ReleaseUpdates}.swift Tests/Acceptance.swift -o "$scratch/acceptance"
/usr/bin/sqlite3 -bail "$scratch/test.sqlite3" <<'SQL'
CREATE TABLE words (
  profile TEXT NOT NULL, input TEXT NOT NULL, text TEXT NOT NULL, uses INTEGER NOT NULL,
  last_used REAL NOT NULL, custom INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (profile, input, text)
);
INSERT INTO words VALUES ('我的词库', 'seed', '既有短语', 2, 1, 1);
SQL
"$scratch/acceptance" "$PWD/Resources/pinyin_simp.dict.yaml" "$scratch/test.sqlite3" \
    "$PWD/Resources/extended_phrases.tsv" "$PWD/Resources/ecommerce_phrases.tsv"
