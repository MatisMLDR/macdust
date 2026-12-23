<div align="center">

<img src="docs/assets/icon.png" alt="MacDust app icon" width="128" height="128">

# MacDust

**Free up disk space on your Mac. A safe disk cleaner for developers.**

Xcode DerivedData, iOS simulators, node_modules, Docker, Android SDK and Gradle, package manager caches,<br>
old toolchains, AI models: see what takes the space, then clean it with the tools' own commands.

[![Download](https://img.shields.io/github/v/release/MatisMLDR/macdust?label=download&color=E8692E)](https://github.com/MatisMLDR/macdust/releases/latest)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![macOS 26+](https://img.shields.io/badge/macOS-26%2B-black?logo=apple)
![Apple silicon](https://img.shields.io/badge/Apple%20silicon-arm64-black)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)

[What it cleans](#what-macdust-cleans) · [Safe by design](#safe-by-design) · [Install](#install) · [FAQ](#faq) · [Build from source](#build-from-source)

<img src="docs/assets/overview.png" alt="MacDust overview: 142.7 GB to free, shown as bubbles for Xcode, Android, simulators, package managers, installers, AI models, projects and Docker" width="900">

</div>

## Why MacDust

A developer's Mac fills up in places Finder never shows: Xcode's DerivedData and simulator runtimes, Android
system images, Docker's disk image, `node_modules` in every old project, npm, pnpm and Gradle caches, a Node or Python
version per project, local LLMs. macOS files most of it under **System Data** or **Developer** in Storage settings.

MacDust finds it, measures it, tells you what each item is and what happens if you delete it, and cleans only what you
check. It reads your shell profile to find tools and caches moved to custom places (`ANDROID_HOME`, `UV_CACHE_DIR`,
`GOPATH`, `HF_HOME`, `XDG_CACHE_HOME`…), follows Xcode's Locations settings, and it works on any Mac.

## What MacDust cleans

| Area | What MacDust lists |
| --- | --- |
| **Xcode** | DerivedData (one item per project, with its Build, Index and Packages share), iOS / watchOS / tvOS / visionOS Device Support, Archives, SwiftUI previews and playgrounds, Metal toolchain, device logs, Xcode caches, the clang and Swift module cache of builds outside Xcode, unsaved Instruments recordings, old copies of Xcode |
| **iOS simulators** | Simulator runtimes (marked *Outdated* or *Unusable*), each simulator with its size, unavailable devices, test devices and parallel-testing clones, caches inside shut-down simulators, CoreSimulator caches and logs |
| **Android** | SDK packages (system images, build tools, platforms, NDK), emulators (AVD), Gradle caches, wrapper distributions and daemon leftovers, Kotlin/Native, data folders of old Android Studio versions |
| **Docker and VMs** | Each Docker container, image and volume, the build cache (what no build used for a week, apart from this week's); Lima, Colima, Podman and Tart virtual machines. Works with Docker Desktop, OrbStack and Rancher Desktop |
| **Package managers** | npm, pnpm, Yarn, Bun, Deno, Corepack, pip, uv, Poetry, conda, Homebrew, CocoaPods, Carthage, Swift Package Manager, Cargo, Go, Maven, sbt, Coursier, Composer, Bundler, NuGet, Dart / Flutter pub, Cabal, Stack, GHCup, opam, Hex, CPAN, Expo, pre-commit, kubectl, SonarQube, Playwright and Cypress browsers, Electron downloads, mise, pyenv and rbenv downloads, unused Nix store paths |
| **Toolchains** | Old versions installed with nvm, fnm, Volta, pyenv, uv, rbenv, rustup, SDKMAN, FVM, asdf and mise, old JDKs and Go versions. The version you use by default is never offered |
| **Project build folders** | `node_modules`, `build`, `.build`, `target`, `Pods`, `DerivedData`, `.next`, `.nuxt`, `.svelte-kit`, `.turbo`, `.vite`, `.expo`, `.venv`, `__pycache__`, `.gradle`, `.dart_tool`, `.terraform`, `.terragrunt-cache`, `.nox`, `cmake-build-*`, Unity and Unreal caches… matched only beside their project file; Xcode build folders under any name (`-derivedDataPath`) and Unity's iOS exports, matched by what they hold, with *Untouched for N days* badges. Searched in every home folder that holds projects, or in the folders you pick, and in coding agents' worktrees |
| **App caches** | Chrome (all channels), Edge, Brave, Arc, Dia, Comet, Opera, Orion, Safari, Slack, Discord, Figma, Teams, Cursor, VS Code extensions, JetBrains IDEs and old Toolbox builds, Zed, Spotify, Zoom, DaVinci Resolve, Adobe media cache, Steam, Battle.net, Minecraft and any Electron app; Metal shader caches; caches of sandboxed apps and shared app containers; data left by removed apps |
| **AI tools** | Claude Code transcripts, caches, old versions and files left by finished background tasks; Codex sessions, logs and caches; old versions of Cursor Agent, GitHub Copilot CLI, Claude Desktop's Claude Code, Codex's app server and agent-browser's Chrome |
| **AI models** | Ollama, LM Studio, Hugging Face hub, llama.cpp, Whisper, Draw Things, DiffusionBee, PyTorch Hub, Chrome's on-device model, and models saved anywhere in your home folder: `hf download --local-dir` folders, Git clones of Hugging Face repositories, transformers / MLX / diffusers folders, `.gguf` and `.safetensors` files |
| **Installers and backups** | `.dmg`, `.pkg`, `.xip`, `.ipsw`, `.iso`, `.apk` and `.ipa` files and unfinished downloads in Downloads, macOS installers kept after an upgrade, iPhone and iPad backups, device software updates and Apple Configurator firmware, Mail attachments you opened and never edited |
| **Large files** | Forgotten downloads and exact duplicates in Downloads (to the Trash); shown only: big files in your other folders, project folders Git does not keep, and Photos, Messages, Mail, iCloud Drive, Podcasts, Music, Apple TV, Final Cut Pro, iMovie, GarageBand and Logic libraries, with where to shrink them |
| **Applications** | Apps not opened for six months and the biggest ones, shown with their size: you remove them in the Finder |
| **Temporary files** | What a restart frees by itself, shown with its size: swap, macOS's temporary folders (`/tmp` and your own), and deleted files a running app still holds open |
| **System** | Trash, app logs and crash reports older than a week |

It also shows the **memory used by running developer tools**: simulators, emulators, VMs and IDEs.

<p align="center">
  <img src="docs/assets/xcode.png" alt="The Xcode page: DerivedData merged into one 18.2 GB bubble, Device Support, SwiftUI previews and archives, each with a safety mark" width="49%">
  <img src="docs/assets/projects.png" alt="The Projects page: node_modules, target, Pods and .next folders by project, with Untouched for 412 days badges" width="49%">
</p>

## Safe by design

- **Nothing is deleted until you check it and confirm.** A review sheet lists every item with the command it runs or
  the folder it deletes. Uncheck anything there.
- **Each item is marked** *safe* (rebuilt on its own), *review* (rebuilt at a cost: a download, a long build) or
  *caution* (may hold data that cannot be rebuilt). *Caution* items go to the **Trash**, not deleted for good.
- **Safe only.** One switch hides everything that is not marked *safe*, on every page, and unchecks it.
- **The tool's own command when it has one**: `xcrun simctl`, `xcodebuild -deleteComponent`, `docker image rm`,
  `docker builder prune`, `brew cleanup`, `npm cache clean`, `uv cache clean`, `ollama rm`… Commands run without a
  shell, and never with `sudo`.
- **Strict path checks.** A folder is deleted only if it sits inside the place it was found in, is not a symbolic link,
  is the same file as during the scan, holds no mounted volume, and is never your home, Library, Documents, Desktop,
  Pictures, Music, Movies, a photo or music library, a `.git` folder or a Claude Code memory folder. Project folders
  are matched only beside their project file (`package.json`, `Podfile`, `Cargo.toml`…), and checked again just before
  deletion. A build folder that Git tracks files in, or that holds another repository, is never offered.
- **Real sizes.** pnpm's `node_modules` are hard links to its store, and pnpm and Bun clone files on APFS: MacDust
  counts only what deleting would free.
- **Busy items wait.** An app's cache is blocked while the app runs; the uv cache while a `uv` process runs; a
  `node_modules` while a dev server runs from it; npx's cache while an MCP server runs from it.
- **Ignore and Put Back.** Ignore an item, or add a folder to *Never touch* in Settings, and MacDust no longer lists
  or cleans it. What a cleanup moved to the Trash can be put back from the History page.
- **Stop at any time.** A running command is interrupted like Ctrl-C; a folder being deleted is finished first, so no
  project is left half deleted.
- **History.** Every cleanup is logged in `~/Library/Logs/MacDust.log` and shown on the History page.
- **Private.** MacDust itself makes no network requests: no account, no analytics.

<p align="center">
  <img src="docs/assets/review.png" alt="The review sheet: commands such as xcrun simctl runtime delete and docker builder prune, then the folders deleted for good, each with a checkbox" width="700">
</p>

## Install

1. Download **MacDust-x.y.z.dmg** from the [latest release](https://github.com/MatisMLDR/macdust/releases/latest).
2. Open it and drag **MacDust** into **Applications**.
3. Open MacDust. It analyzes your Mac at launch (later launches show the last results at once and update them in the
   background); click **Review and clean…** when you have checked what to free.

The app is signed with a Developer ID and notarized by Apple.

**Requirements:** macOS 26 Tahoe or later, on an Apple silicon Mac.

## Permissions

**Full Disk Access** is optional. Without it, MacDust skips what macOS protects: the Trash, installers in Downloads,
iPhone backups, Docker Desktop's disk image, Safari's cache, Mail attachments, and the data of sandboxed apps and
shared app containers. Grant it in
**System Settings › Privacy & Security › Full Disk Access**, or from MacDust's Settings.

## Language

MacDust speaks **English** and **French**. It follows your Mac's language; to choose another one, open
**MacDust › Settings… › Language** and restart the app.

## FAQ

### Is it safe to delete Xcode DerivedData?

Yes. DerivedData holds build products, indexes and resolved packages. Xcode rebuilds them: the next build and indexing
of that project take longer. MacDust lists one item per project and shows when it was last used.

### How do I delete old iOS simulator runtimes?

Open the Simulators page. Runtimes replaced by a newer build of the same version are marked *Outdated*, broken ones
*Unusable*. MacDust removes them with Apple's `xcrun simctl runtime delete`.

### Is it safe to delete node_modules?

Yes, `npm install` (or pnpm, Yarn, Bun) brings them back. MacDust matches `node_modules` only beside a `package.json`,
and the *Only projects untouched for 30 days* filter keeps the projects you work on out of the way.

### Why does Docker take so much space on my Mac?

Images, stopped containers, volumes and the build cache all live in Docker's virtual disk. MacDust lists each image,
container and volume with its size and Compose project, and removes them with Docker's own commands. Volumes can hold
databases: they are marked *caution* and never removed in bulk.

### How do I free space taken by Android Studio?

Emulators (AVDs) and system images are the largest items, then Gradle caches and the folders of old Android Studio
versions. All are on the Android page.

### Does MacDust delete anything automatically?

No. It never cleans in the background. Every cleanup starts from the review sheet.

## Build from source

You need Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
git clone https://github.com/MatisMLDR/macdust.git
cd macdust
xcodegen generate
open MacDust.xcodeproj
```

`project.yml` signs with the maintainer's Developer ID. To build on your Mac, put your own team in `DEVELOPMENT_TEAM`,
or sign ad hoc:

```sh
xcodebuild -project MacDust.xcodeproj -scheme MacDust -configuration Release \
  -derivedDataPath build CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= build
open build/Build/Products/Release/MacDust.app
```

With an ad hoc signature, macOS forgets the Full Disk Access grant after each build.

| Command | What it does |
| --- | --- |
| `scripts/build-app.sh` | Release build, installed in `/Applications` and relaunched |
| `Tests/run.sh` | Standalone checks: path guard, project rules, parsers, scanners on a fake home folder, the cleaner |
| `MACDUST_ROUTE=xcode /Applications/MacDust.app/Contents/MacOS/MacDust` | Opens on a page (a category, `running` or `history`) |

## Contributing

Issues and pull requests are welcome, especially new caches and tools to detect. Interface text lives in
`App/Localizable.xcstrings`, with English as the source language: a new translation is a good first contribution.

Releases are built with `scripts/release.sh`, which signs, notarizes and publishes the DMG. See the comment at the top
of the script.

## License

[MIT](LICENSE) © 2026 Matis MLDR

The Fraunces typeface (`App/Fonts`) is licensed under the [SIL Open Font License](App/Fonts/OFL.txt).
