#!/bin/bash
# Xcode Cloud, después de clonar: el proyecto no va en git, lo genera XcodeGen de project.yml.
# Xcode Cloud es el camino a TestFlight sin la Mac de builds (Xcode 27 solo corre en Apple silicon).
# Lo mismo que ios-build.sh de la Mac: ver ci_post_xcodebuild.sh para las pruebas y los pagos.
set -euo pipefail
cd "$CI_PRIMARY_REPOSITORY_PATH"
git submodule update --init native
brew install xcodegen
cd ios && xcodegen generate
