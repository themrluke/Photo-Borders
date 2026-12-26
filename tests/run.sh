#!/bin/zsh
# Builds the app's code together with the tests and runs them. Uses made-up pictures only, and never touches your saved post.
set -e
cd "${0:a:h}/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
sed '/^@main enum Entry/,$d' src/App.swift > "$T/App.swift"      # everything except the app's own start
swiftc -O -swift-version 5 -parse-as-library src/Engine.swift src/Cutout.swift src/Text.swift src/Brush.swift src/Level.swift src/Wide.swift "$T/App.swift" tests/Tests.swift -o "$T/tests"
# Settings go in as variables, because macOS treats loose words after a command as files to open, and then shows no window.
# PB_SNAP switches saving off. "./tests/run.sh window" runs only the window test.
PB_SNAP="/nonexistent|/dev/null" PB_TESTS="$T" PB_ONLY="$1" "$T/tests"
