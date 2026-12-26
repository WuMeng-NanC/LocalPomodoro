#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
mkdir -p .build/module-cache
sdk=$(xcrun --show-sdk-path)
if [[ -d "${sdk:h}/MacOSX26.sdk" ]]; then sdk="${sdk:h}/MacOSX26.sdk"; fi
compiler=(xcrun swiftc -sdk "$sdk" -swift-version 5 -target arm64-apple-macosx13.0
          -module-cache-path "$PWD/.build/module-cache" -lsqlite3)
for test in CoreTests StatisticsTests GuardProgressChecks ViewChecks; do
    files=(Sources/Core/*.swift)
    case "$test" in
        CoreTests) files+=(Tests/Core/CoreTests.swift) ;;
        StatisticsTests) files+=(Sources/UI/StatisticsModel.swift Tests/Core/StatisticsTests.swift) ;;
        GuardProgressChecks) files+=(Sources/UI/FocusViewModel.swift Tests/UI/GuardProgressChecks.swift) ;;
        ViewChecks)
            [[ "${1:-}" == --ui ]] || continue
            cp Resources/TomatoGuard.svg .build/
            files+=(Sources/UI/*.swift Tests/UI/ViewChecks.swift) ;;
    esac
    "${compiler[@]}" "${files[@]}" -o ".build/$test"
    ".build/$test"
done
