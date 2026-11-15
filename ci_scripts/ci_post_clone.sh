#!/bin/sh
# Xcode Cloud: Pods/ is not committed, so install them after the repo is cloned.
set -e

export LANG=en_US.UTF-8
export HOMEBREW_NO_AUTO_UPDATE=1

brew install cocoapods

cd "$CI_PRIMARY_REPOSITORY_PATH"
pod install
