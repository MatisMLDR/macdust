import Foundation

/// `docker system df -v --format '{{json .}}'`: every image, container, volume and build cache entry, with sizes.
nonisolated struct DockerDetails: Sendable {
    struct Image: Sendable {
        let id: String
        /// `postgres:17-alpine`; empty for an untagged image.
        var references: [String]
        let containers: Int
        /// What deleting it frees: its layers no other image shares.
        let unique: Int64
        let shared: Int64
        let created: Date?

        var shortID: String { String(id.replacingOccurrences(of: "sha256:", with: "").prefix(12)) }

        /// Every tag, so the image itself goes; the ID when it has none.
        var removalArguments: [String] { references.isEmpty ? [id] : references }

        /// A container names its image by reference (`postgres:17-alpine`, `redis` for `redis:latest`) or by ID.
        func isUsed(by container: Container) -> Bool {
            let image = container.image
            if references.contains(image) || (!image.contains(":") && references.contains(image + ":latest")) { return true }
            let bare = image.replacingOccurrences(of: "sha256:", with: "")
            return bare.count >= 12 && id.replacingOccurrences(of: "sha256:", with: "").hasPrefix(bare)
        }
    }

    struct Container: Sendable {
        let id: String
        let name: String
        let image: String
        let state: String
        let status: String
        /// The writable layer: what the container wrote outside its volumes.
        let size: Int64
        let created: Date?
        let mounts: [String]
        let project: String?
        let projectDirectory: String?

        var isRunning: Bool { ["running", "paused", "restarting"].contains(state) }
    }

    struct Volume: Sendable {
        let name: String
        let links: Int
        let size: Int64
        let project: String?

        /// Made by an image's VOLUME line or `docker run -v /path`: a 64-character hexadecimal name.
        var isAnonymous: Bool { name.count == 64 && name.allSatisfy(\.isHexDigit) }
    }

    struct CacheEntry: Sendable {
        let kind: String
        let inUse: Bool
        let size: Int64
        let lastUsed: Date?
    }

    var images: [Image] = []
    var containers: [Container] = []
    var volumes: [Volume] = []
    var buildCache: [CacheEntry] = []

    static func parse(_ output: String) -> DockerDetails? {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(output.utf8))) as? [String: Any],
              object["Images"] != nil || object["Containers"] != nil else { return nil }
        func rows(_ key: String) -> [[String: Any]] { object[key] as? [[String: Any]] ?? [] }
        func text(_ row: [String: Any], _ key: String) -> String {
            if let value = row[key] as? String { return value }
            return row[key].map { "\($0)" } ?? ""
        }
        func bytes(_ row: [String: Any], _ key: String) -> Int64? { Bytes.parse(text(row, key)) }

        var details = DockerDetails()
        // One row per tag: rows of the same ID are one image.
        var byID: [String: Image] = [:]
        var order: [String] = []
        for row in rows("Images") {
            let id = text(row, "ID")
            guard !id.isEmpty else { continue }
            let repository = text(row, "Repository"), tag = text(row, "Tag")
            let reference = repository == "<none>" || repository.isEmpty ? nil
                : tag == "<none>" || tag.isEmpty ? repository : repository + ":" + tag
            if var image = byID[id] {
                if let reference, !image.references.contains(reference) { image.references.append(reference) }
                byID[id] = image
            } else {
                order.append(id)
                byID[id] = Image(id: id, references: reference.map { [$0] } ?? [], containers: Int(text(row, "Containers")) ?? 0,
                                 unique: bytes(row, "UniqueSize") ?? bytes(row, "Size") ?? 0, shared: bytes(row, "SharedSize") ?? 0,
                                 created: date(text(row, "CreatedAt")))
            }
        }
        details.images = order.compactMap { byID[$0] }
        details.containers = rows("Containers").map { row in
            let labels = Self.labels(text(row, "Labels"))
            return Container(id: text(row, "ID"), name: text(row, "Names"), image: text(row, "Image"),
                             state: text(row, "State").lowercased(), status: text(row, "Status"), size: bytes(row, "Size") ?? 0,
                             created: date(text(row, "CreatedAt")),
                             mounts: text(row, "Mounts").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) },
                             project: labels["com.docker.compose.project"],
                             projectDirectory: labels["com.docker.compose.project.working_dir"])
        }.filter { !$0.id.isEmpty }
        details.volumes = rows("Volumes").map { row in
            Volume(name: text(row, "Name"), links: Int(text(row, "Links")) ?? 0, size: bytes(row, "Size") ?? 0,
                   project: labels(text(row, "Labels"))["com.docker.compose.project"])
        }.filter { !$0.name.isEmpty }
        details.buildCache = rows("BuildCache").map { row in
            CacheEntry(kind: text(row, "CacheType"), inUse: text(row, "InUse") == "true", size: bytes(row, "Size") ?? 0,
                       lastUsed: date(text(row, "LastUsedAt")))
        }
        return details
    }

    /// `a=1,b=x,y,c=2`: a piece without `=` belongs to the value before it (Compose lists files with commas).
    static func labels(_ text: String) -> [String: String] {
        var labels: [String: String] = [:]
        var last: String?
        for piece in text.split(separator: ",", omittingEmptySubsequences: false) {
            if let equals = piece.firstIndex(of: "=") {
                let key = String(piece[..<equals])
                labels[key] = String(piece[piece.index(after: equals)...])
                last = key
            } else if let key = last {
                labels[key, default: ""] += "," + piece
            }
        }
        return labels
    }

    /// `2026-11-18 22:32:41 +0100 CET` or `2026-11-23 14:01:53.073422631 +0000 UTC` (Go's default format).
    static func date(_ text: String) -> Date? {
        let parts = text.split(separator: " ")
        guard parts.count >= 3 else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        return formatter.date(from: "\(parts[0]) \(parts[1].prefix(8)) \(parts[2])")
    }
}
