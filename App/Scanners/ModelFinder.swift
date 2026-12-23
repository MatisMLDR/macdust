import Foundation

/// Models kept outside the folders their tools use by default, found anywhere in the home folder by what they hold:
/// `hf download --local-dir`, a Git clone of a Hugging Face repository, a transformers, MLX or diffusers folder (a
/// config beside its weights), a `.gguf` or `.safetensors` saved anywhere (ComfyUI's `models/`…).
/// Not entered: the folders macOS guards (Documents, Desktop, Pictures…, Downloads without Full Disk Access),
/// `Library` (scanned on its own), Git internals, node_modules, Python environments, bundles, project build folders.
nonisolated enum ModelFinder {
    enum Kind: Sendable, Equatable {
        /// `hf download --local-dir`: the folder keeps `.cache/huggingface/download`.
        case huggingFaceDownload
        /// `git clone https://huggingface.co/…`
        case huggingFaceClone
        /// A config beside its weights.
        case folder
        /// One weights file on its own.
        case file
    }

    struct Found: Sendable, Equatable {
        let path: String
        let kind: Kind
        /// Set when the folder also holds files that are not a model's, or sits right in the home folder:
        /// only these weights go (files, and the parts of a pipeline). Empty: the whole path goes.
        var weights: [String] = []
        /// The Git working tree it sits in.
        var gitProject: String? = nil
    }

    static let visibleDepth = 8
    static let hiddenDepth = 5
    static let folderBudget = 100_000
    static let minSize: Int64 = 200_000_000

    /// Home folders never entered: macOS asks before an app reads most of them, `Library` is scanned on its own.
    static let guardedFolders: Set<String> = ["Library", "Applications", "Documents", "Desktop", "Downloads", "Movies",
                                              "Music", "Pictures", "Public", ".Trash"]
    static let skippedNames: Set<String> = [".git", ".hg", ".svn", "node_modules", "site-packages", "dist-packages",
                                            "Pods", "DerivedData"]
    /// Core ML models outside `Application Support` are a project's sources or build products: never offered.
    static let coreMLExtensions: Set<String> = ["mlpackage", "mlmodelc", "mlmodel"]
    /// Formats in which one file is a whole model.
    static let fileExtensions: Set<String> = ["gguf", "safetensors", "ckpt", "pth", "pt", "onnx", "llamafile"]
    /// Weights a model folder holds beside its config. `.bin` counts only when its name says model (`pytorch_model.bin`).
    static let weightExtensions = fileExtensions.union(["bin", "npz", "h5", "msgpack", "mlx", "tflite", "onnx_data", "ggml"])
    static let configFiles: Set<String> = ["config.json", "params.json", "adapter_config.json", "model_index.json",
                                           "model.safetensors.index.json", "pytorch_model.bin.index.json"]
    /// Name a pipeline: one model saved part by part (`transformer`, `text_encoder`, `vae`…), useless when one is missing.
    static let pipelineFiles: Set<String> = ["model_index.json", "mflux_model.json"]
    /// A folder holding one of these is a project: never taken as a model folder.
    static let projectMarkers: Set<String> = ["package.json", "Package.swift", "Cargo.toml", "go.mod", "pyproject.toml",
                                              "setup.py", "Gemfile", "build.gradle", "build.gradle.kts", "pom.xml",
                                              "Podfile", "CMakeLists.txt", "Makefile"]
    /// Files that come with a model: tokenizer, configs, chat template, model card and its pictures.
    static let companionExtensions: Set<String> = ["json", "jsonl", "txt", "md", "jinja", "model", "tiktoken", "spm",
                                                   "yaml", "yml", "png", "jpg", "jpeg", "gif", "webp", "svg", "npy"]
    /// Code that Hugging Face repositories ship for `trust_remote_code`.
    static let modelCodePrefixes = ["modeling_", "configuration_", "tokenization_", "processing_", "image_processing_",
                                    "feature_extraction_"]

    static func find(_ context: ScanContext, claimed: [String], minFileSize: Int64 = minSize) async -> [Found] {
        var guarded = guardedFolders
        if context.fullDiskAccess { guarded.remove("Downloads") }
        let roots = DiskUsage.entries(context.home).filter { !guarded.contains($0) }.map { context.path($0) }
            .filter { DiskUsage.isDirectory($0) && !context.isExcluded($0) && !isClaimed($0, claimed) }
        return await Parallel.map(roots) { root in
            walk(root, limit: (root as NSString).lastPathComponent.hasPrefix(".") ? hiddenDepth : visibleDepth,
                 context: context, claimed: claimed, minFileSize: minFileSize)
        }.flatMap { $0 }.sorted { $0.path < $1.path }
    }

    static func isClaimed(_ path: String, _ claimed: [String]) -> Bool {
        claimed.contains { path == $0 || path.hasPrefix($0 + "/") }
    }

    /// Depth-first, never through a link, never into a model folder it found. `limit` is the deepest folder entered,
    /// counted from the home folder (its children are at depth 1).
    static func walk(_ root: String, limit: Int, context: ScanContext, claimed: [String], minFileSize: Int64) -> [Found] {
        var found: [Found] = []
        var budget = folderBudget
        var stack: [(dir: String, depth: Int, git: String?)] = [(root, 1, nil)]
        while let (dir, depth, git) = stack.popLast(), budget > 0 {
            if Task.isCancelled { break }
            budget -= 1
            let entries = DiskUsage.entries(dir)
            if entries.contains("pyvenv.cfg") { continue }
            if let model = modelFolder(dir, entries: entries, home: context.home) {
                found.append(Found(path: dir, kind: model.kind, weights: model.weights,
                                   gitProject: model.kind == .huggingFaceClone ? nil : git))
                continue
            }
            let gitHere = git ?? (entries.contains(".git") ? dir : nil)
            let parentName = (dir as NSString).lastPathComponent
            for name in entries where !name.hasPrefix(".") {
                let path = dir + "/" + name
                if context.isExcluded(path) || isClaimed(path, claimed) { continue }
                guard let info = DiskUsage.info(path), !info.isSymlink else { continue }
                let ext = (name as NSString).pathExtension.lowercased()
                if !info.isDirectory {
                    if fileExtensions.contains(ext), info.length >= minFileSize {
                        found.append(Found(path: path, kind: .file, gitProject: gitHere))
                    }
                    continue
                }
                if depth + 1 > limit || skippedNames.contains(name) || coreMLExtensions.contains(ext)
                    || ArtifactRules.skippedExtensions.contains(ext) { continue }
                // An editor's extensions (`~/.vscode/extensions`, `~/.cursor/extensions`): code, not downloads.
                if name == "extensions", (dir as NSString).lastPathComponent.hasPrefix(".") { continue }
                if ArtifactRules.match(name: name, siblings: entries, inner: { DiskUsage.entries(path) },
                                       parentName: parentName,
                                       parentSiblings: { DiskUsage.entries((dir as NSString).deletingLastPathComponent) }) != nil {
                    continue
                }
                stack.append((path, depth + 1, gitHere))
            }
        }
        return found
    }

    /// What kind of model a folder is, and the weight files to take when the folder cannot go whole.
    /// A pipeline's parts go together: without its text encoder, a transformer runs nothing.
    /// nil: not a model folder, or one that holds other files and no weights of its own.
    static func modelFolder(_ dir: String, entries: [String], home: String) -> (kind: Kind, weights: [String])? {
        guard let kind = kind(of: dir, entries: entries) else { return nil }
        let parent = (dir as NSString).deletingLastPathComponent
        if parent != home, holdsOnlyModel(dir) { return (kind, []) }
        let weights = entries.filter(isWeight).map { dir + "/" + $0 }
            .filter { DiskUsage.info($0).map { !$0.isDirectory && !$0.isSymlink } ?? false }
        let parts = isPipeline(dir, names: Set(entries)) ? entries.map { dir + "/" + $0 }.filter { part in
            DiskUsage.isDirectory(part) && DiskUsage.entries(part).contains(where: isWeight) && holdsOnlyModel(part, depth: 1)
        } : []
        return weights.isEmpty && parts.isEmpty ? nil : (kind, (weights + parts).sorted())
    }

    static func kind(of dir: String, entries: [String]) -> Kind? {
        let names = Set(entries)
        if names.contains(".git") { return isHuggingFaceClone(dir) ? .huggingFaceClone : nil }
        if !names.isDisjoint(with: projectMarkers) { return nil }
        if names.contains(".cache"), DiskUsage.isDirectory(dir + "/.cache/huggingface/download") { return .huggingFaceDownload }
        if isPipeline(dir, names: names) { return .folder }
        guard !names.isDisjoint(with: configFiles) else { return nil }
        return entries.contains(where: isWeight) ? .folder : nil
    }

    /// A pipeline by its index file, or by its parts: `text_encoder` and `transformer` or `unet`, each a config beside its
    /// weights. ComfyUI's `models/` sorts single files of many models in folders of such names: it is not one.
    static func isPipeline(_ dir: String, names: Set<String>) -> Bool {
        if !names.isDisjoint(with: pipelineFiles) { return true }
        guard names.contains("text_encoder"), let core = ["transformer", "unet"].first(where: names.contains) else { return false }
        return ["text_encoder", core].allSatisfy { part in
            let entries = DiskUsage.entries(dir + "/" + part)
            return !configFiles.isDisjoint(with: entries) && entries.contains(where: isWeight)
        }
    }

    /// A clone whose remote is on Hugging Face (`huggingface.co`, `hf.co`).
    static func isHuggingFaceClone(_ dir: String) -> Bool {
        guard let config = try? String(contentsOfFile: dir + "/.git/config", encoding: .utf8) else { return false }
        return config.contains("huggingface.co/") || config.contains("://hf.co/") || config.contains("@hf.co:")
    }

    static func isWeight(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        guard weightExtensions.contains(ext) else { return false }
        return ext != "bin" || name.lowercased().contains("model")
    }

    /// A file a model folder may hold: weights, tokenizer, configs, model card, licence.
    static func isModelFile(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        if weightExtensions.contains(ext) || companionExtensions.contains(ext) { return true }
        if [".DS_Store", ".gitattributes", ".gitignore"].contains(name) { return true }
        if ext == "py" { return modelCodePrefixes.contains { name.hasPrefix($0) } }
        // LICENSE, NOTICE, SHA256SUMS
        return ext.isEmpty && !name.hasPrefix(".") && name == name.uppercased()
    }

    /// Whether a folder holds only a model's files, sub-folders included (diffusers' `unet/`, MLX's `mtp/`).
    /// The download cache (`.cache`) and a clone's `.git` belong to the model.
    static func holdsOnlyModel(_ dir: String, depth: Int = 0) -> Bool {
        guard depth < 4 else { return false }
        for name in DiskUsage.entries(dir) {
            let path = dir + "/" + name
            guard let info = DiskUsage.info(path), !info.isSymlink else { return false }
            if !info.isDirectory {
                if !isModelFile(name) { return false }
                continue
            }
            if depth == 0, name == ".cache" || name == ".git" { continue }
            if coreMLExtensions.contains((name as NSString).pathExtension.lowercased()) { continue }
            if !holdsOnlyModel(path, depth: depth + 1) { return false }
        }
        return true
    }
}
