#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cc -std=c11 -Wall -Wextra -Werror -pedantic Core/Rules.c Tests/test.c -o "$tmp/test"
"$tmp/test"
python3 Tests/check.py
case "$(uname)" in
    Darwin) flag=-dynamiclib ;;
    *) flag=-shared ;;
esac
cc -std=c11 -fPIC "$flag" Core/Rules.c -o "$tmp/rules.so"
python3 Tests/model.py "$tmp/rules.so"

if [ "$(uname)" = Darwin ]; then
    cc -c Core/Rules.c -o "$tmp/rules.o"
    swiftc -import-objc-header Core/Rules.h "$tmp/rules.o" Core/Store.swift Host/Intake.swift Tests/IntakeTests.swift -o "$tmp/intake"
    "$tmp/intake"
    for suite in SuggestionTests InboxTests BusinessTests InferenceTests LearningTests AutomaticTests; do
        swiftc -import-objc-header Core/Rules.h "$tmp/rules.o" Core/Store.swift Host/Intake.swift \
            Host/ContextTopics.swift Host/Suggestions.swift Host/SuggestionInbox.swift \
            Host/BusinessQuery.swift Host/InferenceRules.swift Host/CallLearning.swift Host/AutomaticPlan.swift \
            "Tests/$suite.swift" -o "$tmp/$suite"
        "$tmp/$suite"
    done
fi
