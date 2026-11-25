import Foundation

/// Downloaded models. All of them are cautious: an app may need one and download it again at length.
nonisolated struct AIModelScanner: CategoryScanner {
    let category = CategoryID.aiModels

    func scan(_ context: ScanContext) async -> ScanReport {
        var candidates = huggingFace(context)
        candidates += lmStudio(context)
        candidates += whisper(context)
        candidates += fluidAudio(context)
        candidates += appModels(context)
        candidates += lmStudioBackends(context)
        candidates += modelFiles(in: context.path("Library/Application Support"), context: context,
                                 claimed: Self.claimedSupportFolders.map { context.path("Library/Application Support/" + $0) })
        var items = await Measure.items(candidates)
        items += await ollama(context)
        return ScanReport(items: items)
    }

    /// `hub/models--org--name` → `org/name`
    static func repoName(fromCacheFolder folder: String) -> (kind: String, name: String)? {
        let parts = folder.components(separatedBy: "--")
        guard parts.count >= 2, ["models", "datasets", "spaces"].contains(parts[0]) else { return nil }
        return (parts[0], parts.dropFirst().joined(separator: "/"))
    }

    /// Recent huggingface_hub versions keep the files in a shared `hub/blobs` and link to them from each
    /// repo's `snapshots/`. A repo's item takes the blobs only it links to: deleting the repo folder alone frees nothing.
    private func huggingFace(_ context: ScanContext) -> [Candidate] {
        let hub = context.path(".cache/huggingface/hub")
        let repos = Measure.subdirectories(hub).compactMap { path in
            Self.repoName(fromCacheFolder: (path as NSString).lastPathComponent).map { (path, $0) }
        }
        let linked = repos.map { Self.sharedBlobs(linkedFrom: $0.0, hub: hub) }
        var users: [String: Int] = [:]
        for blobs in linked { for blob in blobs { users[blob, default: 0] += 1 } }

        var candidates = zip(repos, linked).map { repo, blobs -> Candidate in
            let (path, name) = repo
            let own = blobs.filter { users[$0] == 1 }.sorted()
            // refs/ changes at each download or update: the best "last used" there is.
            let lastUsed = DiskUsage.entries(path + "/refs").compactMap { DiskUsage.info(path + "/refs/" + $0)?.modified }.max()
            var note = String(localized: "Downloaded again by the app or script that uses it (Parakeet, MLX, transformers…). Goes to the Trash.")
            if own.count < blobs.count {
                note += " " + String(localized: "\(blobs.count - own.count) file(s) shared with another model stay.")
            }
            return Candidate(id: "model.hf:\(name.kind)/\(name.name)", category: category, title: name.name,
                             paths: [path] + own, safety: .caution, detail: DisplayPath.tilde(path),
                             group: name.kind == "models" ? "Hugging Face" : "Hugging Face \(name.kind)", note: note,
                             roots: [hub], lastUsed: lastUsed)
        }
        let blobsDir = hub + "/blobs"
        let orphans = Self.allSharedBlobs(hub: hub).filter { users[$0] == nil }
        if !orphans.isEmpty {
            candidates.append(Candidate(id: "model.hf.orphans", category: category,
                                        title: String(localized: "Hugging Face files no model uses"), paths: orphans,
                                        safety: .review, method: .remove, detail: DisplayPath.tilde(blobsDir),
                                        group: "Hugging Face",
                                        note: String(localized: "Left behind by deleted or updated models: no snapshot links to them."),
                                        roots: [hub]))
        }
        let xet = context.path(".cache/huggingface/xet")
        candidates.append(Candidate(id: "model.hf.xet", category: category, title: String(localized: "Hugging Face download cache"),
                                    paths: [xet], safety: .safe, method: .remove, group: "Hugging Face",
                                    note: String(localized: "Chunks kept by the Xet downloader. Models already downloaded stay."),
                                    roots: [context.path(".cache/huggingface")]))
        return candidates
    }

    /// Files of the shared `hub/blobs/<xx>/<sha>` that a repo links to, from its own `blobs/` or its snapshots.
    static func sharedBlobs(linkedFrom repo: String, hub: String) -> Set<String> {
        let shared = hub + "/blobs/"
        var found: Set<String> = []
        var paths = DiskUsage.entries(repo + "/blobs").map { repo + "/blobs/" + $0 }
        if let walker = FileManager.default.enumerator(atPath: repo + "/snapshots") {
            while let relative = walker.nextObject() as? String { paths.append(repo + "/snapshots/" + relative) }
        }
        for path in paths {
            guard DiskUsage.info(path)?.isSymlink == true,
                  let target = try? FileManager.default.destinationOfSymbolicLink(atPath: path) else { continue }
            let absolute = DisplayPath.resolve(target, from: (path as NSString).deletingLastPathComponent)
            if absolute.hasPrefix(shared), DiskUsage.info(absolute)?.isSymlink == false { found.insert(absolute) }
        }
        return found
    }

    /// Every file under the shared `hub/blobs`, one or two levels down.
    static func allSharedBlobs(hub: String) -> [String] {
        let root = hub + "/blobs"
        return DiskUsage.entries(root).filter { !$0.hasPrefix(".") }.flatMap { name -> [String] in
            let path = root + "/" + name
            return DiskUsage.isDirectory(path)
                ? DiskUsage.entries(path).filter { !$0.hasPrefix(".") }.map { path + "/" + $0 }
                : [path]
        }
    }

    private func lmStudio(_ context: ScanContext) -> [Candidate] {
        [context.path(".lmstudio/models"), context.path(".cache/lm-studio/models")].flatMap { root in
            Measure.subdirectories(root).flatMap { publisher in
                Measure.subdirectories(publisher).map { model in
                    let name = (publisher as NSString).lastPathComponent + "/" + (model as NSString).lastPathComponent
                    return Candidate(id: "model.lmstudio:\(model)", category: category, title: name, paths: [model],
                                     safety: .caution, group: "LM Studio",
                                     note: String(localized: "Downloaded again from LM Studio. Goes to the Trash."),
                                     blockedBy: AppRef(name: "LM Studio", bundleIDs: ["ai.elementlabs.lmstudio"]),
                                     roots: [publisher])
                }
            }
        }
    }

    private func whisper(_ context: ScanContext) -> [Candidate] {
        let root = context.path(".cache/whisper")
        return DiskUsage.entries(root).filter { $0.hasSuffix(".pt") }.map { file in
            Candidate(id: "model.whisper:\(file)", category: category, title: "Whisper \(file)", paths: [root + "/" + file],
                      safety: .caution, group: "Whisper",
                      note: String(localized: "Downloaded again by whisper. Goes to the Trash."), roots: [root])
        }
    }

    /// Speech models (Parakeet, diarization…) of apps built on FluidAudio, one folder per model.
    private func fluidAudio(_ context: ScanContext) -> [Candidate] {
        let root = context.path("Library/Application Support/FluidAudio/Models")
        return Measure.subdirectories(root).map { path in
            Candidate(id: "model.fluidaudio:\((path as NSString).lastPathComponent)", category: category,
                      title: (path as NSString).lastPathComponent, paths: [path], safety: .caution, group: "FluidAudio",
                      note: String(localized: "Speech model of an app built on FluidAudio (dictation, transcription). Downloaded again by that app. Goes to the Trash."),
                      roots: [root])
        }
    }

    /// Folders of `Application Support` that the items above already cover.
    static let claimedSupportFolders = ["FluidAudio", "nomic.ai/GPT4All", "Google/Chrome/OptGuideOnDeviceModel", "LM Studio"]

    /// Models kept by apps and libraries in known places.
    private func appModels(_ context: ScanContext) -> [Candidate] {
        let chrome = context.path("Library/Application Support/Google/Chrome")
        var candidates = [
            Candidate(id: "model.chrome.gemini-nano", category: category, title: String(localized: "Chrome on-device model"),
                      paths: [chrome + "/OptGuideOnDeviceModel"], safety: .caution, group: "Chrome",
                      note: String(localized: "Gemini Nano, behind Chrome's built-in AI features. Chrome downloads it again while they are on. Goes to the Trash."),
                      blockedBy: AppRef(name: "Google Chrome", bundleIDs: ["com.google.Chrome"]), roots: [chrome]),
            Candidate(id: "model.torch.hub", category: category, title: String(localized: "PyTorch Hub models"),
                      paths: [context.path(".cache/torch/hub")], safety: .caution, group: "PyTorch",
                      note: String(localized: "Downloaded again by the script that loads them. Goes to the Trash."),
                      roots: [context.path(".cache/torch")]),
        ]
        // llama.cpp (`llama-server -hf …`) and GPT4All keep one file per model.
        let files: [(String, String, String)] = [
            ("Library/Caches/llama.cpp", "llama.cpp", String(localized: "Downloaded again by llama.cpp when a command names it. Goes to the Trash.")),
            ("Library/Application Support/nomic.ai/GPT4All", "GPT4All", String(localized: "Downloaded again from GPT4All. Goes to the Trash.")),
        ]
        for (relative, group, note) in files {
            let root = context.path(relative)
            candidates += DiskUsage.entries(root).filter { $0.hasSuffix(".gguf") || $0.hasSuffix(".bin") }.map { name in
                Candidate(id: "model.file:\(root)/\(name)", category: category, title: name, paths: [root + "/" + name],
                          safety: .caution, group: group, note: note, roots: [root])
            }
        }
        let diffusionBee = context.path(".diffusionbee")
        candidates.append(Candidate(id: "model.diffusionbee", category: category, title: String(localized: "DiffusionBee data"),
                                    paths: DiskUsage.entries(diffusionBee).filter { !$0.hasPrefix(".") }.map { diffusionBee + "/" + $0 },
                                    safety: .caution, detail: "~/.diffusionbee", group: "DiffusionBee",
                                    note: String(localized: "Models, and the images made with them. Goes to the Trash."),
                                    blockedBy: AppRef(name: "DiffusionBee", bundleIDs: ["com.diffusionbee.diffusionbee"]),
                                    roots: [diffusionBee]))
        if context.fullDiskAccess {
            let drawThings = context.path("Library/Containers/com.liuliu.draw-things/Data/Documents/Models")
            candidates += DiskUsage.entries(drawThings).filter { !$0.hasPrefix(".") }.map { name in
                Candidate(id: "model.drawthings:\(name)", category: category, title: name, paths: [drawThings + "/" + name],
                          safety: .caution, group: "Draw Things",
                          note: String(localized: "Downloaded again from Draw Things. Goes to the Trash."),
                          blockedBy: AppRef(name: "Draw Things", bundleIDs: ["com.liuliu.draw-things"]), roots: [drawThings],
                          minSize: 100_000_000)
            }
        }
        return candidates
    }

    /// `llama.cpp-mac-arm64-apple-metal-advsimd-2.73.0` → (`llama.cpp-mac-arm64-apple-metal-advsimd`, `2.73.0`).
    static func backendVersion(_ name: String) -> (base: String, version: String)? {
        guard let dash = name.lastIndex(of: "-") else { return nil }
        let version = String(name[name.index(after: dash)...])
        guard let first = version.first, first.isNumber else { return nil }
        return (String(name[..<dash]), version)
    }

    /// Runtime engines LM Studio keeps after updating them: every version but the newest of each engine.
    static func oldBackends(_ names: [String]) -> [String] {
        let parsed = names.compactMap { name in backendVersion(name).map { (name, $0) } }
        let newest = Dictionary(grouping: parsed, by: { $0.1.base })
            .mapValues { group in group.max { ToolLocator.compareVersions($0.1.version, $1.1.version) }?.0 }
        return parsed.filter { newest[$0.1.base] != $0.0 }.map(\.0).sorted()
    }

    private func lmStudioBackends(_ context: ScanContext) -> [Candidate] {
        let root = context.path(".lmstudio/extensions/backends")
        let old = Self.oldBackends(Measure.subdirectories(root).map { ($0 as NSString).lastPathComponent })
        guard !old.isEmpty else { return [] }
        return [Candidate(id: "model.lmstudio.backends", category: category,
                          title: String(localized: "Old LM Studio runtimes (\(old.count))"), paths: old.map { root + "/" + $0 },
                          safety: .safe, method: .remove, detail: old.joined(separator: ", "), group: "LM Studio",
                          note: String(localized: "Engine versions replaced by an update. LM Studio downloads a runtime again if you pick it."),
                          blockedBy: AppRef(name: "LM Studio", bundleIDs: ["ai.elementlabs.lmstudio"]), roots: [root])]
    }

    static let modelExtensions: Set<String> = ["gguf", "safetensors", "ckpt", "onnx", "pt", "mlmodelc", "mlpackage"]

    /// Large model files kept by other apps in `Application Support`, four folders deep at most.
    /// Apple's folders and the ones listed above are skipped.
    private func modelFiles(in support: String, context: ScanContext, claimed: [String]) -> [Candidate] {
        var found: [String] = []
        func visit(_ dir: String, depth: Int) {
            for name in DiskUsage.entries(dir) where !name.hasPrefix(".") {
                let path = dir + "/" + name
                if depth == 0, name.hasPrefix("com.apple.") || Self.appleSupportFolders.contains(name) { continue }
                if claimed.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) { continue }
                guard let info = DiskUsage.info(path), !info.isSymlink else { continue }
                let ext = (name as NSString).pathExtension.lowercased()
                if Self.modelExtensions.contains(ext) { found.append(path); continue }
                if info.isDirectory, depth < 3 { visit(path, depth: depth + 1) }
            }
        }
        visit(support, depth: 0)
        return found.map { path in
            let relative = path.dropFirst(support.count + 1)
            let app = relative.split(separator: "/").first.map(String.init) ?? ""
            return Candidate(id: "model.support:\(path)", category: category, title: (path as NSString).lastPathComponent,
                             paths: [path], safety: .caution, detail: DisplayPath.tilde(path, home: context.home), group: app,
                             note: String(localized: "A model file kept by an app. The app downloads it again, or stops working without it. Goes to the Trash."),
                             roots: [(path as NSString).deletingLastPathComponent], minSize: 200_000_000)
        }
    }

    /// Apple's own folders in `Application Support` that are not named `com.apple.…`.
    static let appleSupportFolders: Set<String> = [
        "AddressBook", "Animoji", "CallHistoryDB", "CallHistoryTransactions", "CloudDocs", "CrashReporter",
        "DifferentialPrivacy", "Dock", "FaceTime", "FileProvider", "iCloud", "Knowledge", "MobileSync",
        "networkserviceproxy", "Photos", "Safari", "SyncServices",
    ]

    /// Manifests in `~/.ollama/models/manifests/<registry>/<namespace>/<model>/<tag>`, sized from their layers.
    private func ollama(_ context: ScanContext) async -> [Item] {
        let manifests = context.path(".ollama/models/manifests")
        guard DiskUsage.isDirectory(manifests) else { return [] }
        var items: [Item] = []
        for registry in Measure.subdirectories(manifests) {
            for namespace in Measure.subdirectories(registry) {
                for model in Measure.subdirectories(namespace) {
                    for tag in DiskUsage.entries(model) {
                        let file = model + "/" + tag
                        guard let size = Self.ollamaManifestSize(file) else { continue }
                        let modelName = (model as NSString).lastPathComponent
                        let ns = (namespace as NSString).lastPathComponent
                        let name = (ns == "library" ? "" : ns + "/") + modelName + ":" + tag
                        var item = Item(id: "model.ollama:\(name)", category: category, title: name,
                                        detail: DisplayPath.tilde(file), group: "Ollama", size: size,
                                        lastUsed: DiskUsage.info(file)?.modified, safety: .caution,
                                        action: ToolLocator.has("ollama") ? .run([Command("ollama", ["rm", name])]) : .none,
                                        note: String(localized: "Removed with ollama rm (Ollama must be running). Layers shared with another model stay."),
                                        sizeIsEstimate: true)
                        item.locations = [file]
                        items.append(item)
                    }
                }
            }
        }
        return items
    }

    static func ollamaManifestSize(_ path: String) -> Int64? {
        guard let data = FileManager.default.contents(atPath: path),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let layers = json["layers"] as? [[String: Any]] else { return nil }
        return layers.compactMap { ($0["size"] as? NSNumber)?.int64Value }.reduce(0, +)
    }
}
