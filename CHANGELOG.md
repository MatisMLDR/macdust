# Changelog

All notable changes to MacDust are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [Semantic Versioning](https://semver.org/).

## [1.4.0]

- Fixed, and the reason to update from 1.3.0: an iOS runtime your simulators use could be offered as safe. `simctl` can list one runtime image twice, once as unusable, and that second entry points to the image in use. Such an image is now listed once, as in use
- Safer: a folder named `build`, `out`, `target`… that Git ignores is no longer safe for that reason alone, as it may hold your own pictures or films. Without a build tool's mark in it, it is marked "Check" and goes to the Trash
- Xcode and Simulators are sorted into sections, under three answers: "You can delete", "Up to you" and "Better keep". Each section says in one sentence what it is and what happens without it, shows its size, and opens on a click. One checkbox takes a whole section, except what is better kept. Each section is one bubble, with its answer on it
- Xcode: builds of deleted projects are apart from those of your projects, and the latest archive of each app is apart from the older ones. Archives are named after their file when the scheme says nothing (`Unity-iPhone`), with their build number
- Simulators: system versions in use are apart from those no simulator uses
- Temporary files: a new page shows what a restart frees by itself, with its size: the swap on disk, the files of macOS and your apps in the temporary folders, and deleted files a running app still holds open. Shown only: MacDust deletes none of it. The overview gives the total
- One list for everything you check: a bubble at the bottom of the icon column shows, on every page, how many items are checked and their size. It opens the review sheet, and so does "Review and clean…", now with what is checked on all pages instead of the current one
- The review sheet lists Caution items first, then a section per page, with a checkbox to take or leave a whole section. Each item says whether it is deleted for good, moved to the Trash or cleaned by a command
- Projects: Xcode build folders are found whatever their name (`xcodebuild -derivedDataPath Builds/DerivedData-iOS`), by what they hold, and so is the Xcode project Unity writes for iOS, which goes to the Trash. What else sits beside them (store pictures, films, archives) is never offered
- Large files: folders of 1 GB and more that Git does not keep in your projects (recordings, source pictures, renders) are shown, as they may be your only copy. Shown only: MacDust deletes none of them
- AI tools: the working files of Claude Code's background tasks finished for a week go to the Trash. A task that is pinned, resumed or still at work keeps them
- AI models: a model saved part by part (`transformer`, `text_encoder`, `vae`) is one item: deleting one part broke it
- Fixed: one Python script beside big files was enough to hide them from the Large files page
- Fixed: an item checked before a new analysis stayed checked when that analysis found it can no longer be cleaned

## [1.3.0]

- "Safe only": a switch at the top of the window lists, counts and selects only what apps and tools rebuild on their own, on every page. What it hides is unchecked, so nothing out of sight is cleaned. The overview gets a button that checks every safe item at once
- Large files (with Full Disk Access): downloads forgotten for a month (100 MB and more), exact duplicates in Downloads, big files in your other folders, and the libraries your apps manage (Photos, Messages, Mail, iCloud Drive, Podcasts, Music, Apple TV, Final Cut Pro, iMovie, GarageBand and Logic sounds) with where to shrink them. Only Downloads can be cleaned, always to the Trash; a file changed since the scan is left alone, and so is the last copy of a duplicate
- Applications: apps not opened for six months, and the biggest ones. Shown only: you remove them in the Finder
- App caches: updates your apps downloaded, Unity's shared cache, Unreal's derived data, and smaller caches (20 MB and more, instead of 50 or 100 MB)
- Projects: filter by type (dependencies, builds, outputs, caches), and a build folder holding archives, IPAs or DMGs goes to the Trash. A folder with an ordinary name (`build`, `bin`, `target`…) is safe only when Git ignores it or when a build tool left its mark in it
- Safer: everything marked safe was checked again, and what could hold your data no longer is
  - JetBrains IDEs and Android Studio: only the indexes go, so Local History stays; the caches of an old version go to the Trash
  - Projects: a `.godot` folder with export passwords, a `.dart_tool` with databases, a Unity `Temp` with an unsaved scene and a `.terragrunt-cache` with a local state are left alone; an Android build holding a release or its `mapping.txt` goes to the Trash; CMake build folders are marked review
  - Homebrew's cleanup no longer uninstalls formulae nothing depends on: they only go with their own item
  - Volta's downloads keep the file that names each Node's npm: Volta failed without it
  - Editor extensions installed in another VS Code profile are no longer called old
  - What sites and web apps saved to work offline is an item of its own, marked review
  - Deno's cache keeps the databases of your scripts, wherever it was moved; emulator snapshots you saved go to the Trash; Claude Code's shell snapshots and pasted texts go only once old
  - Telegram media, DaVinci Resolve's render cache, conda packages, Terraform's plugin cache, untagged Docker images, Android sources, LM Studio runtimes and unavailable simulators are marked review
  - A build folder waits while a Node, Bun or Deno server works in its project; simulator caches while any simulator runs; DerivedData while something runs from it; Unity and Unreal folders while the editor is open
- Security: a scan never runs a command named in a project's own Git config (`core.fsmonitor`, `core.sshCommand`…) and never fetches anything for it. Before, scanning a project someone else prepared could run it
- Files that are only in iCloud are never downloaded by a scan
- Each item says what its safety mark means; items MacDust only shows have an eye instead of a mark

## [1.2.0]

- Ignore an item to stop seeing it (Settings lists ignored items, with "Show Again"). Items inside a "Never touch" folder are no longer listed either, and neither is ever cleaned
- Put Back: the History page puts back what a cleanup moved to the Trash, while it is still there and its place is free
- App caches: more browsers (Chrome Beta, Dev and Canary, Chromium, Edge and Brave channels, Dia, Comet, Opera, Helium, Yandex, Orion, Safari), Adobe media cache, Steam, Battle.net and Minecraft caches, Metal shader caches, browser copies left by a crash, old JetBrains Toolbox builds, the Chrome profiles agents drive (Antigravity, Chrome DevTools MCP), and the Handoff clipboard and wallpaper renders when macOS let them grow. With Full Disk Access, caches of sandboxed apps and of shared app containers
- Data left by removed apps: caches, logs, window state, web data and Application Support folders of apps no longer installed and untouched for 30 days (Application Support goes to the Trash). Containers holding virtual machines or games are shown but never offered
- Installers and backups: unfinished downloads, macOS installers kept after an upgrade, Mail attachments you opened and never edited, Apple Configurator firmware
- AI tools: old versions of Cursor Agent and GitHub Copilot CLI, old Claude Code builds of Claude Desktop, old Codex app server releases and old agent-browser Chrome builds
- Project build folders inside coding agents' worktrees (Claude Code, Codex, T3 Code), with an "Agent worktree" badge; `.terragrunt-cache` and `.nox`
- Package managers: Expo, mise, pyenv and rbenv downloads, opam, RubyGems index, CPAN, Hex, kubectl, SonarQube, gcloud and az logs, and unused Nix store paths (`nix-store --gc`, rollback generations stay)
- Xcode: the clang and Swift module cache of builds made outside Xcode (also with only the Command Line Tools), and Instruments recordings left unsaved. Android: the build cache of old Gradle plugins and the Gradle daemons' leftovers
- Simulators: the caches inside shut-down simulators (downloaded assets, logs, app caches). A runtime with another ready copy is no longer called "Unused"
- Docker: the build cache is split into layers no build used for a week (safe) and this week's, and it is pruned on the engine that was measured. A context pointing to a remote engine gives a notice instead of items
- Logs and crash reports: only those older than a week. Snapshots made by other backup apps (Carbon Copy Cloner, Synology…) are counted apart
- Sizes count blocks shared by APFS clones (pnpm and Bun installs, Finder copies) only when every clone goes, as for hard links
- Busy items wait: a `node_modules` while a dev server runs from it, npx's cache while an MCP server runs from it, Gradle caches while a daemon runs, a worktree while an agent works in it
- Safer: build folders that Git tracks files in, or that hold another repository or Solana keypairs, are never offered; Pictures, Music, Movies and photo or music libraries are never entered; paths are compared without case; a folder holding a mounted volume is refused; in `/Applications` only other copies of Xcode and macOS installers
- Safer: the Maven repository goes to the Trash (`mvn install` puts your own builds there); Yarn's global cache is marked review (Plug'n'Play projects load from it); in `~/.pub-cache` only downloaded packages go, tools installed with `pub global activate` stay; a cache folder a variable moves to a folder that holds other things is left alone; device logs are marked review
- No more system prompts: before Xcode's first launch, simulators and Xcode components are not queried (they would ask for an administrator password), and local snapshots are not read while a network volume is mounted
- Fixed: Xcodes.app, a version manager, was offered as an old copy of Xcode

## [1.1.0]

- AI models saved anywhere in your home folder are found by their contents: `hf download --local-dir` folders, Git clones of Hugging Face repositories, transformers / MLX / diffusers folders, and `.gguf`, `.safetensors`, `.onnx`… files of 200 MB or more. A folder that also holds your own files gives only its weights; Core ML models inside projects are left alone
- Caches, models and VMs moved by a variable in your shell profile are found where they are (`UV_CACHE_DIR`, `PIP_CACHE_DIR`, `npm_config_cache`, `GOPATH`, `CARGO_HOME`, `XDG_CACHE_HOME`, `HF_HOME`, `OLLAMA_MODELS`, `LIMA_HOME`, `TART_HOME`…), and the cleanup commands MacDust runs get these variables, as in your terminal
- Xcode's custom DerivedData and Archives folders (Settings › Locations) are scanned
- Project folders are found on their own: every home folder that holds projects is searched until you choose folders in Settings
- conda installs are found wherever they are, from conda's list of environments
- The old Git copy of every CocoaPods spec is recognised whatever its name
- Later launches show the last results at once and update them in the background; a light spinner marks what is still being analyzed
- Folder sizes are measured 6 to 10 times faster, with the same totals: a full analysis took about 50 s on a well-used Mac, now 16 s
- Fixed: deleting `~/.pub-cache`, or any cache right in the home folder, was refused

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
