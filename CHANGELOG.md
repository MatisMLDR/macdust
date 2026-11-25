# Changelog

All notable changes to MacDust are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [1.0.0]

First public release.

- Lists what a developer's Mac can free, in 12 categories: Xcode, simulators, Android, containers and VMs, package managers, toolchains, project build folders, app caches, AI tools, AI models, installers and backups, Trash and logs
- Xcode: DerivedData (one item per project), Device Support, Archives, SwiftUI previews and playgrounds, Metal toolchain, device logs, old Xcode copies
- Simulators: runtimes marked "Outdated" or "Unusable", each simulator with its size, unavailable devices, test devices and clones
- Android: SDK packages, emulators (AVDs), Gradle caches and wrappers, Kotlin/Native, old Android Studio data folders
- Docker: one item per container, image and volume, plus the build cache; Lima, Colima, Podman and Tart VMs
- Package manager caches (npm, pnpm, Yarn, Bun, pip, uv, Homebrew, CocoaPods, SwiftPM, Cargo, Go, Maven…) and old toolchain versions (nvm, fnm, Volta, pyenv, uv, rbenv, rustup, SDKMAN, FVM, asdf, mise, JDKs, Go); the default version is never offered
- Project build folders found beside their project file: node_modules, build, .build, target, Pods, .next, DerivedData…, with "Untouched for N days" badges
- App caches, Claude Code and Codex data, Ollama, LM Studio and Hugging Face models, installers, iPhone backups, Trash and logs
- Memory used by running developer tools, simulators and VMs
- Bubble map of what takes the most space, with a detail card for each item and "Show in Finder"
- Nothing is deleted without a review sheet; risky items go to the Trash; each tool's own cleanup command is used when it has one (simctl, docker, brew, npm, uv…); live progress and a Stop button
- History of every cleanup
- English and French interface, chosen in Settings
